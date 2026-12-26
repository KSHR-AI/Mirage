import { createHash, randomBytes } from "node:crypto";
import { SignJWT, exportJWK, generateKeyPair } from "jose";
import { afterAll, beforeAll, beforeEach, expect, it, vi } from "vitest";
import { POST as challenge } from "../api/mirage/challenge/route";
import {
  DELETE as signOut,
  POST as session,
} from "../api/mirage/session/route";
import { GET as me } from "../api/mirage/me/route";
import { trustedIssuers } from "./identity";
import { MemoryKv, type Kv } from "./kv";

const ISSUER = "https://auth.openai.com";
const globalKv = globalThis as typeof globalThis & { __mirageAppKv?: Kv };
const secret = () => randomBytes(32).toString("base64url");
const hash = (value: string) =>
  createHash("sha256").update(value).digest("base64url");

let keys: Awaited<ReturnType<typeof generateKeyPair>>;
let now = Date.now();

beforeAll(async () => {
  keys = await generateKeyPair("RS256");
  const jwk = { ...(await exportJWK(keys.publicKey)), kid: "k", alg: "RS256" };
  vi.stubGlobal("fetch", async (url: string | URL) => {
    expect(String(url)).toBe(`${ISSUER}/.well-known/jwks.json`);
    return Response.json({ keys: [jwk] });
  });
});
afterAll(() => {
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
  delete globalKv.__mirageAppKv;
});
beforeEach(() => {
  now = Date.now();
  globalKv.__mirageAppKv = new MemoryKv(() => now);
});

const post = (body: object) =>
  new Request("http://mirage.test", {
    method: "POST",
    body: JSON.stringify(body),
  });
const withToken = (token: string) =>
  new Request("http://mirage.test", {
    headers: { authorization: `Bearer ${token}` },
  });

async function newNonce(verifier: string) {
  const response = await challenge(post({ verifierHash: hash(verifier) }));
  return ((await response.json()) as { nonce: string }).nonce;
}

type Claims = {
  nonce: string;
  aud?: string | string[];
  sub?: string;
  iss?: string;
  age?: number;
};

function idToken(claims: Claims, key = keys.privateKey) {
  const issuedAt = Math.floor(Date.now() / 1000) - (claims.age ?? 0);
  return new SignJWT({ nonce: claims.nonce, email: "a@example.com" })
    .setProtectedHeader({ alg: "RS256", kid: "k" })
    .setIssuer(claims.iss ?? ISSUER)
    .setAudience(claims.aud ?? "oaiapp_mine")
    .setSubject(claims.sub ?? "user-1")
    .setIssuedAt(issuedAt)
    .setExpirationTime(issuedAt + 3600)
    .sign(key);
}

async function signIn(claims: Omit<Claims, "nonce"> = {}) {
  const verifier = secret();
  const nonce = await newNonce(verifier);
  const token = await idToken({ ...claims, nonce });
  const response = await session(post({ idToken: token, verifier }));
  return { response, token, verifier, body: await response.clone().json() };
}

it("opens a session for a token carrying Mirage's nonce", async () => {
  const { response, body } = await signIn();
  expect(response.status).toBe(200);
  expect((await me(withToken(body.token))).status).toBe(200);
});

it("returns the same account when the same client signs in again", async () => {
  const first = (await signIn()).body.account.id;
  expect((await signIn()).body.account.id).toBe(first);
});

it("stores no email, subject, or client ID", async () => {
  await signIn();
  const stored = JSON.stringify(globalKv.__mirageAppKv, (_, value) =>
    value instanceof Map ? [...value] : value,
  );
  expect(stored).toContain("account:");
  expect(stored).not.toMatch(/example\.com|user-1|oaiapp_mine/);
});

it("rejects a genuine token that was issued to another app", async () => {
  const token = await idToken({ nonce: secret(), aud: "oaiapp_other" });
  const response = await session(post({ idToken: token, verifier: secret() }));
  expect(response.status).toBe(401);
});

it("rejects a token that was already used", async () => {
  const { token, verifier } = await signIn();
  const replay = await session(post({ idToken: token, verifier }));
  expect(replay.status).toBe(401);
});

it("rejects an intercepted token without the installation's secret", async () => {
  const nonce = await newNonce(secret());
  const stolen = await idToken({ nonce });
  const response = await session(post({ idToken: stolen, verifier: secret() }));
  expect(response.status).toBe(401);
});

it("keeps a hostile app that borrows a nonce out of the real account", async () => {
  const mine = (await signIn({ aud: "oaiapp_mine" })).body.account.id;
  const theirs = (await signIn({ aud: "oaiapp_hostile" })).body.account.id;
  expect(theirs).not.toBe(mine);
});

it("rejects expired nonces", async () => {
  const verifier = secret();
  const nonce = await newNonce(verifier);
  now += 11 * 60 * 1000;
  const token = await idToken({ nonce });
  expect((await session(post({ idToken: token, verifier }))).status).toBe(401);
});

it.each<[string, Omit<Claims, "nonce">]>([
  ["another issuer", { iss: "https://evil.example" }],
  ["several audiences", { aud: ["oaiapp_mine", "oaiapp_other"] }],
  ["the registration client ID", { aud: "dynamic_agent_client" }],
  ["an old token", { age: 20 * 60 }],
])("rejects %s", async (_, claims) => {
  expect((await signIn(claims)).response.status).toBe(401);
});

it("rejects a forged signature", async () => {
  const forger = await generateKeyPair("RS256");
  const verifier = secret();
  const token = await idToken(
    { nonce: await newNonce(verifier) },
    forger.privateKey,
  );
  expect((await session(post({ idToken: token, verifier }))).status).toBe(401);
});

it("ends a session on sign-out", async () => {
  const { body } = await signIn();
  await signOut(withToken(body.token));
  expect((await me(withToken(body.token))).status).toBe(401);
});

it("never trusts the development issuer in production", () => {
  vi.stubEnv("MIRAGE_DEV_OIDC_ISSUER", "http://localhost:4010");
  expect(trustedIssuers()).toContain("http://localhost:4010");
  vi.stubEnv("NODE_ENV", "production");
  expect(trustedIssuers()).toEqual([ISSUER]);
  vi.unstubAllEnvs();
});

it("stays closed in production without its secret", async () => {
  vi.stubEnv("NODE_ENV", "production");
  const response = await challenge(post({ verifierHash: hash("x") }));
  expect(response.status).toBe(503);
  vi.unstubAllEnvs();
});
