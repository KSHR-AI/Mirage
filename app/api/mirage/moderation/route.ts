import {
  MODERATION_ACTIONS,
  inspectApp,
  listHidden,
  listReports,
  moderate,
  type ModerationAction,
} from "../../../apps/catalog";
import {
  Failure,
  handle,
  ok,
  readJson,
  requireMaintainer,
} from "../../../apps/http";

/**
 * Lists recent reports and hidden apps for maintainers. `?app=ID` returns one
 * app with its code, even a hidden one.
 */
export function GET(request: Request) {
  return handle(request, async ({ kv }) => {
    requireMaintainer(request);
    const id = new URL(request.url).searchParams.get("app");
    if (id !== null) {
      const app = await inspectApp(kv, id);
      if (!app) throw new Failure(404, "not-found", "No such app.");
      return ok({ app });
    }
    return ok({ reports: await listReports(kv), hidden: await listHidden(kv) });
  });
}

/** Acts on one app: hide, restore, remove, or ban its creator. */
export function POST(request: Request) {
  return handle(request, async ({ kv }) => {
    requireMaintainer(request);
    const { appId, action } = await readJson(request);
    if (
      typeof appId !== "string" ||
      !(MODERATION_ACTIONS as readonly unknown[]).includes(action)
    ) {
      throw new Failure(400, "bad-request", "Send an appId and an action.");
    }
    if (!(await moderate(kv, appId, action as ModerationAction))) {
      throw new Failure(404, "not-found", "No such app.");
    }
    return ok({});
  });
}
