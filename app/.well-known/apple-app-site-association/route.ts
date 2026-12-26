import { BUNDLE_ID } from "../../apps/links";

export const dynamic = "force-dynamic";

/** Lets `/apps/ID` links open in Mirage once the Apple team ID is configured. */
export function GET() {
  const team = process.env.MIRAGE_APPLE_TEAM_ID ?? "";
  if (!/^[A-Z0-9]{10}$/.test(team)) {
    return new Response("Not found", { status: 404 });
  }
  const page = (path: string) => ({ "/": `/apps/${path}`, exclude: true });
  return Response.json({
    applinks: {
      details: [
        {
          appIDs: [`${team}.${BUNDLE_ID}`],
          components: [
            page("privacy"),
            page("terms"),
            page("support"),
            { "/": "/apps/?*" },
          ],
        },
      ],
    },
  });
}
