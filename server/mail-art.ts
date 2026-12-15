export type ArtKind = "logo" | "nav" | "title" | "heading" | "number" | "button" | "link";

export const artKey = (kind: ArtKind, text: string) =>
  `${kind}-${text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "")}`;

export const artwork: { kind: ArtKind; text: string }[] = [
  { kind: "logo", text: "Friday" },
  { kind: "nav", text: "Get Friday" },
  { kind: "title", text: "( What's new )" },
  { kind: "heading", text: "Build it with us" },
  ...["01", "02", "03", "04", "05", "06"].map((text) => ({ kind: "number" as const, text })),
  { kind: "button", text: "Get Friday" },
  { kind: "button", text: "1  Open in Friday Chat" },
  { kind: "button", text: "2  Copy the prompt" },
  { kind: "link", text: "Source" },
  { kind: "link", text: "Contributing" },
  { kind: "link", text: "Issues" },
];
