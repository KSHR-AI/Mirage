import { createChallenge } from "../../../apps/accounts";
import {
  Failure,
  handle,
  limitRate,
  networkKey,
  ok,
  readJson,
} from "../../../apps/http";

/** Step one of sign-in: a nonce for OpenAI to sign into the ID token. */
export function POST(request: Request) {
  return handle(request, async (context) => {
    const { verifierHash } = await readJson(request);
    if (typeof verifierHash !== "string" || !/^[\w-]{43}$/.test(verifierHash)) {
      throw new Failure(400, "bad-request", "That request wasn’t understood.");
    }
    await limitRate(context.kv, "challenge", networkKey(context));
    return ok(await createChallenge(context.kv, verifierHash));
  });
}
