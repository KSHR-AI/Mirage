import { listApps, publishApp } from "../../../apps/catalog";
import { reviewDraft } from "../../../apps/filter";
import {
  Failure,
  handle,
  limitRate,
  ok,
  readJson,
  requireAccount,
} from "../../../apps/http";
import { parseDraft } from "../../../apps/schema";

export function GET(request: Request) {
  return handle(request, async ({ kv }) => {
    const before = Number(new URL(request.url).searchParams.get("before"));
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
    const draft = parseDraft(await readJson(request));
    if ("error" in draft) throw new Failure(400, draft.error, draft.message);
    const problem = reviewDraft(draft);
    if (problem) throw new Failure(422, problem.error, problem.message);
    await limitRate(context.kv, "publish", account.person);
    const app = await publishApp(context.kv, { ...account, name }, draft);
    return ok({ app }, 201);
  });
}
