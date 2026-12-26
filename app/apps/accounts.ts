import {
  createHash,
  createHmac,
  randomBytes,
  timingSafeEqual,
} from "node:crypto";
import type { Identity } from "./identity";
import type { Kv } from "./kv";

/**
 * Accounts for people who post mini apps.
 *
 * ChatGPT issues every person their own client ID when they authorize Mirage,
 * so an ID token's audience cannot be compared with one known value, and a
 * correctly signed token may have been issued to some other app. Three checks
 * keep such a token out:
 *
 * 1. Mirage chooses the sign-in's nonce. OpenAI signs it into the ID token,
 *    and it works once, for ten minutes. A token another app obtained carries
 *    that app's nonce.
 * 2. The nonce is bound to a secret only the requesting installation holds, so
 *    an intercepted Mirage ID token cannot be redeemed by anyone else.
 * 3. An account is the issuer, subject, AND client ID together. If a hostile
 *    app asks Mirage for a nonce and has its own user sign in with it, the
 *    token names that app's client ID and opens a separate, empty account. It
 *    can never open the account the person made in Mirage.
 *
 * Only keyed hashes of these identifiers are stored; no name or email arrives.
 */

const CHALLENGE_TTL = 10 * 60;
const SESSION_TTL = 90 * 24 * 60 * 60;
const DEV_SECRET = "mirage-app-development-secret-not-for-production";

export type Account = {
  id: string;
  /** Public creator name, chosen before the first post. */
  name: string | null;
  /** The person across client IDs. Bans and daily limits use it. */
  person: string;
  createdAt: number;
};

/** Null turns the catalog off: production needs its own secret. */
export function getAppSecret(): string | null {
  const secret = process.env.MIRAGE_APP_SECRET ?? "";
  if (secret.length >= 32) return secret;
  return process.env.NODE_ENV === "production" ? null : DEV_SECRET;
}

export function keyedHash(secret: string, ...parts: string[]) {
  return createHmac("sha256", secret)
    .update(JSON.stringify(parts))
    .digest("base64url")
    .slice(0, 22);
}

const sha256 = (value: string) =>
  createHash("sha256").update(value).digest("base64url");

const sessionKey = (token: string) => `session:${sha256(token)}`;

export async function createChallenge(kv: Kv, verifierHash: string) {
  const nonce = randomBytes(32).toString("base64url");
  await kv.set(`challenge:${nonce}`, verifierHash, CHALLENGE_TTL);
  return { nonce, expiresIn: CHALLENGE_TTL };
}

/** True once, for the installation that asked for this nonce. */
export async function redeemChallenge(kv: Kv, nonce: string, verifier: string) {
  const expected = await kv.take(`challenge:${nonce}`);
  if (!expected) return false;
  const a = Buffer.from(expected);
  const b = Buffer.from(sha256(verifier));
  return a.length === b.length && timingSafeEqual(a, b);
}

export async function openSession(
  kv: Kv,
  secret: string,
  identity: Identity,
): Promise<{ token: string; account: Account } | null> {
  const { issuer, subject, clientId } = identity;
  const id = keyedHash(secret, "account", issuer, subject, clientId);
  const person = keyedHash(secret, "person", issuer, subject);
  if (await kv.get(`banned:${person}`)) return null;

  const fresh: Account = { id, name: null, person, createdAt: Date.now() };
  await kv.claim(`account:${id}`, JSON.stringify(fresh));
  const account = await getAccount(kv, id);
  if (!account) throw new Error("Account vanished during sign-in");

  const token = randomBytes(32).toString("base64url");
  await kv.set(sessionKey(token), id, SESSION_TTL);
  await kv.zadd(`sessions:${id}`, Date.now(), sessionKey(token));
  return { token, account };
}

export async function getAccount(kv: Kv, id: string): Promise<Account | null> {
  const stored = await kv.get(`account:${id}`);
  return stored ? (JSON.parse(stored) as Account) : null;
}

export async function accountForToken(kv: Kv, token: string) {
  const id = await kv.get(sessionKey(token));
  const account = id ? await getAccount(kv, id) : null;
  if (!account || (await kv.get(`banned:${account.person}`))) return null;
  return account;
}

export async function closeSession(kv: Kv, account: Account, token: string) {
  await kv.del(sessionKey(token));
  await kv.zrem(`sessions:${account.id}`, sessionKey(token));
}

/** Returns false when someone else has the name. Names are set once. */
export async function claimName(kv: Kv, account: Account, name: string) {
  const key = `name:${name.toLowerCase()}`;
  if (!(await kv.claim(key, account.id)) && (await kv.get(key)) !== account.id)
    return false;
  account.name = name;
  await kv.set(`account:${account.id}`, JSON.stringify(account));
  return true;
}

/** Removes the account itself. The caller deletes its mini apps first. */
export async function deleteAccount(kv: Kv, account: Account) {
  const sessions = await kv.znewest(`sessions:${account.id}`, Infinity, 1000);
  await kv.del(
    ...sessions.map((session) => session.member),
    `sessions:${account.id}`,
    ...(account.name ? [`name:${account.name.toLowerCase()}`] : []),
    `account:${account.id}`,
  );
}
