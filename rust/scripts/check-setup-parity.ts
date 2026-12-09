// allow: SIZE_OK — self-contained Swift Setup.swift parser and parity comparator for check-setup-parity.sh

import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

type JsonValue =
  | null
  | boolean
  | number
  | string
  | JsonValue[]
  | { [key: string]: JsonValue };

interface SetupSnapshot {
  models: Record<string, string>;
  urls: Record<string, string>;
  config: {
    voices: string[];
    defaultTeamID: string;
    defaultFirebaseAPIKey: string;
    codingPort: number;
    defaultWriterEditRules: string;
    defaultWriterTapRules: string;
  };
  env: string[];
  tools: JsonValue[];
  toolSets: {
    voice: { name: string; behavior?: string }[];
    chat: { name: string; behavior?: string }[];
    writer: string[];
    showsScreen: string[];
  };
  prompts: Record<string, string>;
}

const swiftPath = process.argv[2];
const repoRoot = resolve(process.argv[3] ?? join(import.meta.dir, "..", ".."));
if (!swiftPath) {
  console.error("Usage: check-setup-parity.ts <path-to-Setup.swift> [repo-root]");
  process.exit(2);
}

const swiftSource = readFileSync(swiftPath, "utf8");
const swiftDir = dirname(resolve(swiftPath));
const defaultSwiftDir = join(repoRoot, "Sources", "Friday");

function readSiblingSwift(filename: string): string {
  const local = join(swiftDir, filename);
  try {
    return readFileSync(local, "utf8");
  } catch {
    return readFileSync(join(defaultSwiftDir, filename), "utf8");
  }
}

const toolsSwiftSource = readSiblingSwift("Tools.swift");
const guideSwiftSource = readSiblingSwift("Guide.swift");
const issueSwiftSource = readSiblingSwift("IssueReporter.swift");


function skipWsAndComments(src: string, i: number): number {
  const n = src.length;
  while (i < n) {
    const ch = src[i];
    if (ch === " " || ch === "\t" || ch === "\n" || ch === "\r") {
      i++;
      continue;
    }
    if (ch === "/" && src[i + 1] === "/") {
      i += 2;
      while (i < n && src[i] !== "\n") i++;
      continue;
    }
    if (ch === "/" && src[i + 1] === "*") {
      i += 2;
      let depth = 1;
      while (i < n && depth > 0) {
        if (src[i] === "/" && src[i + 1] === "*") {
          depth++;
          i += 2;
        } else if (src[i] === "*" && src[i + 1] === "/") {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      continue;
    }
    break;
  }
  return i;
}

function findMatchingBrace(src: string, openPos: number): number {
  if (src[openPos] !== "{") {
    throw new Error(`Expected '{' at offset ${openPos}`);
  }
  let i = openPos + 1;
  let depth = 1;
  const n = src.length;
  while (i < n && depth > 0) {
    i = skipWsAndComments(src, i);
    if (i >= n) break;
    const ch = src[i];
    if (ch === "#" && src[i + 1] === '"') {
      i = parseRawString(src, i).end;
      continue;
    }
    if (ch === '"') {
      if (src.startsWith('"""', i)) {
        i = skipMultilineString(src, i);
      } else {
        i = skipSingleLineString(src, i);
      }
      continue;
    }
    if (ch === "{") depth++;
    else if (ch === "}") depth--;
    i++;
  }
  if (depth !== 0) {
    throw new Error(`Unclosed '{' starting at offset ${openPos}`);
  }
  return i - 1;
}

function skipInterpolation(src: string, openParen: number): number {
  let i = openParen + 1;
  let depth = 1;
  const n = src.length;
  while (i < n && depth > 0) {
    i = skipWsAndComments(src, i);
    if (i >= n) break;
    const ch = src[i];
    if (ch === "#" && src[i + 1] === '"') {
      i = parseRawString(src, i).end;
      continue;
    }
    if (ch === '"') {
      i = src.startsWith('"""', i) ? skipMultilineString(src, i) : skipSingleLineString(src, i);
      continue;
    }
    if (ch === "(") depth++;
    else if (ch === ")") depth--;
    i++;
  }
  if (depth !== 0) throw new Error(`Unclosed interpolation at ${openParen}`);
  return i;
}

function skipSingleLineString(src: string, start: number): number {
  let i = start + 1;
  const n = src.length;
  while (i < n) {
    const ch = src[i];
    if (ch === "\\") {
      if (src[i + 1] === "(") {
        i = skipInterpolation(src, i + 1);
      } else {
        i += 2;
      }
      continue;
    }
    if (ch === '"') return i + 1;
    i++;
  }
  throw new Error(`Unclosed string starting at ${start}`);
}

function skipMultilineString(src: string, start: number): number {
  let i = start + 3;
  const n = src.length;
  while (i < n) {
    const ch = src[i];
    if (ch === "\\") {
      if (src[i + 1] === "(") {
        i = skipInterpolation(src, i + 1);
      } else {
        i += 2;
      }
      continue;
    }
    if (src.startsWith('"""', i)) return i + 3;
    i++;
  }
  throw new Error(`Unclosed multiline string starting at ${start}`);
}

function parseRawString(src: string, start: number): { value: string; end: number } {
  let hashes = 0;
  let i = start;
  while (src[i] === "#") {
    hashes++;
    i++;
  }
  if (src[i] !== '"') throw new Error(`Expected '"' in raw string at ${start}`);
  i++;
  const closer = '"' + "#".repeat(hashes);
  const closeIdx = src.indexOf(closer, i);
  if (closeIdx === -1) throw new Error(`Unclosed raw string at ${start}`);
  return { value: src.slice(i, closeIdx), end: closeIdx + closer.length };
}

type InterpResolver = (expr: string) => string;

function decodeEscape(ch: string): string {
  switch (ch) {
    case "n":
      return "\n";
    case "t":
      return "\t";
    case "r":
      return "\r";
    case '"':
      return '"';
    case "'":
      return "'";
    case "\\":
      return "\\";
    default:
      throw new Error(`Unsupported Swift escape \\${ch}`);
  }
}

function parseSingleLineString(
  src: string,
  start: number,
  resolveInterp?: InterpResolver,
): { value: string; end: number } {
  let i = start + 1;
  let out = "";
  const n = src.length;
  while (i < n) {
    const ch = src[i];
    if (ch === "\\") {
      if (src[i + 1] === "(") {
        const end = skipInterpolation(src, i + 1);
        const expr = src.slice(i + 2, end - 1).trim();
        if (!resolveInterp) {
          throw new Error(`Unexpected interpolation \\(${expr}) in static string at ${i}`);
        }
        out += resolveInterp(expr);
        i = end;
      } else {
        out += decodeEscape(src[i + 1] ?? "");
        i += 2;
      }
      continue;
    }
    if (ch === '"') return { value: out, end: i + 1 };
    out += ch;
    i++;
  }
  throw new Error(`Unclosed string starting at ${start}`);
}

function parseMultilineString(
  src: string,
  start: number,
  resolveInterp?: InterpResolver,
): { value: string; end: number } {
  let i = start + 3;
  if (src[i] === "\r") i++;
  if (src[i] !== "\n") {
    throw new Error(`Expected newline after opening """ at ${start}`);
  }
  i++;

  const endPos = skipMultilineString(src, start);
  const bodyEnd = endPos - 3;

  const lastNl = src.lastIndexOf("\n", bodyEnd - 1);
  if (lastNl < i - 1) {
    throw new Error(`Multiline string missing closing newline at ${start}`);
  }
  const closingIndent = src.slice(lastNl + 1, bodyEnd);
  if (!/^[ \t]*$/.test(closingIndent)) {
    throw new Error(`Non-whitespace before closing """ at ${bodyEnd}`);
  }

  let out = "";
  let atLineStart = true;
  while (i < lastNl) {
    if (atLineStart) {
      if (src[i] === "\n") {
        out += "\n";
        i++;
        continue;
      }
      if (src.startsWith(closingIndent, i)) {
        i += closingIndent.length;
      }
      atLineStart = false;
    }
    if (i >= lastNl) break;

    const ch = src[i];
    if (ch === "\\") {
      if (src[i + 1] === "(") {
        const end = skipInterpolation(src, i + 1);
        const expr = src.slice(i + 2, end - 1).trim();
        if (!resolveInterp) {
          throw new Error(`Unexpected interpolation \\(${expr}) in multiline string at ${i}`);
        }
        out += resolveInterp(expr);
        i = end;
        continue;
      }
      let j = i + 1;
      while (j < lastNl && (src[j] === " " || src[j] === "\t")) j++;
      if (src[j] === "\n") {
        i = j + 1;
        atLineStart = true;
        continue;
      }
      out += decodeEscape(src[i + 1] ?? "");
      i += 2;
      continue;
    }
    if (ch === "\n") {
      out += "\n";
      i++;
      atLineStart = true;
      continue;
    }
    out += ch;
    i++;
  }

  return { value: out, end: endPos };
}

function parseStringExpr(
  src: string,
  pos: number,
  resolveInterp?: InterpResolver,
): { value: string; end: number } {
  let i = skipWsAndComments(src, pos);
  let result = "";
  while (true) {
    i = skipWsAndComments(src, i);
    let part: { value: string; end: number };
    if (src[i] === "#" && src[i + 1] === '"') {
      part = parseRawString(src, i);
    } else if (src.startsWith('"""', i)) {
      part = parseMultilineString(src, i, resolveInterp);
    } else if (src[i] === '"') {
      part = parseSingleLineString(src, i, resolveInterp);
    } else {
      throw new Error(`Expected string literal at offset ${i}: ${src.slice(i, i + 40)}`);
    }
    result += part.value;
    const after = skipWsAndComments(src, part.end);
    if (src[after] === "+") {
      i = after + 1;
      continue;
    }
    return { value: result, end: part.end };
  }
}


function extractBlocks(src: string, headerRe: RegExp): string[] {
  const blocks: string[] = [];
  const re = new RegExp(headerRe.source, "g");
  let match: RegExpExecArray | null;
  while ((match = re.exec(src)) !== null) {
    const bracePos = src.indexOf("{", match.index + match[0].length - 1);
    const closePos = findMatchingBrace(src, bracePos);
    blocks.push(src.slice(bracePos + 1, closePos));
    re.lastIndex = closePos + 1;
  }
  return blocks;
}


function parseConfig(src: string): {
  models: Record<string, string>;
  urls: Record<string, string>;
  config: SetupSnapshot["config"];
} {
  const blocks = extractBlocks(src, /\bextension\s+Config\s*\{/);
  const models: Record<string, string> = {};
  const urls: Record<string, string> = {};
  const rawConfig: Record<string, JsonValue> = {};

  for (const body of blocks) {
    const declRe = /\bstatic\s+let\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*:\s*[^=]+)?\s*=/g;
    let m: RegExpExecArray | null;
    while ((m = declRe.exec(body)) !== null) {
      const name = m[1]!;
      let pos = skipWsAndComments(body, m.index + m[0].length);
      let val: JsonValue;
      if (body.startsWith("URL(string:", pos)) {
        pos = skipWsAndComments(body, pos + "URL(string:".length);
        const s = parseStringExpr(body, pos);
        val = s.value;
        pos = s.end;
      } else if (body[pos] === "[") {
        const arr = parseSwiftValue(body, pos, {});
        val = arr.value;
        pos = arr.end;
      } else if (body[pos] === '"' || (body[pos] === "#" && body[pos + 1] === '"')) {
        const s = parseStringExpr(body, pos);
        val = s.value;
        pos = s.end;
      } else if (/^[0-9]/.test(body.slice(pos))) {
        const numMatch = /^[0-9_]+/.exec(body.slice(pos))!;
        val = Number(numMatch[0].replace(/_/g, ""));
        pos += numMatch[0].length;
      } else {
        throw new Error(`Unsupported Config.\${name} value at: ${body.slice(pos, pos + 40)}`);
      }
      declRe.lastIndex = pos;

      if (name.endsWith("Model") && typeof val === "string") {
        models[name] = val;
      } else if (name.endsWith("URL") && typeof val === "string") {
        urls[name] = val;
      } else {
        rawConfig[name] = val;
      }
    }
  }

  return {
    models,
    urls,
    config: {
      voices: rawConfig.voices as string[],
      defaultTeamID: rawConfig.defaultTeamID as string,
      defaultFirebaseAPIKey: rawConfig.defaultFirebaseAPIKey as string,
      codingPort: rawConfig.codingPort as number,
      defaultWriterEditRules: rawConfig.defaultWriterEditRules as string,
      defaultWriterTapRules: rawConfig.defaultWriterTapRules as string,
    },
  };
}


function parseEnv(src: string): string[] {
  const blocks = extractBlocks(src, /\benum\s+Env\s*\{/);
  const switches: string[] = [];
  for (const body of blocks) {
    const re = /\bvalue\(\s*"([^"]+)"\s*\)/g;
    let m: RegExpExecArray | null;
    while ((m = re.exec(body)) !== null) {
      switches.push(m[1]!);
    }
  }
  return switches;
}


function extractStaticName(src: string, label: string): string {
  const m = /\bstatic\s+let\s+name\s*=\s*"([^"]+)"/.exec(src);
  if (!m) throw new Error(`Could not find static let name in ${label}`);
  return m[1]!;
}

function parseSwiftValue(
  src: string,
  pos: number,
  constants: Record<string, string>,
): { value: JsonValue; end: number } {
  let i = skipWsAndComments(src, pos);

  if (src[i] === '"' || (src[i] === "#" && src[i + 1] === '"')) {
    return parseStringExpr(src, i);
  }
  if (src[i] === "[") {
    return parseSwiftBracket(src, i, constants);
  }
  if (src.startsWith("true", i) && !/[A-Za-z0-9_]/.test(src[i + 4] ?? "")) {
    return { value: true, end: i + 4 };
  }
  if (src.startsWith("false", i) && !/[A-Za-z0-9_]/.test(src[i + 5] ?? "")) {
    return { value: false, end: i + 5 };
  }
  const numMatch = /^-?[0-9]+/.exec(src.slice(i));
  if (numMatch) {
    return { value: Number(numMatch[0]), end: i + numMatch[0].length };
  }

  const identMatch = /^[A-Za-z_][A-Za-z0-9_.]*/.exec(src.slice(i));
  if (!identMatch) {
    throw new Error(`Unexpected token in Swift value at ${i}: ${src.slice(i, i + 40)}`);
  }
  const ident = identMatch[0];
  let end = i + ident.length;
  const afterIdent = skipWsAndComments(src, end);

  if (src[afterIdent] === "(") {
    const { args, end: callEnd } = parseCallArgs(src, afterIdent, constants);
    return { value: evalToolHelper(ident, args), end: callEnd };
  }

  if (ident in constants) {
    return { value: constants[ident]!, end };
  }
  throw new Error(`Unknown Swift identifier '${ident}' at ${i}`);
}

interface CallArg {
  label?: string;
  value: JsonValue;
}

function parseCallArgs(
  src: string,
  openParen: number,
  constants: Record<string, string>,
): { args: CallArg[]; end: number } {
  let i = skipWsAndComments(src, openParen + 1);
  const args: CallArg[] = [];
  while (i < src.length && src[i] !== ")") {
    i = skipWsAndComments(src, i);
    if (src[i] === ")") break;
    let label: string | undefined;
    const labelMatch = /^([A-Za-z_][A-Za-z0-9_]*)\s*:(?!:)/.exec(src.slice(i));
    if (labelMatch) {
      label = labelMatch[1];
      i += labelMatch[0].length;
    }
    const parsed = parseSwiftValue(src, i, constants);
    args.push({ label, value: parsed.value });
    i = skipWsAndComments(src, parsed.end);
    if (src[i] === ",") i++;
  }
  if (src[i] !== ")") throw new Error(`Expected ')' for call at ${openParen}`);
  return { args, end: i + 1 };
}

function evalToolHelper(name: string, args: CallArg[]): JsonValue {
  if (name === "string") {
    return { type: "STRING", description: args[0]!.value };
  }
  if (name === "typed") {
    const desc = args[0]!.value;
    const type = args[1]?.value ?? "STRING";
    return { type, description: desc };
  }
  if (name === "declaration") {
    const toolName = args[0]!.value as string;
    const description = args[1]!.value as string;
    const properties = (args[2] && !args[2].label ? args[2].value : {}) as Record<string, JsonValue>;
    const reqArg = args.find((a) => a.label === "required");
    const required = (reqArg?.value ?? []) as JsonValue[];
    const result: Record<string, JsonValue> = { name: toolName, description };
    if (Object.keys(properties).length > 0) {
      result.parameters = { type: "OBJECT", properties, required };
    }
    return result;
  }
  if (name === "simple") {
    const toolName = args[0]!.value as string;
    const description = args[1]!.value as string;
    const fields = args[2]!.value as Record<string, string>;
    const required = args[3]!.value as JsonValue[];
    const properties: Record<string, JsonValue> = {};
    for (const [k, t] of Object.entries(fields)) {
      properties[k] = { type: t };
    }
    return {
      name: toolName,
      description,
      parameters: { type: "OBJECT", properties, required },
    };
  }
  if (name === "coordinate") {
    return { type: "NUMBER", description: args[0]!.value };
  }
  throw new Error(`Unsupported Swift helper call '${name}'`);
}

function parseSwiftBracket(
  src: string,
  openPos: number,
  constants: Record<string, string>,
): { value: JsonValue; end: number } {
  let i = skipWsAndComments(src, openPos + 1);
  if (src[i] === ":") {
    i = skipWsAndComments(src, i + 1);
    if (src[i] !== "]") throw new Error(`Expected ']' after '[:' at ${openPos}`);
    return { value: {}, end: skipOptionalCast(src, i + 1) };
  }
  if (src[i] === "]") {
    return { value: [], end: skipOptionalCast(src, i + 1) };
  }

  const first = parseSwiftValue(src, i, constants);
  i = skipWsAndComments(src, first.end);

  if (src[i] === ":") {
    const obj: Record<string, JsonValue> = {};
    let key = first.value as string;
    i++;
    let val = parseSwiftValue(src, i, constants);
    obj[key] = val.value;
    i = skipWsAndComments(src, val.end);
    while (src[i] === ",") {
      i = skipWsAndComments(src, i + 1);
      if (src[i] === "]") break;
      const nextKey = parseSwiftValue(src, i, constants);
      key = nextKey.value as string;
      i = skipWsAndComments(src, nextKey.end);
      if (src[i] !== ":") throw new Error(`Expected ':' in dict at ${i}`);
      val = parseSwiftValue(src, i + 1, constants);
      obj[key] = val.value;
      i = skipWsAndComments(src, val.end);
    }
    if (src[i] !== "]") throw new Error(`Expected ']' closing dict at ${openPos}`);
    return { value: obj, end: skipOptionalCast(src, i + 1) };
  }

  const arr: JsonValue[] = [first.value];
  while (src[i] === ",") {
    i = skipWsAndComments(src, i + 1);
    if (src[i] === "]") break;
    const item = parseSwiftValue(src, i, constants);
    arr.push(item.value);
    i = skipWsAndComments(src, item.end);
  }
  if (src[i] !== "]") throw new Error(`Expected ']' closing array at ${openPos}`);
  return { value: arr, end: skipOptionalCast(src, i + 1) };
}

function skipOptionalCast(src: string, pos: number): number {
  const i = skipWsAndComments(src, pos);
  const castMatch = /^as\s+(?:\[[A-Za-z_][A-Za-z0-9_]*\]|[A-Za-z_][A-Za-z0-9_]*)/.exec(src.slice(i));
  return castMatch ? i + castMatch[0].length : pos;
}

function parseTools(src: string): {
  groups: Record<string, JsonValue[]>;
  all: JsonValue[];
} {
  const constants: Record<string, string> = {
    "Guide.name": extractStaticName(guideSwiftSource, "Guide.swift"),
    "IssueReporter.name": extractStaticName(issueSwiftSource, "IssueReporter.swift"),
  };
  const blocks = extractBlocks(src, /\bextension\s+Tools\s*\{/);
  const groups: Record<string, JsonValue[]> = {};
  const all: JsonValue[] = [];

  for (const body of blocks) {
    const declRe = /\bstatic\s+let\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(\[JSON\]|JSON)\s*=/g;
    let m: RegExpExecArray | null;
    while ((m = declRe.exec(body)) !== null) {
      const name = m[1]!;
      const kind = m[2]!;
      const parsed = parseSwiftValue(body, m.index + m[0].length, constants);
      declRe.lastIndex = parsed.end;
      const list = kind === "[JSON]" ? (parsed.value as JsonValue[]) : [parsed.value];
      groups[name] = list;
      all.push(...list);
    }
  }
  return { groups, all };
}

function parseToolSets(
  toolsSrc: string,
  groups: Record<string, JsonValue[]>,
): SetupSnapshot["toolSets"] {
  const listMatch = /let\s+list\s*=\s*([^\n]+)/.exec(toolsSrc);
  if (!listMatch) throw new Error("Could not find `let list = ...` in Tools.swift");
  const expr = listMatch[1]!;

  const resolveToken = (token: string, live: boolean): JsonValue[] => {
    const t = token.trim();
    if (t === "Connections.shared.declarations()" || t.startsWith("Plugins.shared.declarations")) {
      return [];
    }
    if (t === "handoff") {
      return [
        ...(groups.listProjects ?? []),
        ...(groups.handOff ?? []),
        ...(groups.listThreads ?? []),
        ...(groups.openThread ?? []),
        ...(live ? (groups.handoffVoice ?? []) : []),
      ];
    }
    if (t === "mail") {
      return groups.gmail ?? [];
    }
    if (t === "agentTools") {
      const sessions = groups.agentSessions ?? [];
      return live
        ? sessions
        : sessions.filter((x) => (x as Record<string, JsonValue>).name !== "ask_question");
    }
    if (t.startsWith("[") && t.endsWith("]")) {
      return t
        .slice(1, -1)
        .split(",")
        .flatMap((part) => groups[part.trim()] ?? []);
    }
    if (!(t in groups)) {
      throw new Error(`Unknown tool group '${t}' in Tools.swift declarations(live:)`);
    }
    return groups[t]!;
  };

  const parts = expr.split("+");
  const baseVoice = parts.flatMap((p) => resolveToken(p, true));
  const baseChat = parts.flatMap((p) => resolveToken(p, false));

  const voiceReturnMatch = /return\s+\(([^)]+)\)\.map/.exec(toolsSrc);
  const voiceTailTokens = voiceReturnMatch
    ? voiceReturnMatch[1]!
        .split("+")
        .map((t) => t.trim())
        .filter((t) => t && t !== "list")
    : ["liveOnly"];
  const voiceTail = voiceTailTokens.flatMap((t) => resolveToken(t, true));

  const voiceList = [...baseVoice, ...voiceTail].map((t) => {
    const name = (t as Record<string, JsonValue>).name as string;
    return { name, behavior: name === "draw" ? "NON_BLOCKING" : "BLOCKING" };
  });
  const chatList = [...baseChat, ...(groups.chatOnly ?? [])].map((t) => ({
    name: (t as Record<string, JsonValue>).name as string,
  }));

  const writerList = (groups.shared ?? [])
    .map((t) => (t as Record<string, JsonValue>).name as string)
    .filter((n) => n === "recall" || n === "read_snapshots");

  const showsMatch = /static\s+let\s+showsScreen\s*:\s*Set<String>\s*=\s*(\[[^\]]+\])/.exec(
    toolsSrc,
  );
  if (!showsMatch) throw new Error("Could not find showsScreen in Tools.swift");
  const showsScreen = parseSwiftValue(showsMatch[1]!, 0, {}).value as string[];

  return { voice: voiceList, chat: chatList, writer: writerList, showsScreen };
}


function extractFunctionBody(block: string, sigRe: RegExp): string {
  const m = sigRe.exec(block);
  if (!m) throw new Error(`Could not find function matching ${sigRe}`);
  const bracePos = block.indexOf("{", m.index + m[0].length - 1);
  const closePos = findMatchingBrace(block, bracePos);
  return block.slice(bracePos + 1, closePos);
}

function parsePrompts(src: string): Record<string, string> {
  const blocks = [
    ...extractBlocks(src, /\benum\s+Prompts\s*\{/),
    ...extractBlocks(src, /\bextension\s+Prompts\s*\{/),
  ];
  const combined = blocks.join("\n\n");
  const prompts: Record<string, string> = {};

  const letRe = /\bstatic\s+let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=/g;
  let m: RegExpExecArray | null;
  while ((m = letRe.exec(combined)) !== null) {
    const name = m[1]!;
    const parsed = parseStringExpr(combined, m.index + m[0].length);
    letRe.lastIndex = parsed.end;
    prompts[name] = parsed.value;
  }

  const langBody = extractFunctionBody(combined, /\bstatic\s+func\s+languageInstruction\b[^{]*\{/);
  const langStrings: string[] = [];
  let li = 0;
  while (li < langBody.length) {
    const idx = langBody.indexOf("return ", li);
    if (idx === -1) break;
    const parsed = parseStringExpr(langBody, idx + "return ".length, (expr) => {
      if (expr === "voiceName") return "Norwegian";
      if (expr === "appName") return "French";
      throw new Error(`Unexpected interpolation in languageInstruction: ${expr}`);
    });
    langStrings.push(parsed.value);
    li = parsed.end;
  }
  if (langStrings.length !== 5) {
    throw new Error(`Expected 5 return strings in languageInstruction, got ${langStrings.length}`);
  }
  prompts["languageInstruction.voiceAndApp"] = langStrings[0]!;
  prompts["languageInstruction.voiceOnly"] = langStrings[1]!;
  prompts["languageInstruction.chatApp"] = langStrings[2]!;
  prompts["languageInstruction.chatDefault"] = langStrings[3]!;
  prompts["languageInstruction.default"] = langStrings[4]!;

  const speakingBody = extractFunctionBody(combined, /\bprivate\s+static\s+func\s+speaking\b[^{]*\{/);
  const speakingText = parseStringExpr(speakingBody, 0, (expr) => {
    if (expr === "screens") return "__SCREENS__";
    throw new Error(`Unexpected interpolation in speaking: ${expr}`);
  }).value;

  const chattingBody = extractFunctionBody(combined, /\bprivate\s+static\s+func\s+chatting\b[^{]*\{/);
  const chattingText = parseStringExpr(chattingBody, 0, (expr) => {
    if (expr === "screens") return "__SCREENS__";
    throw new Error(`Unexpected interpolation in chatting: ${expr}`);
  }).value;

  const fridayBody = extractFunctionBody(combined, /\bstatic\s+func\s+friday\b[^{]*\{/);
  const returnIdx = fridayBody.indexOf("return ");
  if (returnIdx === -1) throw new Error("Missing return in Prompts.friday");

  const evalFriday = (chat: boolean): string =>
    parseStringExpr(fridayBody, returnIdx + "return ".length, (expr) => {
      if (expr === "languageInstruction(chat: chat)") {
        return prompts[chat ? "languageInstruction.chatDefault" : "languageInstruction.default"]!;
      }
      if (expr === "chat ? chatting(screens) : speaking(screens)") {
        return chat ? chattingText : speakingText;
      }
      if (expr.startsWith("chat ?")) {
        const rest = expr.slice("chat ?".length);
        const first = parseStringExpr(rest, 0, (inner) => {
          if (inner === "date") return "__DATE__";
          throw new Error(`Unexpected inner interpolation in friday: ${inner}`);
        });
        const colon = skipWsAndComments(rest, first.end);
        if (rest[colon] !== ":") throw new Error(`Expected ':' in ternary: ${expr.slice(0, 40)}`);
        const second = parseStringExpr(rest, colon + 1, (inner) => {
          if (inner === "date") return "__DATE__";
          throw new Error(`Unexpected inner interpolation in friday: ${inner}`);
        });
        return chat ? first.value : second.value;
      }
      if (expr.startsWith("core.isEmpty ?")) return "__CORE__";
      if (expr.startsWith("sessions.isEmpty ?")) return "- __SESSION__";
      if (expr.startsWith("procedures.isEmpty ?")) return "- __PROCEDURE__";
      if (expr.startsWith("skills.isEmpty ?")) return "\n\n__SKILLS__";
      throw new Error(`Unexpected interpolation in Prompts.friday: ${expr}`);
    }).value;

  prompts["friday.voice"] = evalFriday(false);
  prompts["friday.chat"] = evalFriday(true);

  const onboardBody = extractFunctionBody(combined, /\bstatic\s+func\s+onboarding\b[^{]*\{/);
  const caseRe = /\bcase\s+(\.[A-Za-z0-9_]+|nil)\s*:/g;
  let cm: RegExpExecArray | null;
  while ((cm = caseRe.exec(onboardBody)) !== null) {
    const label = cm[1]!;
    const after = skipWsAndComments(onboardBody, cm.index + cm[0].length);
    if (label === "nil") {
      if (!onboardBody.startsWith("greeting ?", after)) {
        throw new Error(`Unexpected nil branch in Prompts.onboarding`);
      }
      const first = parseStringExpr(onboardBody, after + "greeting ?".length);
      const colon = skipWsAndComments(onboardBody, first.end);
      const second = parseStringExpr(onboardBody, colon + 1);
      prompts["onboarding.greeting"] = first.value;
      prompts["onboarding.none"] = second.value;
      caseRe.lastIndex = second.end;
    } else {
      const parsed = parseStringExpr(onboardBody, after);
      prompts[`onboarding.${label.slice(1)}`] = parsed.value;
      caseRe.lastIndex = parsed.end;
    }
  }

  const tourBody = extractFunctionBody(combined, /\bstatic\s+func\s+onboardingTour\b[^{]*\{/);
  prompts.onboardingTour = parseStringExpr(tourBody, 0, (expr) => {
    if (expr === "note") return "__NOTE__";
    throw new Error(`Unexpected interpolation in onboardingTour: ${expr}`);
  }).value;

  const recalledBody = extractFunctionBody(combined, /\bstatic\s+func\s+recalled\b[^{]*\{/);
  prompts.recalled = parseStringExpr(recalledBody, 0, (expr) => {
    if (expr === "lines") return "__LINES__";
    throw new Error(`Unexpected interpolation in recalled: ${expr}`);
  }).value;

  const writerBody = extractFunctionBody(combined, /\bstatic\s+var\s+writer\s*:\s*String\s*\{/);
  prompts.writer = parseStringExpr(writerBody, 0, (expr) => {
    if (expr === "Config.writerEditRules") return "__EDIT_RULES__";
    if (expr === "Config.writerTapRules") return "__TAP_RULES__";
    throw new Error(`Unexpected interpolation in writer: ${expr}`);
  }).value;

  const briefBody = extractFunctionBody(combined, /\bstatic\s+func\s+brief\b[^{]*\{/);
  const evalBrief = (morning: boolean): string => {
    const kind = morning ? "morning" : "evening";
    const focusMatch = /let\s+focus\s*=\s*morning\s*\?/.exec(briefBody);
    if (!focusMatch) throw new Error("Missing focus ternary in Prompts.brief");
    const f1 = parseStringExpr(briefBody, focusMatch.index + focusMatch[0].length);
    const colon = skipWsAndComments(briefBody, f1.end);
    const f2 = parseStringExpr(briefBody, colon + 1);
    const focus = morning ? f1.value : f2.value;
    const ret = briefBody.indexOf("return ");
    return parseStringExpr(briefBody, ret + "return ".length, (expr) => {
      if (expr === "kind") return kind;
      if (expr === "focus") return focus;
      throw new Error(`Unexpected interpolation in brief: ${expr}`);
    }).value;
  };
  prompts["brief.morning"] = evalBrief(true);
  prompts["brief.evening"] = evalBrief(false);

  const drawBody = extractFunctionBody(combined, /\bstatic\s+func\s+draw\b[^{]*\{/);
  prompts.draw = parseStringExpr(drawBody, 0, (expr) => {
    if (expr === "Int(canvas.width)") return "1000";
    if (expr === "Int(canvas.height)") return "625";
    throw new Error(`Unexpected interpolation in draw: ${expr}`);
  }).value;

  return prompts;
}


function canonical(val: JsonValue): string {
  if (Array.isArray(val)) {
    return "[" + val.map(canonical).join(",") + "]";
  }
  if (val !== null && typeof val === "object") {
    const keys = Object.keys(val).sort();
    return "{" + keys.map((k) => JSON.stringify(k) + ":" + canonical(val[k]!)).join(",") + "}";
  }
  return JSON.stringify(val);
}

function firstStringDiff(swiftStr: string, rustStr: string): string {
  const minLen = Math.min(swiftStr.length, rustStr.length);
  let idx = 0;
  while (idx < minLen && swiftStr[idx] === rustStr[idx]) idx++;
  const start = Math.max(0, idx - 30);
  const sClip = JSON.stringify(swiftStr.slice(start, idx + 50));
  const rClip = JSON.stringify(rustStr.slice(start, idx + 50));
  return `first diff at char ${idx} (swift len=${swiftStr.length}, rust len=${rustStr.length})\n    swift: ${sClip}\n    rust:  ${rClip}`;
}

function compareRecords(
  section: string,
  swiftRec: Record<string, string>,
  rustRec: Record<string, string>,
  diffs: string[],
): void {
  const keys = new Set([...Object.keys(swiftRec), ...Object.keys(rustRec)]);
  for (const key of [...keys].sort()) {
    if (!(key in swiftRec)) {
      diffs.push(`${section}.${key}: missing in Swift (present in Rust)`);
    } else if (!(key in rustRec)) {
      diffs.push(`${section}.${key}: missing in Rust (present in Swift)`);
    } else if (swiftRec[key] !== rustRec[key]) {
      diffs.push(`${section}.${key} differs: ${firstStringDiff(swiftRec[key]!, rustRec[key]!)}`);
    }
  }
}

function compareTools(swiftTools: JsonValue[], rustTools: JsonValue[], diffs: string[]): void {
  const byName = (list: JsonValue[]) => {
    const map = new Map<string, Record<string, JsonValue>>();
    for (const item of list) {
      const obj = item as Record<string, JsonValue>;
      map.set(obj.name as string, obj);
    }
    return map;
  };
  const sMap = byName(swiftTools);
  const rMap = byName(rustTools);

  const allNames = new Set([...sMap.keys(), ...rMap.keys()]);
  for (const name of [...allNames].sort()) {
    const s = sMap.get(name);
    const r = rMap.get(name);
    if (!s) {
      diffs.push(`tool '${name}': present in Rust but missing in Swift`);
      continue;
    }
    if (!r) {
      diffs.push(`tool '${name}': present in Swift but missing in Rust`);
      continue;
    }
    if (s.description !== r.description) {
      diffs.push(
        `tool '${name}' description differs: ${firstStringDiff(
          String(s.description ?? ""),
          String(r.description ?? ""),
        )}`,
      );
    }
    if (canonical(s.parameters ?? null) !== canonical(r.parameters ?? null)) {
      diffs.push(
        `tool '${name}' parameters schema differs:\n    swift: ${canonical(s.parameters ?? null)}\n    rust:  ${canonical(r.parameters ?? null)}`,
      );
    }
  }
}


const { models, urls, config } = parseConfig(swiftSource);
const envSwitches = parseEnv(swiftSource);
const { groups, all: swiftTools } = parseTools(swiftSource);
const toolSets = parseToolSets(toolsSwiftSource, groups);
const prompts = parsePrompts(swiftSource);

const swiftSnap: SetupSnapshot = {
  models,
  urls,
  config,
  env: envSwitches,
  tools: swiftTools,
  toolSets,
  prompts,
};

const proc = Bun.spawnSync(
  [
    "cargo",
    "run",
    "--quiet",
    "--manifest-path",
    join(repoRoot, "rust", "Cargo.toml"),
    "-p",
    "friday-setup",
    "--example",
    "dump_setup",
  ],
  { stdout: "pipe", stderr: "pipe" },
);

if (proc.exitCode !== 0) {
  console.error("Failed to run friday-setup dump_setup example:");
  console.error(proc.stderr.toString());
  process.exit(2);
}

const rustSnap = JSON.parse(proc.stdout.toString()) as SetupSnapshot;
const diffs: string[] = [];

compareRecords("models", swiftSnap.models, rustSnap.models, diffs);
compareRecords("urls", swiftSnap.urls, rustSnap.urls, diffs);

if (canonical(swiftSnap.config) !== canonical(rustSnap.config)) {
  const sCfg = swiftSnap.config;
  const rCfg = rustSnap.config;
  if (canonical(sCfg.voices) !== canonical(rCfg.voices)) {
    diffs.push(`config.voices differs: swift=${JSON.stringify(sCfg.voices)} rust=${JSON.stringify(rCfg.voices)}`);
  }
  if (sCfg.defaultTeamID !== rCfg.defaultTeamID) {
    diffs.push(`config.defaultTeamID differs: swift=${sCfg.defaultTeamID} rust=${rCfg.defaultTeamID}`);
  }
  if (sCfg.defaultFirebaseAPIKey !== rCfg.defaultFirebaseAPIKey) {
    diffs.push(`config.defaultFirebaseAPIKey differs`);
  }
  if (sCfg.codingPort !== rCfg.codingPort) {
    diffs.push(`config.codingPort differs: swift=${sCfg.codingPort} rust=${rCfg.codingPort}`);
  }
  if (sCfg.defaultWriterEditRules !== rCfg.defaultWriterEditRules) {
    diffs.push(`config.defaultWriterEditRules differs: ${firstStringDiff(sCfg.defaultWriterEditRules, rCfg.defaultWriterEditRules)}`);
  }
  if (sCfg.defaultWriterTapRules !== rCfg.defaultWriterTapRules) {
    diffs.push(`config.defaultWriterTapRules differs: ${firstStringDiff(sCfg.defaultWriterTapRules, rCfg.defaultWriterTapRules)}`);
  }
}

if (canonical(swiftSnap.env) !== canonical(rustSnap.env)) {
  diffs.push(`env switches differ:\n    swift: ${JSON.stringify(swiftSnap.env)}\n    rust:  ${JSON.stringify(rustSnap.env)}`);
}

compareTools(swiftSnap.tools, rustSnap.tools, diffs);

if (canonical(swiftSnap.toolSets.voice) !== canonical(rustSnap.toolSets.voice)) {
  diffs.push(
    `toolSets.voice differs:\n    swift: ${JSON.stringify(swiftSnap.toolSets.voice)}\n    rust:  ${JSON.stringify(rustSnap.toolSets.voice)}`,
  );
}
if (canonical(swiftSnap.toolSets.chat) !== canonical(rustSnap.toolSets.chat)) {
  diffs.push(
    `toolSets.chat differs:\n    swift: ${JSON.stringify(swiftSnap.toolSets.chat)}\n    rust:  ${JSON.stringify(rustSnap.toolSets.chat)}`,
  );
}
if (canonical(swiftSnap.toolSets.writer) !== canonical(rustSnap.toolSets.writer)) {
  diffs.push(
    `toolSets.writer differs:\n    swift: ${JSON.stringify(swiftSnap.toolSets.writer)}\n    rust:  ${JSON.stringify(rustSnap.toolSets.writer)}`,
  );
}
if (canonical(swiftSnap.toolSets.showsScreen) !== canonical(rustSnap.toolSets.showsScreen)) {
  diffs.push(
    `toolSets.showsScreen differs:\n    swift: ${JSON.stringify(swiftSnap.toolSets.showsScreen)}\n    rust:  ${JSON.stringify(rustSnap.toolSets.showsScreen)}`,
  );
}

compareRecords("prompts", swiftSnap.prompts, rustSnap.prompts, diffs);

if (diffs.length > 0) {
  console.error(`FAIL: ${diffs.length} setup parity difference(s) between ${swiftPath} and friday-setup:`);
  for (const d of diffs) {
    console.error(`  - ${d}`);
  }
  process.exit(1);
}

console.log(
  `PASS: setup parity verified (${Object.keys(rustSnap.models).length} models, ${Object.keys(rustSnap.urls).length} urls, ${rustSnap.env.length} env switches, ${rustSnap.tools.length} tools, ${Object.keys(rustSnap.prompts).length} prompt variants)`,
);
