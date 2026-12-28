/** The mini app record, its limits, and the choices creators pick from. */

export const LIMITS = {
  name: 30,
  tagline: 80,
  codeBytes: 256 * 1024,
  note: 500,
} as const;

/** SF Symbol names. `ios/Mirage/Models/AppIcon.swift` holds the same list. */
export const SYMBOLS = [
  "sparkles",
  "star.fill",
  "heart.fill",
  "bolt.fill",
  "flame.fill",
  "drop.fill",
  "leaf.fill",
  "moon.stars.fill",
  "sun.max.fill",
  "cloud.fill",
  "gamecontroller.fill",
  "puzzlepiece.fill",
  "dice.fill",
  "trophy.fill",
  "target",
  "music.note",
  "paintbrush.fill",
  "pencil",
  "camera.fill",
  "book.fill",
  "graduationcap.fill",
  "brain.head.profile",
  "lightbulb.fill",
  "checklist",
  "calendar",
  "clock.fill",
  "timer",
  "stopwatch.fill",
  "function",
  "chart.bar.fill",
  "dollarsign.circle.fill",
  "cart.fill",
  "fork.knife",
  "cup.and.saucer.fill",
  "dumbbell.fill",
  "figure.run",
  "bed.double.fill",
  "house.fill",
  "map.fill",
  "airplane",
  "car.fill",
  "pawprint.fill",
  "globe",
  "text.bubble.fill",
  "gift.fill",
  "wrench.and.screwdriver.fill",
  "atom",
  "waveform",
  "fish.fill",
  "hare.fill",
  "bird.fill",
  "snowflake",
  "flag.checkered",
  "square.stack.3d.up.fill",
] as const;

export const COLORS = [
  "blue",
  "indigo",
  "purple",
  "pink",
  "red",
  "orange",
  "green",
  "teal",
  "brown",
  "gray",
] as const;

/**
 * Mirage is rated 13+, so nothing above that may be posted and no mini app can
 * exceed the rating of the app that hosts it (guideline 4.7.5).
 */
export const AGE_RATINGS = ["4+", "9+", "13+"] as const;

export const REPORT_REASONS = [
  "sexual",
  "violent",
  "hateful",
  "scam",
  "privacy",
  "copyright",
  "broken",
  "other",
] as const;

export type AgeRating = (typeof AGE_RATINGS)[number];
export type ReportReason = (typeof REPORT_REASONS)[number];

export type AppSummary = {
  id: string;
  name: string;
  tagline: string;
  symbol: string;
  color: string;
  ageRating: AgeRating;
  creatorId: string;
  creatorName: string;
  createdAt: number;
  updatedAt: number;
  remixOf: RemixCredit | null;
};

/** `original` is null once the original was deleted or hidden. */
export type RemixCredit = {
  original: {
    id: string;
    name: string;
    creatorId: string;
    creatorName: string;
  } | null;
};

export type AppDraft = Pick<
  AppSummary,
  "name" | "tagline" | "symbol" | "color" | "ageRating"
> & { code: string };

export type Invalid = { error: string; message: string };

export const APP_ID = /^[A-Za-z0-9]{12}$/;
export const CREATOR_NAME = /^[A-Za-z0-9_]{3,20}$/;

function cleanLine(value: unknown, max: number) {
  if (typeof value !== "string") return null;
  // Control and bidirectional characters can disguise what a name says.
  const text = value
    .normalize("NFC")
    .replace(/[\p{Cc}\p{Cf}]/gu, "")
    .replace(/\s+/g, " ")
    .trim();
  return text.length > 0 && text.length <= max ? text : null;
}

const oneOf = <T extends string>(
  options: readonly T[],
  value: unknown,
): value is T => (options as readonly unknown[]).includes(value);

export function parseDraft(body: Record<string, unknown>): AppDraft | Invalid {
  const name = cleanLine(body.name, LIMITS.name);
  if (!name) {
    return {
      error: "bad-name",
      message: `Give your app a name of up to ${LIMITS.name} characters.`,
    };
  }
  const tagline = cleanLine(body.tagline, LIMITS.tagline);
  if (!tagline) {
    return {
      error: "bad-tagline",
      message: `Describe your app in up to ${LIMITS.tagline} characters.`,
    };
  }
  if (!oneOf(AGE_RATINGS, body.ageRating)) {
    return {
      error: "bad-age-rating",
      message: "Mirage only accepts apps suitable for ages 13 and up.",
    };
  }
  const { code } = body;
  if (typeof code !== "string" || !/<html[\s>]/i.test(code)) {
    return { error: "bad-code", message: "This app has no code to post." };
  }
  if (Buffer.byteLength(code) > LIMITS.codeBytes) {
    return { error: "too-large", message: "This app is too large to post." };
  }
  return {
    name,
    tagline,
    // The model picks these, and a newer app may offer more than this server
    // knows. Neither is worth stopping someone from sharing.
    symbol: oneOf(SYMBOLS, body.symbol) ? body.symbol : SYMBOLS[0],
    color: oneOf(COLORS, body.color) ? body.color : COLORS[0],
    ageRating: body.ageRating,
    code,
  };
}
