import { randomInt } from "node:crypto";
import { deleteAccount, type Account } from "./accounts";
import type { Kv } from "./kv";
import type { AppDraft, AppSummary, ReportReason } from "./schema";

/** Posted mini apps, reports about them, and what maintainers do with those. */

export const PAGE_SIZE = 30;
/**
 * This many different reporters hide an app until a maintainer looks. People
 * who aren't signed in count as one between them, because anyone can appear
 * under many network addresses.
 */
export const REPORTS_TO_HIDE = 3;
const REPORT_TTL = 180 * 24 * 60 * 60;
const MAX_APPS_PER_CREATOR = 1000;
const MAX_IDS = 60;
type StoredApp = Omit<AppSummary, "remixOf"> & {
  /** The app this one was made from. */
  remixOf?: string;
  /** `cleared` was reviewed: more reports no longer hide it automatically. */
  status: "live" | "hidden" | "cleared";
  /** Hidden because this app, which it was made from, was hidden. */
  hiddenWith?: string;
  /** How often reports started again, so the same people can report anew. */
  reviews?: number;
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
  /** Who to ban, even if they delete their account first. */
  person?: string;
};

const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789";
const newId = () =>
  Array.from({ length: 12 }, () => ALPHABET[randomInt(ALPHABET.length)]).join(
    "",
  );

/**
 * Adds credits. They are looked up every time, so a deleted account or a
 * hidden original stops being named at once.
 */
async function toSummaries(kv: Kv, apps: StoredApp[]): Promise<AppSummary[]> {
  const ids = new Set(apps.flatMap((app) => app.remixOf ?? []));
  const originals = await readApps(kv, [...ids]);
  return apps.map((app) => {
    const { status, remixOf, hiddenWith, reviews, ...details } = app;
    void [status, hiddenWith, reviews];
    const original = originals.find(
      ({ id, status }) => id === remixOf && status !== "hidden",
    );
    return {
      ...details,
      remixOf: remixOf
        ? {
            original: original
              ? {
                  id: original.id,
                  name: original.name,
                  creatorId: original.creatorId,
                  creatorName: original.creatorName,
                }
              : null,
          }
        : null,
    };
  });
}

const toSummary = async (kv: Kv, app: StoredApp) =>
  (await toSummaries(kv, [app]))[0];

async function readApps(kv: Kv, ids: string[]) {
  const stored = await kv.mget(ids.map((id) => `app:${id}`));
  return stored
    .filter((value) => value !== null)
    .map((value) => JSON.parse(value) as StoredApp);
}

const readApp = async (kv: Kv, id: string): Promise<StoredApp | null> =>
  (await readApps(kv, [id]))[0] ?? null;

const isListed = (app: StoredApp) => app.status !== "hidden";

const writeApp = (kv: Kv, app: StoredApp) =>
  kv.set(`app:${app.id}`, JSON.stringify(app));

/** Maintainers see a list of what is hidden, so nothing is forgotten there. */
async function hideApp(kv: Kv, app: StoredApp, hiddenWith?: string) {
  await writeApp(kv, { ...app, status: "hidden", hiddenWith });
  await kv.zadd("hidden", Date.now(), app.id);
}

/** Starts the count of reports again. */
const forgetReports = (kv: Kv, id: string) =>
  kv.del(`reports:${id}`, `reports-unsigned:${id}`);

async function listFrom(
  kv: Kv,
  key: string,
  before: number,
  limit = PAGE_SIZE,
) {
  const rows = await kv.znewest(key, before, limit);
  const apps = await readApps(
    kv,
    rows.map((row) => row.member),
  );
  const next = rows.length === limit ? rows.at(-1)!.score : null;
  return { apps, next };
}

/** Newest first. `next` is the cursor for the following page. */
export async function listApps(kv: Kv, before = Infinity) {
  const { apps, next } = await listFrom(kv, "feed", before);
  return {
    apps: await toSummaries(kv, apps.filter(isListed)),
    next,
  };
}

/** Those of `ids` that can still be opened, in the same order. */
export async function listByIds(kv: Kv, ids: string[]) {
  const apps = await readApps(kv, ids.slice(0, MAX_IDS));
  return toSummaries(kv, apps.filter(isListed));
}

/** A creator's own apps, including any hidden while under review. */
export async function listOwnApps(kv: Kv, account: Account) {
  const { apps } = await listFrom(
    kv,
    `apps-by:${account.id}`,
    Infinity,
    MAX_APPS_PER_CREATOR,
  );
  const summaries = await toSummaries(kv, apps);
  return summaries.map((summary, i) => ({
    ...summary,
    underReview: !isListed(apps[i]),
  }));
}

export async function getApp(kv: Kv, id: string) {
  const app = await readApp(kv, id);
  return app && isListed(app) ? toSummary(kv, app) : null;
}

export async function getAppWithCode(kv: Kv, id: string) {
  const [app, code] = await Promise.all([getApp(kv, id), kv.get(`code:${id}`)]);
  return app && code !== null ? { ...app, code } : null;
}

export async function publishApp(
  kv: Kv,
  account: Account & { name: string },
  draft: AppDraft,
  remixOf?: string,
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
    ...(remixOf ? { remixOf } : {}),
  };
  // The feed entry goes last, so a listed app always has its code.
  await kv.set(`code:${app.id}`, code);
  await writeApp(kv, app);
  await kv.zadd(`apps-by:${account.id}`, now, app.id);
  if (remixOf) await kv.zadd(`remixes:${remixOf}`, now, app.id);
  await kv.zadd("feed", now, app.id);
  return toSummary(kv, app);
}

export type NotOwned = "not-found" | "not-yours";

async function readOwnApp(
  kv: Kv,
  account: Account,
  id: string,
): Promise<StoredApp | NotOwned> {
  const app = await readApp(kv, id);
  if (!app) return "not-found";
  return app.creatorId === account.id ? app : "not-yours";
}

export async function updateApp(
  kv: Kv,
  account: Account,
  id: string,
  draft: AppDraft,
): Promise<(AppSummary & { underReview: boolean }) | NotOwned> {
  const app = await readOwnApp(kv, account, id);
  if (typeof app === "string") return app;
  const { code, ...details } = draft;
  await kv.set(`code:${id}`, code);
  // New code was never reviewed, so an earlier clearance no longer applies.
  if (app.status === "cleared") await forgetReports(kv, id);
  const status = app.status === "cleared" ? "live" : app.status;
  const reviews = (app.reviews ?? 0) + (app.status === "cleared" ? 1 : 0);
  const updated = {
    ...app,
    ...details,
    status,
    reviews,
    updatedAt: Date.now(),
  };
  await writeApp(kv, updated);
  return { ...(await toSummary(kv, updated)), underReview: !isListed(updated) };
}

async function removeApp(kv: Kv, app: StoredApp) {
  await kv.zrem("feed", app.id);
  await kv.zrem("hidden", app.id);
  await kv.zrem(`apps-by:${app.creatorId}`, app.id);
  if (app.remixOf) await kv.zrem(`remixes:${app.remixOf}`, app.id);
  await forgetReports(kv, app.id);
  await kv.del(
    ...["app", "code", "remixes"].map((kind) => `${kind}:${app.id}`),
  );
}

export async function deleteOwnApp(kv: Kv, account: Account, id: string) {
  const app = await readOwnApp(kv, account, id);
  if (typeof app === "string") return app;
  await removeApp(kv, app);
  return null;
}

async function removeAllApps(kv: Kv, creatorId: string, isBan = false) {
  const rows = await kv.znewest(
    `apps-by:${creatorId}`,
    Infinity,
    MAX_APPS_PER_CREATOR,
  );
  for (const { member } of rows) {
    const app = await readApp(kv, member);
    if (app && isBan) await hideRemixes(kv, app.id);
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
  reporter: { key: string; isSignedIn: boolean },
  reason: Report["reason"],
  note: string,
) {
  const app = await readApp(kv, id);
  if (!app) return false;
  // One report per person per app, so nobody can hide an app alone.
  const claim = `reported:${id}:${app.reviews ?? 0}:${reporter.key}`;
  if (!(await kv.claim(claim, "1", REPORT_TTL))) return true;
  const report: Report = {
    id: newId(),
    appId: id,
    appName: app.name,
    creatorId: app.creatorId,
    creatorName: app.creatorName,
    reason,
    note,
    createdAt: Date.now(),
    person: (await readAccount(kv, app.creatorId))?.person,
  };
  await kv.set(`report:${report.id}`, JSON.stringify(report), REPORT_TTL);
  await kv.zadd("reports", report.createdAt, report.id);
  await kv.count(
    `reports${reporter.isSignedIn ? "" : "-unsigned"}:${id}`,
    REPORT_TTL,
  );
  const [signedIn, unsigned] = (
    await kv.mget([`reports:${id}`, `reports-unsigned:${id}`])
  ).map(Number);
  const total = signedIn + Math.min(unsigned, 1);
  if (total >= REPORTS_TO_HIDE && app.status === "live") await hideApp(kv, app);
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

/** Remixes carry over the original's content, so they need a look too. */
async function hideRemixes(kv: Kv, id: string) {
  for (const app of await readRemixes(kv, id)) {
    if (app.status === "live") await hideApp(kv, app, id);
  }
}

/** Every app made from this one, and from those in turn. */
async function readRemixes(kv: Kv, id: string, depth = 0) {
  const { apps } = await listFrom(kv, `remixes:${id}`, Infinity, 1000);
  const found = [...apps];
  if (depth < 5) {
    for (const app of apps)
      found.push(...(await readRemixes(kv, app.id, depth + 1)));
  }
  return found;
}

/** Undoes a hide, for the app and for the remixes hidden along with it. */
async function restore(kv: Kv, app: StoredApp) {
  await forgetReports(kv, app.id);
  await showApp(kv, { ...app, status: "cleared" });
  await restoreRemixes(kv, app.id);
}

const showApp = async (kv: Kv, app: StoredApp) => {
  await writeApp(kv, { ...app, hiddenWith: undefined });
  await kv.zrem("hidden", app.id);
};

/** Stops at any that was hidden for its own sake, and what came from it. */
async function restoreRemixes(kv: Kv, id: string, depth = 0) {
  const { apps } = await listFrom(kv, `remixes:${id}`, Infinity, 1000);
  for (const app of apps) {
    if (app.status === "hidden" && !app.hiddenWith) continue;
    if (app.status === "hidden") await showApp(kv, { ...app, status: "live" });
    if (depth < 5) await restoreRemixes(kv, app.id, depth + 1);
  }
}

/** Hidden apps, for maintainers. */
export async function listHidden(kv: Kv) {
  return (await listFrom(kv, "hidden", Infinity, 200)).apps;
}

/** Any app with its code, hidden or not, for maintainers. */
export async function inspectApp(kv: Kv, id: string) {
  const [app, code] = await Promise.all([
    readApp(kv, id),
    kv.get(`code:${id}`),
  ]);
  return app && { ...app, code };
}

async function readAccount(kv: Kv, id: string) {
  const stored = await kv.get(`account:${id}`);
  return stored ? (JSON.parse(stored) as Account) : null;
}

/**
 * `ban` removes the account’s apps and blocks the person’s sign-ins. It also
 * works from a report, after they deleted the app or even the account.
 */
export async function moderate(kv: Kv, id: string, action: ModerationAction) {
  const app = await readApp(kv, id);
  if (action === "ban") {
    const report = (await listReports(kv)).find(({ appId }) => appId === id);
    const creatorId = app?.creatorId ?? report?.creatorId;
    if (!creatorId) return false;
    const person = (await readAccount(kv, creatorId))?.person ?? report?.person;
    if (!person) return false;
    await kv.set(`banned:${person}`, "1");
    await removeAllApps(kv, creatorId, true);
    return true;
  }
  if (!app) return false;
  if (action === "restore") await restore(kv, app);
  else await hideRemixes(kv, id);
  if (action === "hide") await hideApp(kv, app);
  if (action === "remove") await removeApp(kv, app);
  return true;
}
