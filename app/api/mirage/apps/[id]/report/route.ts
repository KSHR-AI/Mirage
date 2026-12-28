import { reportApp } from "../../../../../apps/catalog";
import {
  Failure,
  handle,
  limitRate,
  networkKey,
  ok,
  optionalAccount,
  readJson,
} from "../../../../../apps/http";
import {
  LIMITS,
  REPORT_REASONS,
  type ReportReason,
} from "../../../../../apps/schema";

const REASONS: readonly unknown[] = [...REPORT_REASONS, "blocked-creator"];

/** Open to everyone, signed in or not. Blocking a creator also lands here. */
export function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return handle(request, async (context) => {
    const { reason, note } = await readJson(request);
    if (!REASONS.includes(reason)) {
      throw new Failure(400, "bad-request", "Choose a reason.");
    }
    const account = await optionalAccount(context);
    const key = account?.person ?? networkKey(context);
    await limitRate(context.kv, "report", key);
    const found = await reportApp(
      context.kv,
      (await params).id,
      { key, isSignedIn: account !== null },
      reason as ReportReason | "blocked-creator",
      typeof note === "string" ? note.slice(0, LIMITS.note) : "",
    );
    if (!found) {
      throw new Failure(404, "not-found", "This app isn’t on Mirage anymore.");
    }
    return ok({});
  });
}
