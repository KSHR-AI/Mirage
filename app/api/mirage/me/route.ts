import { claimName } from "../../../apps/accounts";
import { deleteEverything, listOwnApps } from "../../../apps/catalog";
import { hasBlockedText } from "../../../apps/filter";
import {
  Failure,
  handle,
  limitRate,
  ok,
  readJson,
  requireAccount,
} from "../../../apps/http";
import { CREATOR_NAME } from "../../../apps/schema";

export function GET(request: Request) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    const apps = await listOwnApps(context.kv, account);
    return ok({ account: { id: account.id, name: account.name }, apps });
  });
}

/** Chooses the public creator name. It can be set once. */
export function PATCH(request: Request) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    const { name } = await readJson(request);
    if (typeof name !== "string" || !CREATOR_NAME.test(name)) {
      throw new Failure(
        400,
        "bad-name",
        "Use 3 to 20 letters, numbers, or underscores.",
      );
    }
    if (account.name && account.name !== name) {
      throw new Failure(409, "name-set", "Your creator name is already set.");
    }
    await limitRate(context.kv, "name", account.person);
    if (hasBlockedText(name.replaceAll("_", " "))) {
      throw new Failure(400, "bad-name", "Choose a different name.");
    }
    if (!(await claimName(context.kv, account, name))) {
      throw new Failure(409, "name-taken", "Someone already has that name.");
    }
    return ok({ account: { id: account.id, name } });
  });
}

/** Deletes the account and everything it posted. */
export function DELETE(request: Request) {
  return handle(request, async (context) => {
    await deleteEverything(context.kv, await requireAccount(context));
    return ok({});
  });
}
