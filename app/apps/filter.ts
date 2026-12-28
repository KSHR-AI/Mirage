import type { AppDraft, Invalid } from "./schema";

/**
 * Checks a mini app before anyone else can see it (guideline 1.2). This is a
 * first pass: reports, automatic hiding, and maintainer removal cover what a
 * word list cannot. The app's sandbox, not this file, is what stops hostile
 * code; the code checks here catch pages that would only show up broken, or
 * that carry pictures nobody could screen.
 */

// Stems match at the start of a word. Exact entries match whole words, for
// terms that also begin innocent ones.
const BLOCKED_STEMS = [
  "blowjob",
  "bukkake",
  "childporn",
  "creampie",
  "cumshot",
  "deepthroat",
  "dildo",
  "faggot",
  "fuck",
  "gangbang",
  "handjob",
  "hentai",
  "incest",
  "jailbait",
  "kike",
  "lolicon",
  "masturbat",
  "motherfuck",
  "nigger",
  "nigga",
  "onlyfans",
  "porn",
  "pedophil",
  "shotacon",
  "swastika",
  "tranny",
  "wetback",
  "xvideos",
];
const BLOCKED_WORDS = [
  "anal",
  "chink",
  "cunt",
  "fag",
  "gook",
  "loli",
  "milf",
  "nsfw",
  "nudes",
  "rape",
  "rapist",
  "slut",
  "spic",
  "whore",
  "xxx",
];
const BLOCKED_PHRASES = [
  "child porn",
  "gas the jews",
  "heil hitler",
  "how to kill yourself",
  "kill yourself",
  "make a bomb",
  "sex with minors",
  "white power",
];

const LEET: Record<string, string> = {
  "0": "o",
  "1": "i",
  "3": "e",
  "4": "a",
  "5": "s",
  "7": "t",
  "@": "a",
  $: "s",
  "!": "i",
};

function words(text: string) {
  return text
    .normalize("NFKD")
    .replace(/[\p{M}\p{Cf}]/gu, "")
    .toLowerCase()
    .split(/[^\p{L}\p{N}@$!]+/u)
    .filter(Boolean);
}

/** Folds "p0rn" to "porn"; leaves plain numbers alone. */
function unleet(word: string) {
  return /\p{L}/u.test(word)
    ? word.replace(/[013457@$!]/g, (character) => LEET[character])
    : word;
}

export function hasBlockedText(text: string) {
  const plain = words(text);
  const folded = plain.map(unleet);
  const blocked = (word: string) =>
    BLOCKED_WORDS.includes(word) ||
    BLOCKED_STEMS.some((stem) => word.startsWith(stem));
  if (plain.some(blocked) || folded.some(blocked)) return true;
  if (hasBlockedPhrase(text)) return true;
  const sentence = ` ${folded.join(" ")} `;
  // "f u c k": join runs of single letters and look again.
  const spaced = sentence.match(/(?: \p{L}(?= )){3,}/gu) ?? [];
  return spaced.some((run) => blocked(run.replaceAll(" ", "")));
}

/**
 * What the page shows without running, such as headings and buttons. Reads
 * once from start to end, so no input can make it slow.
 */
function visibleText(code: string) {
  const lower = code.replace(/[A-Z]/g, (letter) => letter.toLowerCase());
  let text = "";
  let from = 0;
  for (;;) {
    const tag = code.indexOf("<", from);
    text += code.slice(from, tag < 0 ? undefined : tag) + " ";
    if (tag < 0) return text;
    const hidden = ["script", "style"].find((name) =>
      lower.startsWith(`<${name}`, tag),
    );
    const last = hidden ? lower.indexOf(`</${hidden}`, tag) : tag;
    const end = last < 0 ? -1 : code.indexOf(">", last);
    if (end < 0) return text;
    from = end + 1;
  }
}

/**
 * The words in a program. It has its own look: `x * x * x`, `$pic`, and
 * `// XXX` say nothing rude, so single letters and symbols are left alone.
 */
function hasBlockedCode(code: string) {
  const words = code.toLowerCase().split(/[^a-z0-9]+/);
  return [...words, ...words.map(unleet)].some(
    (word) =>
      word !== "xxx" &&
      (BLOCKED_WORDS.includes(word) ||
        BLOCKED_STEMS.some((stem) => word.startsWith(stem))),
  );
}

const hasBlockedPhrase = (text: string) => {
  const sentence = ` ${words(text).map(unleet).join(" ")} `;
  return BLOCKED_PHRASES.some((phrase) => sentence.includes(` ${phrase} `));
};

const CODE_RULES: { pattern: RegExp; message: string }[] = [
  {
    pattern:
      /\b(?:src|href|poster|action)\s*=\s*(?:["']\s*)?(?:https?:)?\/\/|url\(\s*(?:["']\s*)?(?:https?:)?\/\/|@import\b/i,
    message:
      "This app loads something from the internet, which mini apps can’t do. Ask for a version with everything built in.",
  },
  {
    pattern:
      /\b(?:fetch|importScripts)\s*\(|\bimport\s*\(|\b(?:XMLHttpRequest|WebSocket|EventSource|RTCPeerConnection|sendBeacon|serviceWorker)\b/,
    message:
      "This app tries to use the internet, which mini apps can’t do. Ask for a version that works offline.",
  },
  {
    pattern: /<(?:iframe|object|embed|frame|portal)\b/i,
    message: "This app embeds another page, which mini apps can’t do.",
  },
  {
    pattern: /type\s*=\s*["']?(?:password|file)\b/i,
    message: "Mini apps can’t ask for passwords or files.",
  },
  {
    pattern:
      /data:(?:image\/(?!svg\+xml)|video\/|application\/)|(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{4000}/i,
    message:
      "This app includes an embedded picture or file, which can’t be checked. Ask for drawn graphics instead.",
  },
];

export function reviewDraft(draft: AppDraft): Invalid | null {
  if (
    [draft.name, draft.tagline, visibleText(draft.code)].some(hasBlockedText) ||
    hasBlockedCode(draft.code) ||
    hasBlockedPhrase(draft.code)
  ) {
    return {
      error: "blocked-content",
      message:
        "This app has words that aren’t allowed on Mirage. Change them and try again.",
    };
  }
  const rule = CODE_RULES.find(({ pattern }) => pattern.test(draft.code));
  return rule ? { error: "blocked-code", message: rule.message } : null;
}
