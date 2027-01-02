import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { MemoryKv, type Kv } from "./kv";
import AppsPage, { metadata } from "./page";
import { publishApp } from "./catalog";
import SupportPage from "./support/page";

const globalKv = globalThis as typeof globalThis & { __mirageAppKv?: Kv };
let kv: MemoryKv;
const text = (html: string) =>
  html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ");
const appsPage = async () =>
  text(
    renderToStaticMarkup(await AppsPage({ searchParams: Promise.resolve({}) })),
  );

beforeEach(() => {
  kv = new MemoryKv();
  globalKv.__mirageAppKv = kv;
  vi.stubEnv("MIRAGE_APP_SECRET", "secret-for-tests-0123456789-abcdefgh");
});

afterEach(() => {
  delete globalKv.__mirageAppKv;
  vi.unstubAllEnvs();
});

// Mirage's makers post games too, so these pages can't say who made them all.
describe("who the public pages say made the apps", () => {
  it("credits both people and the team, with or without posts", async () => {
    const line =
      "Made with AI by people who use Mirage and by the team behind it.";
    expect(await appsPage()).toContain(line);
    await publishApp(
      kv,
      { id: "a", person: "p", name: "mirage_team", createdAt: 0 },
      {
        name: "Neon Taxi",
        tagline: "Weave through midnight traffic",
        symbol: "car.fill",
        color: "purple",
        ageRating: "4+",
        code: "<!doctype html><p>Hi</p>",
      },
    );
    const page = await appsPage();
    expect(page).toContain(line);
    expect(page).toContain("mirage_team");
    expect(page).not.toMatch(/describing what they wanted/);
  });

  it("doesn't say other people made every app", () => {
    expect(metadata.description).toBe(
      "Every mini app posted in Mirage for iOS.",
    );
    const support = text(renderToStaticMarkup(createElement(SupportPage)));
    expect(support).toContain("Anyone can use the apps posted in Mirage.");
  });
});
