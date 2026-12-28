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
import { publishApp } from "./catalog";
import { reviewDraft } from "./filter";
import type { AppDraft } from "./schema";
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
async function list(query = ""): Promise<{ name: string }[]> {
  const url = `http://mirage.test/?${query}`;
  return (await (await listRoute(new Request(url))).json()).apps;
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
    expect((await put(bo)).status).toBe(403);
    expect((await remove(request({ token: bo }), at(id))).status).toBe(403);
    expect(
      (await remove(request({ token: bo }), at("missingApp12"))).status,
    ).toBe(404);
    expect((await put(ana)).status).toBe(200);
    expect((await feed())[0].name).toBe("Tip Split 2");
    expect((await remove(request({ token: ana }), at(id))).status).toBe(200);
    expect(await feed()).toEqual([]);
  });

  it.each([
    [{ name: "" }, "bad-name"],
    [{ tagline: "x".repeat(81) }, "bad-tagline"],
    [{ ageRating: "18+" }, "bad-age-rating"],
    [{ code: "hello" }, "bad-code"],
    [{ code: `<html>${"é".repeat(131_100)}` }, "too-large"],
    [{ name: "Free p0rn" }, "blocked-content"],
    [{ tagline: "f u c k this" }, "blocked-content"],
    [{ code: "<html><h1>f u c k</h1>" }, "blocked-content"],
    [{ code: "<html><script>say('p0rn')</script>" }, "blocked-content"],
    [
      { code: "<html><script>say('kill yourself')</script>" },
      "blocked-content",
    ],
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
    {
      code: "<html><script>x * x * x; rect(x, x, x); [f, a, g]; $pic(); // XXX</script>",
    },
  ])("accepts %o", async (changes) => {
    expect((await publish(await creator("u1", "ana"), changes)).status).toBe(
      201,
    );
  });
});

it.each([
  "<",
  "<script ",
  "<a ",
  "src=\n ",
  "url( ",
  "a ",
  "Aa0+/",
  "x".repeat(3999) + " ",
])("checks a repetitive page quickly (%#)", (piece) => {
  const code = "<html>" + piece.repeat(250_000 / piece.length);
  const start = performance.now();
  reviewDraft({ ...draft, code } as AppDraft);
  expect(performance.now() - start).toBeLessThan(1500);
});

it("shares a game with an icon it doesn’t know", async () => {
  const token = await creator("u1", "ana");
  await publish(token, { symbol: "applelogo", color: "beige" });
  expect(await list("")).toMatchObject([{ symbol: "sparkles", color: "blue" }]);
});

it("finds apps by ID", async () => {
  const token = await creator("u1", "ana");
  const { id } = (await publish(token)).body.app;
  await publish(token, { name: "Star Catcher" });
  expect(await list(`ids=${id},missingApp12,../x`)).toHaveLength(1);
});

describe("remixes", () => {
  it("credit the original for as long as it is up", async () => {
    const [ana, bo] = [await creator("u1", "ana"), await creator("u2", "bo_")];
    const { id } = (await publish(ana)).body.app;
    const remix = await publish(bo, { name: "Remix", remixOf: id });
    expect(remix.body.app.remixOf.original).toMatchObject({
      name: "Tip Split",
      creatorName: "ana",
    });
    await deleteMe(request({ token: ana }));
    expect((await feed())[0].remixOf).toEqual({ original: null });
    expect(JSON.stringify(await feed())).not.toContain("ana");
  });

  it("need an original that is up", async () => {
    const token = await creator("u1", "ana");
    for (const remixOf of ["missingApp12", "../x", 7, null]) {
      expect((await publish(token, { remixOf })).body.error).toBe(
        "original-gone",
      );
    }
  });

  it("are hidden for review when a maintainer takes the original down", async () => {
    const [ana, bo] = [await creator("u1", "ana"), await creator("u2", "bo_")];
    const { id } = (await publish(ana)).body.app;
    const remix = (await publish(bo, { remixOf: id })).body.app;
    await publish(bo, { remixOf: remix.id });
    await publish(bo, { name: "Unrelated" });
    await moderate(
      request({ token: ADMIN, body: { appId: id, action: "remove" } }),
    );
    expect((await feed()).map((app: { name: string }) => app.name)).toEqual([
      "Unrelated",
    ]);
  });
});

it("lists every app someone made", async () => {
  const token = await creator("u1", "ana");
  const { account } = await (await me(request({ token }))).json();
  for (let i = 0; i < 35; i += 1) {
    await publishApp(kv, account, draft as AppDraft);
  }
  const own = await (await me(request({ token }))).json();
  expect(own.apps).toHaveLength(35);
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
  const send = (id: string, from: { ip?: string; token?: string }) =>
    report(request({ ...from, body: { reason: "scam" } }), at(id));
  /** Three signed-in people are enough to hide an app. */
  const sendThree = async (id: string, names: string[]) => {
    for (const name of names) await send(id, { token: await creator(name) });
  };
  const inspect = async (query = "") =>
    (
      await reports(
        new Request(`http://mirage.test/?${query}`, {
          headers: { authorization: `Bearer ${ADMIN}` },
        }),
      )
    ).json();
  const act = (appId: string, action: string, token = ADMIN) =>
    moderate(request({ token, body: { appId, action } }));

  it("hides an app after three different people report it", async () => {
    const token = await creator("u1", "ana");
    const { id } = (await publish(token)).body.app;
    const bo = await creator("u2");
    for (let i = 0; i < 4; i += 1) await send(id, { token: bo });
    await send(id, { token: await creator("u3") });
    expect(await feed()).toHaveLength(1);
    await send(id, { ip: "3.3.3.3" });
    expect(await feed()).toEqual([]);
    expect((await read(request({}), at(id))).status).toBe(404);
    const own = await (await me(request({ token }))).json();
    expect(own.apps[0].underReview).toBe(true);

    // Maintainers can still look at it, and at everything else that's hidden.
    expect((await inspect()).hidden).toMatchObject([{ id }]);
    expect((await inspect(`app=${id}`)).app.code).toBe(draft.code);
    // An update doesn't put it back.
    const put = () => update(request({ token, body: draft }), at(id));
    expect((await (await put()).json()).app.underReview).toBe(true);

    await act(id, "restore");
    await sendThree(id, ["u4", "u5", "u6"]);
    expect(await feed()).toHaveLength(1);
    expect((await inspect()).hidden).toEqual([]);
    // New code needs three new reports.
    expect((await (await put()).json()).app.underReview).toBe(false);
    await sendThree(id, ["u7", "u8"]);
    expect(await feed()).toHaveLength(1);
    // Those can come from people who reported the old code.
    await send(id, { token: bo });
    expect(await feed()).toEqual([]);
  });

  it("never lets people who aren't signed in hide an app", async () => {
    const { id } = (await publish(await creator("u1", "ana"))).body.app;
    for (let i = 1; i < 9; i += 1) await send(id, { ip: `${i}.1.1.1` });
    await send(id, { ip: "2001:db8:1::1" });
    await send(id, { token: await creator("u2") });
    expect(await feed()).toHaveLength(1);
    // One IPv6 connection is one reporter, whatever address it uses.
    const before = (await inspect()).reports.length;
    await send(id, { ip: "2001:0db8:1:ff::9" });
    expect((await inspect()).reports).toHaveLength(before);
  });

  it("brings remixes back with the original", async () => {
    const [ana, bo] = [await creator("u1", "ana"), await creator("u2", "bo_")];
    const { id } = (await publish(ana)).body.app;
    const remix = (await publish(bo, { remixOf: id })).body.app;
    await publish(bo, { remixOf: remix.id });
    const bad = (await publish(bo, { remixOf: id })).body.app;
    await act(bad.id, "hide");
    await act(id, "hide");
    expect(await feed()).toEqual([]);
    await act(id, "restore");
    expect(await feed()).toHaveLength(3);
    expect((await inspect()).hidden).toMatchObject([{ id: bad.id }]);

    // One hidden for its own sake keeps what came from it hidden too.
    await act(id, "hide");
    await act(remix.id, "hide");
    await act(id, "restore");
    expect(await feed()).toHaveLength(1);
    await act(remix.id, "restore");
    expect(await feed()).toHaveLength(3);
  });

  it("shows reports to maintainers only", async () => {
    const { id } = (await publish(await creator("u1", "ana"))).body.app;
    await send(id, { ip: "1.1.1.1" });
    expect((await reports(request({}))).status).toBe(404);
    const listed = await (await reports(request({ token: ADMIN }))).json();
    expect(listed.reports[0]).toMatchObject({ appId: id, reason: "scam" });
    expect((await act(id, "remove", "x".repeat(37))).status).toBe(404);
    vi.stubEnv("MIRAGE_ADMIN_TOKEN", "");
    expect((await reports(request({ token: ADMIN }))).status).toBe(404);
  });

  it("accepts any token without spaces", async () => {
    const token = `${"a/+".repeat(14)}==`;
    vi.stubEnv("MIRAGE_ADMIN_TOKEN", token);
    expect((await reports(request({ token }))).status).toBe(200);
  });

  it("bans from a report on an app that was deleted since", async () => {
    const token = await creator("u1", "ana");
    const { id } = (await publish(token)).body.app;
    const other = (await publish(token)).body.app;
    await publish(await creator("u2", "bo_"), { remixOf: other.id });
    await send(id, { ip: "1.1.1.1" });
    await remove(request({ token }), at(id));
    expect((await act("missingApp12", "ban")).status).toBe(404);
    expect((await act(id, "ban")).status).toBe(200);
    expect(await feed()).toEqual([]);
    expect((await publish(token)).status).toBe(401);
  });

  it("bans someone who deleted their account", async () => {
    const token = await creator("u1", "ana");
    const { id } = (await publish(token)).body.app;
    await send(id, { ip: "1.1.1.1" });
    await deleteMe(request({ token }));
    expect((await act(id, "ban")).status).toBe(200);
    await expect(creator("u1", "ana")).rejects.toThrow();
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
