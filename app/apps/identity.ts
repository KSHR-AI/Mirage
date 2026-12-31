import { createRemoteJWKSet, errors, jwtVerify, type JWTPayload } from "jose";

/**
 * Verifies the ID token from Sign in with ChatGPT. The app never sends its
 * access or refresh token: an ID token proves who signed in and cannot be used
 * to spend their ChatGPT plan.
 */

const OPENAI_ISSUER = "https://auth.openai.com";
/** An ID token older than this did not come from the sign-in in progress. */
const MAX_TOKEN_AGE = "10m";

export type Identity = {
  issuer: string;
  subject: string;
  clientId: string;
  nonce: string;
};

export class IdentityError extends Error {
  constructor(readonly code: "invalid-token" | "identity-unavailable") {
    super(code);
  }
}

/** OpenAI, plus the local stub when development names one. */
export function trustedIssuers(): string[] {
  const stub = process.env.MIRAGE_DEV_OIDC_ISSUER;
  return stub && process.env.NODE_ENV !== "production"
    ? [OPENAI_ISSUER, stub]
    : [OPENAI_ISSUER];
}

const keySets = new Map<string, ReturnType<typeof createRemoteJWKSet>>();

function keysFor(issuer: string) {
  let keys = keySets.get(issuer);
  if (!keys) {
    keys = createRemoteJWKSet(new URL(`${issuer}/.well-known/jwks.json`));
    keySets.set(issuer, keys);
  }
  return keys;
}

function unverifiedIssuer(token: string): unknown {
  try {
    const [, payload] = token.split(".");
    return JSON.parse(Buffer.from(payload, "base64url").toString()).iss;
  } catch {
    return undefined;
  }
}

export async function verifyIdToken(token: string): Promise<Identity> {
  // Reading `iss` early only selects which trusted key set must verify it.
  const issuer = trustedIssuers().find(
    (candidate) => candidate === unverifiedIssuer(token),
  );
  if (!issuer) throw new IdentityError("invalid-token");

  let payload: JWTPayload;
  try {
    ({ payload } = await jwtVerify(token, keysFor(issuer), {
      issuer,
      algorithms: ["RS256"],
      clockTolerance: 30,
      maxTokenAge: MAX_TOKEN_AGE,
      requiredClaims: ["sub", "aud", "exp", "iat", "nonce"],
    }));
  } catch (error) {
    const rejected =
      error instanceof errors.JOSEError &&
      !(error instanceof errors.JWKSTimeout) &&
      !(error instanceof errors.JWKSInvalid) &&
      error.code !== "ERR_JOSE_GENERIC";
    throw new IdentityError(
      rejected ? "invalid-token" : "identity-unavailable",
    );
  }

  const audience = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  const [clientId] = audience;
  // The client ID is issued per person, so there is no fixed value to compare.
  // `accounts.ts` explains what binds this token to Mirage instead.
  if (
    audience.length !== 1 ||
    typeof clientId !== "string" ||
    !/^[\w-]{1,200}$/.test(clientId) ||
    clientId === "dynamic_agent_client" ||
    (payload.azp !== undefined && payload.azp !== clientId) ||
    typeof payload.sub !== "string" ||
    payload.sub.length === 0 ||
    typeof payload.nonce !== "string"
  ) {
    throw new IdentityError("invalid-token");
  }
  return { issuer, subject: payload.sub, clientId, nonce: payload.nonce };
}
