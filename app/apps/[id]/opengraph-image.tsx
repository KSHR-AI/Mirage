import { notFound } from "next/navigation";
import { ImageResponse } from "next/og";
import { loadBrandMark, loadOgFonts, OG_SIZE } from "../../og/assets";
import { getAppSecret } from "../accounts";
import { getApp } from "../catalog";
import { getKv } from "../kv";
import { APP_ID } from "../schema";

export const alt = "A game on Mirage";
export const size = OG_SIZE;
export const contentType = "image/png";
export const dynamic = "force-dynamic";

/** The card a shared link unfolds into. */
export default async function Image({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  const kv = getKv();
  if (!kv || !getAppSecret() || !APP_ID.test(id)) notFound();
  const app = (await getApp(kv, id)) ?? notFound();
  const [mark, fonts] = await Promise.all([loadBrandMark(), loadOgFonts()]);
  return new ImageResponse(
    <div
      style={{
        width: "100%",
        height: "100%",
        display: "flex",
        alignItems: "center",
        gap: 56,
        padding: 72,
        color: "white",
        fontFamily: "Inter",
        background:
          "radial-gradient(circle at 20% 40%, #0b4fc4 0%, #0a1f55 42%, #06080e 80%)",
      }}
    >
      <img src={mark} alt="" width={300} height={300} />
      <div style={{ display: "flex", flexDirection: "column", flex: 1 }}>
        <div
          style={{
            fontFamily: "Barlow Condensed",
            fontWeight: 800,
            fontSize: app.name.length > 16 ? 92 : 124,
            lineHeight: 1,
          }}
        >
          {app.name}
        </div>
        <div style={{ fontSize: 38, marginTop: 24, opacity: 0.9 }}>
          {app.tagline}
        </div>
        <div style={{ fontSize: 30, marginTop: 28, color: "#8cc2ff" }}>
          {`by ${app.creatorName} · Play it on Mirage`}
        </div>
      </div>
    </div>,
    { ...OG_SIZE, fonts },
  );
}
