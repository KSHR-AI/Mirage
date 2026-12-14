import { getModelLabel } from "../registry/evidence";
import type { PublishedGame } from "../registry/schema";
/**
 * MirageML Bench entries: the model + harness pairs behind the published runs.
 *
 * Every field here is a recorded fact taken from a published run in
 * `submissions/*.json`. The leaderboard ranks runs, not pairs. There are no
 * maintainer scores: a run's standing comes only from Arena votes
 * (`app/arena`), and every run starts at the same Elo.
 */

export type ProviderKey =
  | "anthropic"
  | "openai"
  | "google"
  | "meta"
  | "moonshot"
  | "alibaba"
  | "xai"
  | "deepseek"
  | "tencent"
  | "zhipu"
  | "mistral"
  | "xiaomi"
  | "nvidia"
  | "unknown";

export type Provider = {
  name: string;
  /** Bar and badge color. */
  color: string;
  /** Monogram shown when there is no logo. */
  mark: string;
  /** Monogram text color on `color`. */
  ink: string;
  /** Logo under public/providers (LobeHub Icons, MIT). */
  logo?: string;
};

export const PROVIDERS: Record<ProviderKey, Provider> = {
  anthropic: {
    name: "Anthropic",
    color: "#c8775c",
    mark: "A",
    ink: "#fff",
    logo: "/providers/anthropic.svg",
  },
  openai: {
    name: "OpenAI",
    color: "#232323",
    mark: "O",
    ink: "#fff",
    logo: "/providers/openai.svg",
  },
  google: {
    name: "Google",
    color: "#34a853",
    mark: "G",
    ink: "#fff",
    logo: "/providers/google.svg",
  },
  meta: {
    name: "Meta",
    color: "#0b84ff",
    mark: "M",
    ink: "#fff",
    logo: "/providers/meta.svg",
  },
  moonshot: {
    name: "Moonshot AI",
    color: "#1677ff",
    mark: "K",
    ink: "#fff",
    logo: "/providers/moonshot.svg",
  },
  alibaba: {
    name: "Alibaba",
    color: "#ff6a00",
    mark: "Q",
    ink: "#fff",
    logo: "/providers/alibaba.svg",
  },
  xai: {
    name: "xAI",
    color: "#7a6fd6",
    mark: "x",
    ink: "#fff",
    logo: "/providers/xai.svg",
  },
  deepseek: {
    name: "DeepSeek",
    color: "#2f46e0",
    mark: "D",
    ink: "#fff",
    logo: "/providers/deepseek.svg",
  },
  tencent: {
    name: "Tencent",
    color: "#4fb3ff",
    mark: "T",
    ink: "#fff",
    logo: "/providers/tencent.svg",
  },
  zhipu: {
    name: "Z.ai",
    color: "#2b7bf2",
    mark: "Z",
    ink: "#fff",
    logo: "/providers/zhipu.svg",
  },
  mistral: {
    name: "Mistral",
    color: "#f03c12",
    mark: "M",
    ink: "#fff",
    logo: "/providers/mistral.svg",
  },
  xiaomi: {
    name: "Xiaomi",
    color: "#ff6900",
    mark: "mi",
    ink: "#fff",
    logo: "/providers/xiaomi.svg",
  },
  nvidia: {
    name: "NVIDIA",
    color: "#76b900",
    mark: "N",
    ink: "#fff",
    logo: "/providers/nvidia.svg",
  },
  unknown: { name: "Not recorded", color: "#8a8f98", mark: "?", ink: "#fff" },
};

export type Access = "public-api" | "no-public-api" | "unknown";

export type Entry = {
  id: string;
  /** Every model that built the runs, in the order the submitter gave. */
  models: readonly string[];
  harness: string;
  provider: ProviderKey;
  access: Access;
  /** Published runs in `submissions/` attributed to this pair; at least one. */
  runIds: readonly string[];
};

export const ENTRIES: readonly Entry[] = [
  {
    id: "gpt-6-astra-gpt-6-2-astra--codex",
    models: ["GPT-6-Astra", "GPT-6.2-Astra"],
    harness: "Codex",
    provider: "openai",
    access: "public-api",
    runIds: ["grand-theft-astra-002"],
  },
  {
    id: "gpt-6-3-astra-persistent--niteshift",
    models: ["GPT 6.3 Astra persistent"],
    harness: "Niteshift",
    provider: "openai",
    access: "unknown",
    runIds: ["grand-theft-astra-6-3"],
  },
  {
    id: "claude-opus-5-5--claude-code",
    models: ["Claude Opus 5.5"],
    harness: "Claude Code",
    provider: "anthropic",
    access: "public-api",
    runIds: ["port-solano-001", "slop-newyork-002"],
  },
  {
    id: "claude-fable-5-2--not-recorded",
    models: ["Claude Fable 5.2"],
    harness: "Harness not recorded",
    provider: "anthropic",
    access: "public-api",
    runIds: ["crosstown"],
  },
  {
    id: "claude-opus-5--claude-code",
    models: ["Claude Opus 5"],
    harness: "Claude Code",
    provider: "anthropic",
    access: "public-api",
    runIds: ["opus-sanfran"],
  },
  {
    id: "gpt-5-6-ultra--codex-desktop",
    models: ["GPT-5.6 Ultra"],
    harness: "Codex desktop",
    provider: "openai",
    access: "public-api",
    runIds: ["bayline-heat"],
  },
  {
    id: "gpt-6-astra--chatgpt-sites",
    models: ["GPT-6-Astra"],
    harness: "ChatGPT Sites",
    provider: "openai",
    access: "public-api",
    runIds: ["not-gta-6-seaplane"],
  },
];

/** One leaderboard row: a published run and the pair that built it. */
export type BenchRun = Omit<Entry, "id" | "runIds"> & {
  /** The run ID in `submissions/`; Arena Elo is keyed by it. */
  id: string;
  entryId: string;
};

export const BENCH_RUNS: readonly BenchRun[] = ENTRIES.flatMap(
  ({ id: entryId, runIds, ...pair }) =>
    runIds.map((id) => ({ ...pair, id, entryId })),
);

export function getEntry(id: string) {
  return ENTRIES.find((entry) => entry.id === id) ?? null;
}

/** The pair a published run belongs to, or null if it is not attributed. */
export function getEntryForRun(runId: string) {
  return ENTRIES.find((entry) => entry.runIds.includes(runId)) ?? null;
}

/** Joins a run's models, such as "GPT-6-Astra + GPT-6.2-Astra". */
export function getModelsLabel(entry: Pick<Entry, "models">) {
  return entry.models.join(" + ");
}

/**
 * The model names to show for a run: the attributed names when the run is on
 * the board, else what its record states.
 */
export function getRunModelsLabel(game: Pick<PublishedGame, "id" | "model">) {
  const entry = getEntryForRun(game.id);
  return entry ? getModelsLabel(entry) : getModelLabel(game);
}

export function getEntryLabel(entry: Pick<Entry, "models" | "harness">) {
  return `${getModelsLabel(entry)} · ${entry.harness}`;
}

export const HARNESSES: readonly string[] = [
  ...new Set(ENTRIES.map((entry) => entry.harness)),
].sort();
