import type { Metadata } from "next";
import { notFound } from "next/navigation";
import styles from "../Apps.module.css";
import { Shell, Tile } from "../Shell";
import { getAppSecret } from "../accounts";
import { getApp } from "../catalog";
import { getKv } from "../kv";
import { appDeepLink } from "../links";
import { APP_ID } from "../schema";

export const dynamic = "force-dynamic";

type Props = { params: Promise<{ id: string }> };

async function load({ params }: Props) {
  const { id } = await params;
  const kv = getKv();
  if (!kv || !getAppSecret() || !APP_ID.test(id)) notFound();
  return (await getApp(kv, id)) ?? notFound();
}

export async function generateMetadata(props: Props): Promise<Metadata> {
  const app = await load(props);
  const title = `${app.name} on Mirage`;
  const description = app.tagline;
  return {
    title,
    description,
    openGraph: {
      title,
      description,
      siteName: "Mirage",
      type: "website",
      url: `/apps/${app.id}`,
    },
    twitter: { card: "summary_large_image", title, description },
  };
}

/** Describes one mini app. Its code runs only inside the iOS app's sandbox. */
export default async function AppPage(props: Props) {
  const app = await load(props);
  return (
    <Shell>
      <div className={styles.detail}>
        <Tile name={app.name} color={app.color} />
        <h1>{app.name}</h1>
        <p>{app.tagline}</p>
        <p className={styles.meta}>
          By {app.creatorName} · Ages {app.ageRating}
        </p>
        <a className={styles.open} href={appDeepLink(app.id)}>
          Open in Mirage
        </a>
        <p className={styles.meta}>You need Mirage on your iPhone to use it.</p>
      </div>
    </Shell>
  );
}
