import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import styles from "./Apps.module.css";
import { Shell, Tile } from "./Shell";
import { getAppSecret } from "./accounts";
import { listApps } from "./catalog";
import { getKv } from "./kv";
import { appPath } from "./links";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Apps on Mirage",
  description: "Every mini app posted in Mirage for iOS.",
};

/** The public index of mini apps that App Review guideline 4.7.4 asks for. */
export default async function AppsPage({
  searchParams,
}: {
  searchParams: Promise<{ before?: string }>;
}) {
  const kv = getKv();
  if (!kv || !getAppSecret()) notFound();
  const before = Number((await searchParams).before);
  const { apps, next } = await listApps(kv, before > 0 ? before : undefined);
  return (
    <Shell>
      <h1>Apps on Mirage</h1>
      <p>
        Made with AI by people who use Mirage and by the team behind it. They
        run in Mirage.
      </p>
      {apps.length === 0 ? <p>Nothing has been posted yet.</p> : null}
      <ul className={styles.list}>
        {apps.map((app) => (
          <li key={app.id}>
            <Link href={appPath(app.id)}>
              <Tile name={app.name} color={app.color} />
              <span>
                <strong>{app.name}</strong>
                <small>{app.tagline}</small>
                <small>
                  By {app.creatorName} · Ages {app.ageRating}
                </small>
              </span>
            </Link>
          </li>
        ))}
      </ul>
      {next ? <Link href={`/apps?before=${next}`}>Older apps</Link> : null}
    </Shell>
  );
}
