import Link from "next/link";
import styles from "./Apps.module.css";
import { SUPPORT_URL } from "./links";

/** Frame for the public pages of the Mirage iOS app. */
export function Shell({ children }: { children: React.ReactNode }) {
  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <Link href="/apps" className={styles.brand}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/icon.png" alt="" />
          Mirage
        </Link>
      </header>
      <main>{children}</main>
      <footer className={styles.footer}>
        <Link href="/apps">All apps</Link>
        <Link href="/apps/support">Support</Link>
        <Link href="/apps/terms">Rules</Link>
        <Link href="/apps/privacy">Privacy</Link>
        <a href={SUPPORT_URL}>Contact</a>
      </footer>
    </div>
  );
}

export function Tile({ name, color }: { name: string; color: string }) {
  return (
    <span className={styles.tile} data-color={color} aria-hidden="true">
      {[...name][0]}
    </span>
  );
}
