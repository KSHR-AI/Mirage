import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { GET as listRoute, POST as post } from "../api/mirage/apps/route";
import {
  DELETE as remove,
  GET as read,
  PUT as update,
} from "../api/mirage/apps/[id]/route";
import { POST as report } from "../api/mirage/apps/[id]/report/route";
import {
  DELETE as deleteMe,
  GET as me,
  PATCH as rename,
} from "../api/mirage/me/route";
import {
  GET as reports,
  POST as moderate,
} from "../api/mirage/moderation/route";
import { openSession } from "./accounts";
import { MemoryKv, type Kv } from "./kv";

const globalKv = globalThis as typeof globalThis & { __mirageAppKv?: Kv };
const ADMIN = "maintainer-token-for-tests-0123456789";
let kv: MemoryKv;

beforeEach(() => {
  kv = new MemoryKv();
  globalKv.__mirageAppKv = kv;
  vi.stubEnv("MIRAGE_ADMIN_TOKEN", ADMIN);
});
afterEach(() => {
  delete globalKv.__mirageAppKv;
  vi.unstubAllEnvs();
});

function request(
  { token, body, ip }: { token?: string; body?: object; ip?: string },
  url = "http://mirage.test/",
) {
  return new Request(url, {
    method: "POST",
    headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(ip ? { "x-forwarded-for": ip } : {}),
    },
    body: JSON.stringify(body ?? {}),
  });
}
const at = (id: string) => ({ params: Promise.resolve({ id }) });

async function creator(subject: string, name?: string, clientId = "oaiapp_a") {
  const session = await openSession(kv, "s".repeat(32), {
    issuer: "https://auth.openai.com",
    subject,
    clientId,
    nonce: "n",
  });
  const token = session!.token;
  if (name) await rename(request({ token, body: { name } }));
  return token;
}

const draft = {
  name: "Tip Split",
  tagline: "Split a bill",
  symbol: "fork.knife",
  color: "green",
  ageRating: "4+",
  code: "<!doctype html><html><body>Hi</body></html>",
};

async function publish(token: string, changes: object = {}) {
  const response = await post(
    request({ token, body: { ...draft, ...changes } }),
  );
  return { status: response.status, body: await response.json() };
}
const feed = async () =>
  (await (await listRoute(new Request("http://mirage.test/"))).json()).apps;

describe("posting", () => {
  it("needs a session and a creator name", async () => {
    expect((await publish("x".repeat(30))).status).toBe(401);
    const token = await creator("u1");
    expect((await publish(token)).body.error).toBe("needs-name");
  });

  it("puts the app in the feed and serves its code", async () => {
    const { body } = await publish(await creator("u1", "ana"));
    expect((await feed())[0]).toMatchObject({
      name: "Tip Split",
      creatorName: "ana",
    });
    const opened = await (await read(request({}), at(body.app.id))).json();
    expect(opened.app.code).toBe(draft.code);
  });

  it("lets only the creator change or delete an app", async () => {
    const [ana, bo] = [await creator("u1", "ana"), await creator("u2", "bo_")];
    const { id } = (await publish(ana)).body.app;
    const change = { ...draft, name: "Tip Split 2" };
    const put = (token: string) =>
      update(request({ token, body: change }), at(id));
    expect((await put(bo)).status).toBe(404);
    expect((await remove(request({ token: bo }), at(id))).status).toBe(404);
    expect((await put(ana)).status).toBe(200);
    expect((await feed())[0].name).toBe("Tip Split 2");
    expect((await remove(request({ token: ana }), at(id))).status).toBe(200);
    expect(await feed()).toEqual([]);
  });

  it.each([
    [{ name: "" }, "bad-name"],
    [{ tagline: "x".repeat(81) }, "bad-tagline"],
    [{ symbol: "applelogo" }, "bad-icon"],
    [{ ageRating: "18+" }, "bad-age-rating"],
    [{ code: "hello" }, "bad-code"],
    [{ code: `<html>${"é".repeat(131_100)}` }, "too-large"],
    [{ name: "Free p0rn" }, "blocked-content"],
    [{ tagline: "f u c k this" }, "blocked-content"],
    [{ code: "<html><script>fetch('/x')</script>" }, "blocked-code"],
    [{ code: '<html><img src="//evil.example/x">' }, "blocked-code"],
    [{ code: "<html><input type=password>" }, "blocked-code"],
    [{ code: '<html><img src="data:image/png;base64,AAAA">' }, "blocked-code"],
  ])("refuses %o", async (changes, error) => {
    expect(
      (await publish(await creator("u1", "ana"), changes)).body.error,
    ).toBe(error);
    expect(await feed()).toEqual([]);
  });

  it.each([
    { tagline: "Analyze grapes in Scunthorpe" },
    { code: '<html><svg xmlns="http://www.w3.org/2000/svg"></svg>' },
  ])("accepts %o", async (changes) => {
    expect((await publish(await creator("u1", "ana"), changes)).status).toBe(
      201,
    );
  });
});

describe("creator names", () => {
  it("are unique, whatever the case, and cannot be changed", async () => {
    const ana = await creator("u1", "ana");
    const bo = await creator("u2");
    const name = async (token: string, value: string) =>
      (await rename(request({ token, body: { name: value } }))).status;
    expect(await name(bo, "ANA")).toBe(409);
    expect(await name(ana, "someone")).toBe(409);
    expect(await name(bo, "a b")).toBe(400);
  });
});

describe("moderation", () => {
  const send = (id: string, ip: string) =>
    report(request({ ip, body: { reason: "scam" } }), at(id));
  const act = (appId: string, action: string, token = ADMIN) =>
    moderate(request({ token, body: { appId, action } }));

  it("hides an app after three different people report it", async () => {
    const token = await creator("u1", "ana");
    const { id } = (await publish(token)).body.app;
    for (let i = 0; i < 4; i += 1) await send(id, "1.1.1.1");
    await send(id, "2.2.2.2");
    expect(await feed()).toHaveLength(1);
    await send(id, "3.3.3.3");
    expect(await feed()).toEqual([]);
    expect((await read(request({}), at(id))).status).toBe(404);
    const own = await (await me(request({ token }))).json();
    expect(own.apps[0].underReview).toBe(true);

    await act(id, "restore");
    await send(id, "4.4.4.4");
    expect(await feed()).toHaveLength(1);
  });

  it("shows reports to maintainers only", async () => {
    const { id } = (await publish(await creator("u1", "ana"))).body.app;
    await send(id, "1.1.1.1");
    expect((await reports(request({}))).status).toBe(404);
    const listed = await (await reports(request({ token: ADMIN }))).json();
    expect(listed.reports[0]).toMatchObject({ appId: id, reason: "scam" });
    expect((await act(id, "remove", "x".repeat(37))).status).toBe(404);
    vi.stubEnv("MIRAGE_ADMIN_TOKEN", "");
    expect((await reports(request({ token: ADMIN }))).status).toBe(404);
  });

  it("bans the person under every client ID", async () => {
    const token = await creator("u1", "ana");
    const { id } = (await publish(token)).body.app;
    await act(id, "ban");
    expect(await feed()).toEqual([]);
    expect((await publish(token)).status).toBe(401);
    await expect(creator("u1", undefined, "oaiapp_b")).rejects.toThrow();
  });
});

it("deletes the account, its apps, and its name", async () => {
  const token = await creator("u1", "ana");
  await publish(token);
  await deleteMe(request({ token }));
  expect(await feed()).toEqual([]);
  expect((await me(request({ token }))).status).toBe(401);
  await creator("u2", "ana");
  expect(JSON.stringify(await kv.get("name:ana"))).not.toBe("null");
});
