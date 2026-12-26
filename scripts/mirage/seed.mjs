/**
 * Fills a local Mirage with test apps through the public API, signing in to
 * the stub the way the iOS app does. Usage: node scripts/mirage/seed.mjs
 */
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

const MIRAGE = process.env.MIRAGE_URL ?? "http://localhost:3000";
const STUB = process.env.STUB_URL ?? "http://localhost:4010";
if (!/^http:\/\/localhost:/.test(MIRAGE)) throw new Error("Local servers only");

const secret = () => randomBytes(32).toString("base64url");
const hash = (value) => createHash("sha256").update(value).digest("base64url");

async function call(method, path, body, token) {
  const response = await fetch(`${MIRAGE}/api/mirage/${path}`, {
    method,
    headers: token ? { authorization: `Bearer ${token}` } : {},
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(`${method} ${path}: ${result.message}`);
  return result;
}

export async function signIn() {
  const [verifier, pkce, state] = [secret(), secret(), secret()];
  const redirect = "http://127.0.0.1:9/auth/callback";
  const { nonce } = await call("POST", "challenge", {
    verifierHash: hash(verifier),
  });
  const query = new URLSearchParams({
    client_id: "dynamic_agent_client",
    agent_name_hint: "Mirage",
    ext_agent_host_id: `urn:uuid:${randomUUID()}`,
    response_type: "code",
    redirect_uri: redirect,
    resource: "https://api.openai.com/v1",
    scope: "openid",
    state,
    nonce,
    code_challenge_method: "S256",
    code_challenge: hash(pkce),
    choice: "plus",
  });
  const decided = await fetch(`${STUB}/api/accounts/decide?${query}`, {
    redirect: "manual",
  });
  const back = new URL(decided.headers.get("location")).searchParams;
  const tokens = await fetch(`${STUB}/api/accounts/oauth/token`, {
    method: "POST",
    body: new URLSearchParams({
      grant_type: "authorization_code",
      client_id: back.get("client_id"),
      code: back.get("code"),
      code_verifier: pkce,
      redirect_uri: redirect,
      resource: "https://api.openai.com/v1",
    }),
  }).then((response) => response.json());
  return call("POST", "session", { idToken: tokens.id_token, verifier });
}

export function readSample(name) {
  const file = readFileSync(
    new URL(`./samples/${name}.html`, import.meta.url),
    "utf8",
  );
  const [, meta, code] = /^<!--mirage (.*?)-->\s*([\s\S]*)$/.exec(file);
  return { ...JSON.parse(meta), code };
}

for (const [creator, name] of [
  ["marisol", "tip-split"],
  ["deskbreak", "breathe"],
  ["pixelpat", "star-catcher"],
]) {
  const { token } = await signIn();
  await call("PATCH", "me", { name: creator }, token);
  const { app } = await call("POST", "apps", readSample(name), token);
  console.log(`${app.name} by ${creator}: ${MIRAGE}/apps/${app.id}`);
}
