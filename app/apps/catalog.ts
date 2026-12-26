import { randomInt } from "node:crypto";
import { deleteAccount, type Account } from "./accounts";
import type { Kv } from "./kv";
import type { AppDraft, AppSummary, ReportReason } from "./schema";

/** Posted mini apps, reports about them, and what maintainers do with those. */

export const PAGE_SIZE = 30;
/** This many different reporters hide an app until a maintainer looks. */
export const REPORTS_TO_HIDE = 3;
const REPORT_TTL = 180 * 24 * 60 * 60;
const MAX_APPS_PER_CREATOR = 1000;

type StoredApp = AppSummary & {
  /** `cleared` was reviewed: more reports no longer hide it automatically. */
  status: "live" | "hidden" | "cleared";
};

export type Report = {
  id: string;
  appId: string;
  appName: string;
  creatorId: string;
  creatorName: string;
  reason: ReportReason | "blocked-creator";
  note: string;
  createdAt: number;
};

const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789";
const newId = () =>
  Array.from({ length: 12 }, () => ALPHABET[randomInt(ALPHABET.length)]).join(
    "",
  );

function toSummary(app: StoredApp): AppSummary {
  const { status, ...summary } = app;
  void status;
  return summary;
}

async function readApp(kv: Kv, id: string): Promise<StoredApp | null> {
  const stored = await kv.get(`app:${id}`);
  return stored ? (JSON.parse(stored) as StoredApp) : null;
}

const writeApp = (kv: Kv, app: StoredApp) =>
  kv.set(`app:${app.id}`, JSON.stringify(app));

async function listFrom(kv: Kv, key: string, before: number) {
  const rows = await kv.znewest(key, before, PAGE_SIZE);
  const stored = await kv.mget(rows.map((row) => `app:${row.member}`));
  const apps = stored
    .filter((value) => value !== null)
    .map((value) => JSON.parse(value) as StoredApp);
  const next = rows.length === PAGE_SIZE ? rows.at(-1)!.score : null;
  return { apps, next };
}

/** Newest first. `next` is the cursor for the following page. */
export async function listApps(kv: Kv, before = Infinity) {
  const { apps, next } = await listFrom(kv, "feed", before);
  return {
    apps: apps.filter((app) => app.status !== "hidden").map(toSummary),
    next,
  };
}

/** A creator's own apps, including any hidden while under review. */
export async function listOwnApps(kv: Kv, account: Account) {
  const { apps } = await listFrom(kv, `apps-by:${account.id}`, Infinity);
  return apps.map((app) => ({
    ...toSummary(app),
    underReview: app.status === "hidden",
  }));
}

export async function getApp(kv: Kv, id: string) {
  const app = await readApp(kv, id);
  return app && app.status !== "hidden" ? toSummary(app) : null;
}

export async function getAppWithCode(kv: Kv, id: string) {
  const [app, code] = await Promise.all([getApp(kv, id), kv.get(`code:${id}`)]);
  return app && code !== null ? { ...app, code } : null;
}

export async function publishApp(
  kv: Kv,
  account: Account & { name: string },
  draft: AppDraft,
): Promise<AppSummary> {
  const { code, ...details } = draft;
  const now = Date.now();
  const app: StoredApp = {
    id: newId(),
    ...details,
    creatorId: account.id,
    creatorName: account.name,
    createdAt: now,
    updatedAt: now,
    status: "live",
  };
  // The feed entry goes last, so a listed app always has its code.
  await kv.set(`code:${app.id}`, code);
  await writeApp(kv, app);
  await kv.zadd(`apps-by:${account.id}`, now, app.id);
  await kv.zadd("feed", now, app.id);
  return toSummary(app);
}

/** Null when the app is missing or belongs to someone else. */
export async function updateApp(
  kv: Kv,
  account: Account,
  id: string,
  draft: AppDraft,
): Promise<AppSummary | null> {
  const app = await readApp(kv, id);
  if (!app || app.creatorId !== account.id) return null;
  const { code, ...details } = draft;
  await kv.set(`code:${id}`, code);
  // New code was never reviewed, so an earlier clearance no longer applies.
  const status = app.status === "cleared" ? "live" : app.status;
  const updated = { ...app, ...details, status, updatedAt: Date.now() };
  await writeApp(kv, updated);
  return toSummary(updated);
}

async function removeApp(kv: Kv, app: StoredApp) {
  await kv.zrem("feed", app.id);
  await kv.zrem(`apps-by:${app.creatorId}`, app.id);
  await kv.del(`app:${app.id}`, `code:${app.id}`, `reports:${app.id}`);
}

export async function deleteOwnApp(kv: Kv, account: Account, id: string) {
  const app = await readApp(kv, id);
  if (!app || app.creatorId !== account.id) return false;
  await removeApp(kv, app);
  return true;
}

async function removeAllApps(kv: Kv, creatorId: string) {
  const rows = await kv.znewest(
    `apps-by:${creatorId}`,
    Infinity,
    MAX_APPS_PER_CREATOR,
  );
  for (const { member } of rows) {
    const app = await readApp(kv, member);
    if (app) await removeApp(kv, app);
  }
}

export async function deleteEverything(kv: Kv, account: Account) {
  await removeAllApps(kv, account.id);
  await deleteAccount(kv, account);
}

export async function reportApp(
  kv: Kv,
  id: string,
  reporter: string,
  reason: Report["reason"],
  note: string,
) {
  const app = await readApp(kv, id);
  if (!app) return false;
  // One report per person per app, so nobody can hide an app alone.
  if (!(await kv.claim(`reported:${id}:${reporter}`, "1", REPORT_TTL)))
    return true;
  const report: Report = {
    id: newId(),
    appId: id,
    appName: app.name,
    creatorId: app.creatorId,
    creatorName: app.creatorName,
    reason,
    note,
    createdAt: Date.now(),
  };
  await kv.set(`report:${report.id}`, JSON.stringify(report), REPORT_TTL);
  await kv.zadd("reports", report.createdAt, report.id);
  const total = await kv.count(`reports:${id}`, REPORT_TTL);
  if (total >= REPORTS_TO_HIDE && app.status === "live") {
    await writeApp(kv, { ...app, status: "hidden" });
  }
  return true;
}

export async function listReports(kv: Kv) {
  const rows = await kv.znewest("reports", Infinity, 200);
  const stored = await kv.mget(rows.map((row) => `report:${row.member}`));
  return stored
    .filter((value) => value !== null)
    .map((value) => JSON.parse(value) as Report);
}

export const MODERATION_ACTIONS = ["hide", "restore", "remove", "ban"] as const;
export type ModerationAction = (typeof MODERATION_ACTIONS)[number];

/** `ban` removes the account’s apps and blocks the person’s sign-ins. */
export async function moderate(kv: Kv, id: string, action: ModerationAction) {
  const app = await readApp(kv, id);
  if (!app) return false;
  if (action === "hide") await writeApp(kv, { ...app, status: "hidden" });
  if (action === "restore") await writeApp(kv, { ...app, status: "cleared" });
  if (action === "remove") await removeApp(kv, app);
  if (action === "ban") {
    const stored = await kv.get(`account:${app.creatorId}`);
    if (stored) {
      await kv.set(`banned:${(JSON.parse(stored) as Account).person}`, "1");
    }
    await removeAllApps(kv, app.creatorId);
  }
  return true;
}
