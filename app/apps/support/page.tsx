import type { Metadata } from "next";
import { Shell } from "../Shell";
import { SUPPORT_URL } from "../links";

export const metadata: Metadata = { title: "Support — Mirage" };

export default function SupportPage() {
  return (
    <Shell>
      <h1>Support</h1>
      <p>
        <a href={SUPPORT_URL}>Contact the people who run Mirage</a>. That page
        is public, so leave out personal details.
      </p>
      <h2>Do I need a paid ChatGPT plan?</h2>
      <p>
        To make apps, yes: ChatGPT Plus or Pro. Anyone can use the apps other
        people post.
      </p>
      <h2>I hit a usage limit</h2>
      <p>
        Making apps uses your ChatGPT plan. Check it in{" "}
        <a href="https://chatgpt.com/settings/usage">
          ChatGPT’s usage settings
        </a>
        .
      </p>
      <h2>Someone posted something bad</h2>
      <p>
        Open the app’s menu in Mirage and choose Report. You can also block its
        creator, which hides everything they post.
      </p>
      <h2>Delete my account</h2>
      <p>In Mirage, open You, then Settings, then Delete account.</p>
    </Shell>
  );
}
