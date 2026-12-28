import type { Metadata } from "next";
import { Shell } from "../Shell";
import { SUPPORT_URL } from "../links";

export const metadata: Metadata = { title: "Rules — Mirage" };

export default function TermsPage() {
  return (
    <Shell>
      <h1>Rules</h1>
      <p>
        By posting on Mirage you agree to these rules. There is no tolerance for
        objectionable content or abusive people.
      </p>
      <h2>Don’t post</h2>
      <ul>
        <li>Sexual content, or anything that sexualizes minors.</li>
        <li>Hate, harassment, threats, or encouragement of self-harm.</li>
        <li>Realistic violence, or help with weapons, drugs, or crime.</li>
        <li>Scams, fake sign-in screens, or requests for passwords.</li>
        <li>Someone else’s work, brand, or personal details.</li>
        <li>Anything unsuitable for a 13-year-old.</li>
      </ul>
      <h2>What happens</h2>
      <p>
        Every app is checked before it’s posted, and anyone can report one or
        block its creator. Apps with several reports are hidden until we review
        them. We remove apps that break the rules and ban the people who post
        them.
      </p>
      <h2>Your apps</h2>
      <p>
        You keep what you make. Posting it lets Mirage show it and lets anyone
        use it in Mirage until you delete it. It also lets anyone remix it: make
        a new version that credits yours. Remixes other people posted stay up if
        you delete the original, without your name. Apps are made with AI and
        can be wrong, so don’t rely on them for medical, legal, financial, or
        safety decisions.
      </p>
      <h2>Report a problem</h2>
      <p>
        Use Report in the app, or <a href={SUPPORT_URL}>contact us</a>.
      </p>
    </Shell>
  );
}
