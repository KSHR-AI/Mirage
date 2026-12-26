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
  const sentence = ` ${folded.join(" ")} `;
  if (BLOCKED_PHRASES.some((phrase) => sentence.includes(` ${phrase} `)))
    return true;
  // "f u c k": join runs of single letters and look again.
  const spaced = sentence.match(/(?: \p{L}(?= )){3,}/gu) ?? [];
  return spaced.some((run) => blocked(run.replaceAll(" ", "")));
}

const CODE_RULES: { pattern: RegExp; message: string }[] = [
  {
    pattern:
      /\b(?:src|href|poster|action)\s*=\s*["']?\s*(?:https?:)?\/\/|url\(\s*["']?\s*(?:https?:)?\/\/|@import\b/i,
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
      /data:(?:image\/(?!svg\+xml)|video\/|application\/)|[A-Za-z0-9+/]{4000}/i,
    message:
      "This app includes an embedded picture or file, which can’t be checked. Ask for drawn graphics instead.",
  },
];

export function reviewDraft(draft: AppDraft): Invalid | null {
  if ([draft.name, draft.tagline, draft.code].some(hasBlockedText)) {
    return {
      error: "blocked-content",
      message:
        "This app has words that aren’t allowed on Mirage. Change them and try again.",
    };
  }
  const rule = CODE_RULES.find(({ pattern }) => pattern.test(draft.code));
  return rule ? { error: "blocked-code", message: rule.message } : null;
}
