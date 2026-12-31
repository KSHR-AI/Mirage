import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import { clientIp } from "../arena/security";
import {
  accountForToken,
  getAppSecret,
  keyedHash,
  type Account,
} from "./accounts";
import { getKv, type Kv } from "./kv";
import { LIMITS } from "./schema";

/** Shared plumbing for the routes under `/api/mirage`. */

const DAY = 24 * 60 * 60;
const HOUR = 60 * 60;

/** Requests allowed per window, by action. */
const RATES = {
  challenge: [30, HOUR],
  publish: [20, DAY],
  report: [30, DAY],
  name: [20, DAY],
} as const;

export class Failure extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export type Context = { kv: Kv; secret: string; request: Request };

export function ok(body: object, status = 200) {
  return NextResponse.json(body, {
    status,
    headers: { "cache-control": "no-store" },
  });
}

function fail(status: number, error: string, message: string) {
  return ok({ error, message }, status);
}

/** Runs a route with the store and secret, and turns failures into JSON. */
export async function handle(
  request: Request,
  route: (context: Context) => Promise<Response>,
): Promise<Response> {
  const kv = getKv();
  const secret = getAppSecret();
  if (!kv || !secret) {
    return fail(503, "closed", "Mirage isn’t open yet. Try again later.");
  }
  try {
    return await route({ kv, secret, request });
  } catch (error) {
    if (error instanceof Failure) {
      return fail(error.status, error.code, error.message);
    }
    console.error("Mirage app request failed", error);
    return fail(502, "unavailable", "Mirage is having trouble. Try again.");
  }
}

export async function readJson(request: Request) {
  // Escaping can make JSON up to twice the size of the code it carries.
  const limit = LIMITS.codeBytes * 2 + 8192;
  if (Number(request.headers.get("content-length") ?? 0) > limit) {
    throw new Failure(413, "too-large", "This app is too large to post.");
  }
  const text = await request.text();
  if (text.length > limit) {
    throw new Failure(413, "too-large", "This app is too large to post.");
  }
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    body = null;
  }
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw new Failure(400, "bad-request", "That request wasn’t understood.");
  }
  return body as Record<string, unknown>;
}

export function bearer(request: Request) {
  const match = /^Bearer ([\w-]{20,200})$/.exec(
    request.headers.get("authorization") ?? "",
  );
  return match?.[1] ?? null;
}

export async function optionalAccount({ kv, request }: Context) {
  const token = bearer(request);
  return token ? accountForToken(kv, token) : null;
}

export async function requireAccount(context: Context): Promise<Account> {
  const account = await optionalAccount(context);
  if (!account) {
    throw new Failure(401, "signed-out", "Sign in again to continue.");
  }
  return account;
}

/** An IPv6 connection has countless addresses, so only its /48 counts. */
function network(ip: string) {
  if (!ip.includes(":") || ip.includes(".")) return ip;
  const groups = ip.split("::")[0].split(":");
  return [0, 1, 2]
    .map((i) => parseInt(groups[i] || "0", 16).toString(16))
    .join(":");
}

/** An anonymous key for the caller's network. The address is not stored. */
export function networkKey({ secret, request }: Context) {
  return keyedHash(secret, "network", network(clientIp(request.headers)));
}

export async function limitRate(
  kv: Kv,
  action: keyof typeof RATES,
  who: string,
) {
  const [allowed, window] = RATES[action];
  if ((await kv.count(`rate:${action}:${who}`, window)) > allowed) {
    throw new Failure(
      429,
      "slow-down",
      "You’ve done that a lot today. Try again later.",
    );
  }
}

/** Maintainer routes exist only when `MIRAGE_ADMIN_TOKEN` is set. */
export function requireMaintainer(request: Request) {
  const expected = Buffer.from(process.env.MIRAGE_ADMIN_TOKEN ?? "");
  const header = request.headers.get("authorization") ?? "";
  const actual = Buffer.from(/^Bearer (\S+)$/.exec(header)?.[1] ?? "");
  if (
    expected.length < 32 ||
    expected.length !== actual.length ||
    !timingSafeEqual(expected, actual)
  ) {
    throw new Failure(404, "not-found", "Not found.");
  }
}
