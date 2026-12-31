import { readRedisConfig } from "../arena/store";

/**
 * The few Redis commands the Mirage app catalog needs. Production uses the
 * same Upstash database as Arena votes under its own `mirage:app:` prefix;
 * development without credentials keeps everything in memory.
 */
export interface Kv {
  get(key: string): Promise<string | null>;
  mget(keys: readonly string[]): Promise<(string | null)[]>;
  set(key: string, value: string, ttlSeconds?: number): Promise<void>;
  /** Sets `key` if unset and returns true; false if it was already set. */
  claim(key: string, value: string, ttlSeconds?: number): Promise<boolean>;
  /** Reads and deletes `key` in one step, so only one caller gets it. */
  take(key: string): Promise<string | null>;
  del(...keys: string[]): Promise<void>;
  /** Increments a counter that expires `ttlSeconds` after it is created. */
  count(key: string, ttlSeconds: number): Promise<number>;
  zadd(key: string, score: number, member: string): Promise<void>;
  zrem(key: string, member: string): Promise<void>;
  /** Members from the highest score down, starting below `before`. */
  znewest(
    key: string,
    before: number,
    limit: number,
  ): Promise<{ member: string; score: number }[]>;
}

const PREFIX = "mirage:app:";

export class RedisKv implements Kv {
  constructor(
    private readonly url: string,
    private readonly token: string,
  ) {}

  private async command<T>(...args: (string | number)[]): Promise<T> {
    const response = await fetch(this.url, {
      method: "POST",
      headers: {
        authorization: `Bearer ${this.token}`,
        "content-type": "application/json",
      },
      body: JSON.stringify(args.map(String)),
      cache: "no-store",
    });
    const body = (await response.json().catch(() => null)) as {
      result?: T;
      error?: string;
    } | null;
    if (!response.ok || !body || body.error !== undefined) {
      throw new Error(`App store failed: ${body?.error ?? response.status}`);
    }
    return body.result as T;
  }

  get(key: string) {
    return this.command<string | null>("GET", PREFIX + key);
  }

  async mget(keys: readonly string[]) {
    if (keys.length === 0) return [];
    return this.command<(string | null)[]>(
      "MGET",
      ...keys.map((key) => PREFIX + key),
    );
  }

  async set(key: string, value: string, ttlSeconds?: number) {
    const expiry = ttlSeconds ? ["EX", ttlSeconds] : [];
    await this.command("SET", PREFIX + key, value, ...expiry);
  }

  async claim(key: string, value: string, ttlSeconds?: number) {
    const expiry = ttlSeconds ? ["EX", ttlSeconds] : [];
    const result = await this.command<string | null>(
      "SET",
      PREFIX + key,
      value,
      "NX",
      ...expiry,
    );
    return result === "OK";
  }

  take(key: string) {
    return this.command<string | null>("GETDEL", PREFIX + key);
  }

  async del(...keys: string[]) {
    if (keys.length === 0) return;
    await this.command("DEL", ...keys.map((key) => PREFIX + key));
  }

  async count(key: string, ttlSeconds: number) {
    // SET NX first, so a counter can never exist without its expiry.
    await this.claim(key, "0", ttlSeconds);
    return this.command<number>("INCR", PREFIX + key);
  }

  async zadd(key: string, score: number, member: string) {
    await this.command("ZADD", PREFIX + key, score, member);
  }

  async zrem(key: string, member: string) {
    await this.command("ZREM", PREFIX + key, member);
  }

  async znewest(key: string, before: number, limit: number) {
    const flat = await this.command<string[]>(
      "ZRANGE",
      PREFIX + key,
      `(${before}`,
      "-inf",
      "BYSCORE",
      "REV",
      "LIMIT",
      0,
      limit,
      "WITHSCORES",
    );
    const rows: { member: string; score: number }[] = [];
    for (let i = 0; i + 1 < flat.length; i += 2) {
      rows.push({ member: flat[i], score: Number(flat[i + 1]) });
    }
    return rows;
  }
}

/** In-process store for development and tests. Contents vanish on restart. */
export class MemoryKv implements Kv {
  private readonly values = new Map<
    string,
    { value: string; expires: number }
  >();
  private readonly sets = new Map<string, Map<string, number>>();

  constructor(private readonly now: () => number = Date.now) {}

  private expiry(ttlSeconds?: number) {
    return ttlSeconds ? this.now() + ttlSeconds * 1000 : Infinity;
  }

  async get(key: string) {
    const entry = this.values.get(key);
    if (!entry) return null;
    if (entry.expires <= this.now()) {
      this.values.delete(key);
      return null;
    }
    return entry.value;
  }

  async mget(keys: readonly string[]) {
    return Promise.all(keys.map((key) => this.get(key)));
  }

  async set(key: string, value: string, ttlSeconds?: number) {
    this.values.set(key, { value, expires: this.expiry(ttlSeconds) });
  }

  async claim(key: string, value: string, ttlSeconds?: number) {
    if ((await this.get(key)) !== null) return false;
    await this.set(key, value, ttlSeconds);
    return true;
  }

  async take(key: string) {
    const value = await this.get(key);
    this.values.delete(key);
    return value;
  }

  async del(...keys: string[]) {
    for (const key of keys) {
      this.values.delete(key);
      this.sets.delete(key);
    }
  }

  async count(key: string, ttlSeconds: number) {
    await this.claim(key, "0", ttlSeconds);
    const entry = this.values.get(key)!;
    entry.value = String(Number(entry.value) + 1);
    return Number(entry.value);
  }

  async zadd(key: string, score: number, member: string) {
    const set = this.sets.get(key) ?? new Map<string, number>();
    set.set(member, score);
    this.sets.set(key, set);
  }

  async zrem(key: string, member: string) {
    this.sets.get(key)?.delete(member);
  }

  async znewest(key: string, before: number, limit: number) {
    return [...(this.sets.get(key) ?? [])]
      .map(([member, score]) => ({ member, score }))
      .filter((row) => row.score < before)
      .sort((a, b) => b.score - a.score || (a.member < b.member ? 1 : -1))
      .slice(0, limit);
  }
}

const globalKv = globalThis as typeof globalThis & { __mirageAppKv?: Kv };

/** The configured store, or null when the catalog is off. */
export function getKv(): Kv | null {
  if (globalKv.__mirageAppKv) return globalKv.__mirageAppKv;
  const redis = readRedisConfig();
  let kv: Kv | null = null;
  if (redis) kv = new RedisKv(redis.url, redis.token);
  else if (process.env.NODE_ENV !== "production") kv = new MemoryKv();
  if (kv) globalKv.__mirageAppKv = kv;
  return kv;
}
