import { describe, expect, it } from "vitest";
import { MemoryKv, RedisKv, type Kv } from "./kv";

// Development runs on MemoryKv, so both must behave the same. To include
// Redis, point MIRAGE_TEST_REDIS_URL at a disposable server that speaks
// Upstash's REST protocol.
const redis = process.env.MIRAGE_TEST_REDIS_URL;
const stores: [string, () => Kv][] = [["memory", () => new MemoryKv()]];
if (redis) stores.push(["redis", () => new RedisKv(redis, "test")]);

describe.each(stores)("%s", (_, open) => {
  const id = Math.random().toString(36).slice(2);

  it("reads, claims, takes, and deletes values", async () => {
    const kv = open();
    expect(await kv.get(`${id}a`)).toBeNull();
    await kv.set(`${id}a`, "1");
    expect(await kv.claim(`${id}a`, "2")).toBe(false);
    expect(await kv.claim(`${id}b`, "2", 60)).toBe(true);
    expect(await kv.mget([`${id}a`, `${id}none`, `${id}b`])).toEqual([
      "1",
      null,
      "2",
    ]);
    expect(await kv.mget([])).toEqual([]);
    expect(await kv.take(`${id}a`)).toBe("1");
    expect(await kv.take(`${id}a`)).toBeNull();
    await kv.del(`${id}b`);
    await kv.del();
    expect(await kv.get(`${id}b`)).toBeNull();
  });

  it("counts within a window and expires values", async () => {
    const kv = open();
    expect(await kv.count(`${id}n`, 1)).toBe(1);
    expect(await kv.count(`${id}n`, 1)).toBe(2);
    await kv.set(`${id}t`, "x", 1);
    await new Promise((resolve) => setTimeout(resolve, 1100));
    expect(await kv.get(`${id}t`)).toBeNull();
    expect(await kv.count(`${id}n`, 1)).toBe(1);
  });

  it("lists the newest members, page by page", async () => {
    const kv = open();
    const key = `${id}z`;
    const base = Date.now();
    for (const [i, name] of ["a", "b", "c"].entries()) {
      await kv.zadd(key, base + i, name);
    }
    const first = await kv.znewest(key, Infinity, 2);
    expect(first.map((row) => row.member)).toEqual(["c", "b"]);
    const rest = await kv.znewest(key, first[1].score, 2);
    expect(rest).toEqual([{ member: "a", score: base }]);
    await kv.zrem(key, "c");
    expect((await kv.znewest(key, Infinity, 9)).length).toBe(2);
  });
});
