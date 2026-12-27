// Source: ../friday-chat/apps/mobile/src/features/friday-chat/chatTypes.ts @ e6fe2fd4a5c14c3fc3725e2619ee7da86ce0b28e

export function createUuid(): string {
  const bytes = new Uint8Array(16);
  if (typeof globalThis.crypto?.getRandomValues === "function") {
    globalThis.crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < 16; i += 1) bytes[i] = Math.floor(Math.random() * 256);
  }
  const b6 = bytes[6] ?? 0;
  const b8 = bytes[8] ?? 0;
  bytes[6] = (b6 & 0x0f) | 0x40;
  bytes[8] = (b8 & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export type ChatMode = "fast" | "thinking";

export function chatModelForMode(mode: ChatMode): string {
  return mode === "fast" ? "gemini-3.8-flash" : "gemini-helium";
}

export interface ChatSource {
  readonly url: string;
  readonly title: string;
  readonly site: string;
  readonly image?: string | undefined;
  readonly snippet?: string | undefined;
}

export interface ChatCitation {
  readonly text: string;
  readonly sources: ReadonlyArray<number>;
}

export interface ChatFile {
  readonly id: string;
  readonly name: string;
  readonly mime: string;
  readonly size: number;
  readonly data: string;
}

export interface ChatMessage {
  readonly id: string;
  readonly role: "user" | "friday";
  readonly text: string;
  readonly actions: ReadonlyArray<string>;
  readonly images: ReadonlyArray<string>;
  readonly at: number;
  readonly thought: string;
  readonly thoughtSeconds?: number | undefined;
  readonly queries: ReadonlyArray<string>;
  readonly sources: ReadonlyArray<ChatSource>;
  readonly citations: ReadonlyArray<ChatCitation>;
  readonly files: ReadonlyArray<ChatFile>;
  readonly feedback: number;
  readonly mode?: ChatMode | undefined;
  readonly versions: ReadonlyArray<ChatMessage>;
  readonly version: number;
}

export interface ChatSummary {
  readonly id: string;
  readonly title: string;
  readonly updated: number;
  readonly pinned: boolean;
  readonly archived: boolean;
}

export interface Chat extends ChatSummary {
  readonly messages: ReadonlyArray<ChatMessage>;
}

export interface ChatQuestionOption {
  readonly label: string;
  readonly description: string;
}

export interface ChatQuestion {
  readonly id: string;
  readonly header: string;
  readonly question: string;
  readonly options: ReadonlyArray<ChatQuestionOption>;
  readonly multiSelect: boolean;
}

export interface ChatQuestionAnswer {
  readonly selected: ReadonlyArray<string>;
  readonly text: string;
}

export interface PendingChatQuestion {
  readonly id: string;
  readonly title: string;
  readonly questions: ReadonlyArray<ChatQuestion>;
}

export interface ChatSearchHit {
  readonly id: string;
  readonly chat: string;
  readonly message: string;
  readonly title: string;
  readonly excerpt: string;
  readonly updated: number;
}

export class ChatHttpError extends Error {
  readonly status?: number | undefined;

  constructor(message: string, status?: number) {
    super(message);
    this.name = "ChatHttpError";
    this.status = status;
  }
}

export function createChatError(message: string, status?: number): ChatHttpError {
  return new ChatHttpError(message, status);
}

export interface TurnTransport {
  events(
    model: string,
    body: Record<string, unknown>,
    signal?: AbortSignal,
  ): AsyncIterable<Record<string, unknown>>;
}

export interface ChatTools {
  declarations(): Promise<ReadonlyArray<Record<string, unknown>>>;
  label(name: string, args: Record<string, unknown>): string;
  run(name: string, args: Record<string, unknown>): Promise<Record<string, unknown>>;
}

export function createMessage(
  role: "user" | "friday",
  text: string,
  options?: {
    readonly images?: ReadonlyArray<string>;
    readonly files?: ReadonlyArray<ChatFile>;
    readonly at?: number;
    readonly mode?: ChatMode;
  },
): ChatMessage {
  return {
    id: createUuid(),
    role,
    text,
    actions: [],
    images: options?.images ? [...options.images] : [],
    at: options?.at ?? Date.now() / 1000,
    thought: "",
    queries: [],
    sources: [],
    citations: [],
    files: options?.files ? [...options.files] : [],
    feedback: 0,
    mode: options?.mode,
    versions: [],
    version: 0,
  };
}

export function createEmptyChat(id?: string): Chat {
  return {
    id: id ?? createUuid(),
    title: "",
    updated: 0,
    messages: [],
    pinned: false,
    archived: false,
  };
}

export function chatSummaryOf(chat: Chat): ChatSummary {
  return {
    id: chat.id,
    title: chat.title,
    updated: chat.updated,
    pinned: chat.pinned,
    archived: chat.archived,
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function normalizeChat(raw: Record<string, unknown>, id: string): Chat {
  const rawMessages = Array.isArray(raw["messages"]) ? raw["messages"] : [];
  return {
    id,
    title: typeof raw["title"] === "string" ? raw["title"] : "",
    updated: typeof raw["updated"] === "number" ? raw["updated"] : 0,
    pinned: raw["pinned"] === true,
    archived: raw["archived"] === true,
    messages: rawMessages.filter(isRecord).map(normalizeMessage),
  };
}

function normalizeMessage(raw: Record<string, unknown>): ChatMessage {
  const role = raw["role"] === "user" ? "user" : "friday";
  const rawSources = Array.isArray(raw["sources"]) ? raw["sources"] : [];
  const rawCitations = Array.isArray(raw["citations"]) ? raw["citations"] : [];
  const rawFiles = Array.isArray(raw["files"]) ? raw["files"] : [];
  const rawVersions = Array.isArray(raw["versions"]) ? raw["versions"] : [];
  return {
    id: typeof raw["id"] === "string" && raw["id"].length > 0 ? raw["id"] : createUuid(),
    role,
    text: typeof raw["text"] === "string" ? raw["text"] : "",
    actions: Array.isArray(raw["actions"])
      ? raw["actions"].filter((x): x is string => typeof x === "string")
      : [],
    images: Array.isArray(raw["images"])
      ? raw["images"].filter((x): x is string => typeof x === "string")
      : [],
    at: typeof raw["at"] === "number" ? raw["at"] : 0,
    thought: typeof raw["thought"] === "string" ? raw["thought"] : "",
    thoughtSeconds: typeof raw["thoughtSeconds"] === "number" ? raw["thoughtSeconds"] : undefined,
    queries: Array.isArray(raw["queries"])
      ? raw["queries"].filter((x): x is string => typeof x === "string")
      : [],
    sources: rawSources
      .filter((s): s is Record<string, unknown> => isRecord(s) && typeof s["url"] === "string")
      .map((s) => {
        const url = String(s["url"]);
        return {
          url,
          title: typeof s["title"] === "string" ? s["title"] : url,
          site: typeof s["site"] === "string" ? s["site"] : "",
          image: typeof s["image"] === "string" ? s["image"] : undefined,
          snippet: typeof s["snippet"] === "string" ? s["snippet"] : undefined,
        };
      }),
    citations: rawCitations
      .filter((c): c is Record<string, unknown> => isRecord(c) && typeof c["text"] === "string")
      .map((c) => ({
        text: String(c["text"]),
        sources: Array.isArray(c["sources"])
          ? c["sources"].filter((n): n is number => typeof n === "number")
          : [],
      })),
    files: rawFiles
      .filter((f): f is Record<string, unknown> => isRecord(f) && typeof f["name"] === "string")
      .map((f) => ({
        id: typeof f["id"] === "string" ? f["id"] : createUuid(),
        name: String(f["name"]),
        mime: typeof f["mime"] === "string" ? f["mime"] : "application/octet-stream",
        size: typeof f["size"] === "number" ? f["size"] : 0,
        data: typeof f["data"] === "string" ? f["data"] : "",
      })),
    feedback: typeof raw["feedback"] === "number" ? raw["feedback"] : 0,
    mode: raw["mode"] === "fast" || raw["mode"] === "thinking" ? raw["mode"] : undefined,
    versions: rawVersions.filter(isRecord).map(normalizeMessage),
    version: typeof raw["version"] === "number" ? raw["version"] : 0,
  };
}

function normalizedSourceURLKey(url: string): string {
  const trimmed = url.trim();
  try {
    const parsed = new URL(trimmed);
    const host = parsed.hostname.toLowerCase();
    parsed.hostname = host.startsWith("www.") ? host.slice(4) : host;
    parsed.hash = "";
    if (parsed.pathname.length > 1 && parsed.pathname.endsWith("/")) {
      parsed.pathname = parsed.pathname.slice(0, -1);
    }
    const keysToRemove: string[] = [];
    parsed.searchParams.forEach((_, key) => {
      const lower = key.toLowerCase();
      if (lower.startsWith("utm_") || lower === "fbclid" || lower === "gclid") {
        keysToRemove.push(key);
      }
    });
    for (const key of keysToRemove) parsed.searchParams.delete(key);
    return parsed.toString();
  } catch (err) {
    if (err instanceof TypeError) return trimmed.toLowerCase();
    throw err;
  }
}

export function deduplicatedSourcesAndCitations(
  sources: ReadonlyArray<ChatSource>,
  citations: ReadonlyArray<ChatCitation>,
): {
  readonly sources: ReadonlyArray<ChatSource>;
  readonly citations: ReadonlyArray<ChatCitation>;
} {
  const deduped: ChatSource[] = [];
  const indexByKey = new Map<string, number>();
  const remap = new Map<number, number>();

  for (let oldIndex = 0; oldIndex < sources.length; oldIndex += 1) {
    const source = sources[oldIndex];
    if (!source) continue;
    const key = normalizedSourceURLKey(source.url);
    const existing = indexByKey.get(key);
    if (existing !== undefined) {
      remap.set(oldIndex, existing);
      const cur = deduped[existing];
      if (!cur) continue;
      deduped[existing] = {
        ...cur,
        title:
          (cur.title.length === 0 || cur.title === cur.site) &&
          source.title.length > 0 &&
          source.title !== source.site
            ? source.title
            : cur.title,
        site: cur.site || source.site,
        image: cur.image ?? (source.image || undefined),
        snippet: cur.snippet ?? (source.snippet || undefined),
      };
    } else {
      const nextIndex = deduped.length;
      indexByKey.set(key, nextIndex);
      remap.set(oldIndex, nextIndex);
      deduped.push(source);
    }
  }

  const mergedCitations: { text: string; sources: number[] }[] = [];
  const citationIndexByText = new Map<string, number>();
  for (const citation of citations) {
    const trimmed = citation.text.trim();
    if (!trimmed) continue;
    const seen = new Set<number>();
    const mapped: number[] = [];
    for (const oldIdx of citation.sources) {
      const nextIdx = remap.get(oldIdx);
      if (nextIdx !== undefined && !seen.has(nextIdx)) {
        seen.add(nextIdx);
        mapped.push(nextIdx);
      }
    }
    if (mapped.length === 0) continue;
    const existing = citationIndexByText.get(trimmed);
    if (existing !== undefined) {
      const bucket = mergedCitations[existing];
      if (!bucket) continue;
      const current = new Set(bucket.sources);
      for (const idx of mapped) {
        if (!current.has(idx)) {
          current.add(idx);
          bucket.sources.push(idx);
        }
      }
    } else {
      citationIndexByText.set(trimmed, mergedCitations.length);
      mergedCitations.push({ text: citation.text, sources: mapped });
    }
  }

  return { sources: deduped, citations: mergedCitations };
}
