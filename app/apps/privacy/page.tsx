import type { Metadata } from "next";
import { Shell } from "../Shell";
import { SUPPORT_URL } from "../links";

export const metadata: Metadata = { title: "Privacy — Mirage" };

export default function PrivacyPage() {
  return (
    <Shell>
      <h1>Privacy</h1>
      <p>This covers the Mirage app for iPhone and the pages under /apps.</p>
      <h2>What stays on your iPhone</h2>
      <p>
        Your ChatGPT sign-in, email address, drafts, the games you’ve seen and
        liked, and the creators you’ve blocked. What you type into a mini app
        also stays on your iPhone: mini apps can’t reach the internet.
      </p>
      <h2>What goes to OpenAI</h2>
      <p>
        When you make or change an app, Mirage sends your description and the
        app’s code from your iPhone to OpenAI using your ChatGPT plan. Mirage
        asks OpenAI not to store the response. OpenAI’s own privacy policy
        applies.
      </p>
      <h2>What Mirage stores</h2>
      <ul>
        <li>
          A scrambled ID made from your ChatGPT account, so we recognize you
          without keeping your name or email.
        </li>
        <li>The creator name you choose.</li>
        <li>Apps you post, which are public.</li>
        <li>Reports you send, kept for 180 days.</li>
        <li>
          A scrambled form of your network address, kept for up to 180 days, to
          limit abuse.
        </li>
      </ul>
      <p>
        When you sign in, Mirage’s server checks OpenAI’s proof of who you are,
        which can include your name and email, then discards it. Your ChatGPT
        access never reaches the server.
      </p>
      <p>Mirage has no ads and doesn’t sell or share data for advertising.</p>
      <h2>Deleting your data</h2>
      <p>
        In Mirage, open You, then the … menu, then Delete account. That removes
        your account and every app you posted. We keep its scrambled ID with any
        reports about your apps for up to 180 days, and for as long as a ban
        lasts, so nobody can dodge a review by starting over.
      </p>
      <h2>Questions</h2>
      <p>
        <a href={SUPPORT_URL}>Contact us</a>.
      </p>
    </Shell>
  );
}
