import {
  deleteOwnApp,
  getAppWithCode,
  updateApp,
} from "../../../../apps/catalog";
import { reviewDraft } from "../../../../apps/filter";
import {
  Failure,
  handle,
  limitRate,
  ok,
  readJson,
  requireAccount,
} from "../../../../apps/http";
import { parseDraft } from "../../../../apps/schema";

type Params = { params: Promise<{ id: string }> };

const missing = () =>
  new Failure(404, "not-found", "This app isn’t on Mirage anymore.");

export function GET(request: Request, { params }: Params) {
  return handle(request, async ({ kv }) => {
    const app = await getAppWithCode(kv, (await params).id);
    if (!app) throw missing();
    return ok({ app });
  });
}

export function PUT(request: Request, { params }: Params) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    const draft = parseDraft(await readJson(request));
    if ("error" in draft) throw new Failure(400, draft.error, draft.message);
    const problem = reviewDraft(draft);
    if (problem) throw new Failure(422, problem.error, problem.message);
    await limitRate(context.kv, "publish", account.person);
    const app = await updateApp(context.kv, account, (await params).id, draft);
    if (!app) throw missing();
    return ok({ app });
  });
}

export function DELETE(request: Request, { params }: Params) {
  return handle(request, async (context) => {
    const account = await requireAccount(context);
    if (!(await deleteOwnApp(context.kv, account, (await params).id))) {
      throw missing();
    }
    return ok({});
  });
}
