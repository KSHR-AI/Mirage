import {
  closeSession,
  openSession,
  redeemChallenge,
} from "../../../apps/accounts";
import {
  Failure,
  bearer,
  handle,
  ok,
  readJson,
  requireAccount,
} from "../../../apps/http";
import { IdentityError, verifyIdToken } from "../../../apps/identity";

/** Step two of sign-in: trade a verified ID token for a Mirage session. */
export function POST(request: Request) {
  return handle(request, async ({ kv, secret }) => {
    const { idToken, verifier } = await readJson(request);
    const rejected = () =>
      new Failure(401, "sign-in-rejected", "That sign-in didn’t check out.");
    if (
      typeof idToken !== "string" ||
      idToken.length > 16_384 ||
      typeof verifier !== "string" ||
      verifier.length > 200
    ) {
      throw rejected();
    }
    let identity;
    try {
      identity = await verifyIdToken(idToken);
    } catch (error) {
      if (error instanceof IdentityError && error.code === "invalid-token") {
        throw rejected();
      }
      throw error;
    }
    if (!(await redeemChallenge(kv, identity.nonce, verifier))) {
      throw rejected();
    }
    const session = await openSession(kv, secret, identity);
    if (!session) {
      throw new Failure(
        403,
        "banned",
        "This account can’t use Mirage because it broke the rules.",
      );
    }
    const { id, name } = session.account;
    return ok({ token: session.token, account: { id, name } });
  });
}

export function DELETE(request: Request) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    await closeSession(context.kv, account, bearer(request)!);
    return ok({});
  });
}
