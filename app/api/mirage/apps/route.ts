import { getApp, listApps, listByIds, publishApp } from "../../../apps/catalog";
import { reviewDraft } from "../../../apps/filter";
import {
  Failure,
  handle,
  limitRate,
  ok,
  readJson,
  requireAccount,
} from "../../../apps/http";
import { APP_ID, parseDraft } from "../../../apps/schema";

export function GET(request: Request) {
  return handle(request, async ({ kv }) => {
    const query = new URL(request.url).searchParams;
    const ids = query.get("ids");
    if (ids !== null) {
      const valid = ids.split(",").filter((id) => APP_ID.test(id));
      return ok({ apps: await listByIds(kv, valid), next: null });
    }
    const before = Number(query.get("before"));
    return ok(await listApps(kv, before > 0 ? before : undefined));
  });
}

export function POST(request: Request) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    const { name } = account;
    if (!name) {
      throw new Failure(409, "needs-name", "Choose a creator name first.");
    }
    const body = await readJson(request);
    const draft = parseDraft(body);
    if ("error" in draft) throw new Failure(400, draft.error, draft.message);
    const problem = reviewDraft(draft);
    if (problem) throw new Failure(422, problem.error, problem.message);
    const { remixOf } = body;
    if (remixOf !== undefined) {
      const original =
        typeof remixOf === "string" && APP_ID.test(remixOf)
          ? await getApp(context.kv, remixOf)
          : null;
      if (!original) {
        throw new Failure(
          409,
          "original-gone",
          "The original was taken down, so its remixes can’t be posted.",
        );
      }
    }
    await limitRate(context.kv, "publish", account.person);
    const app = await publishApp(
      context.kv,
      { ...account, name },
      draft,
      remixOf as string | undefined,
    );
    return ok({ app }, 201);
  });
}
