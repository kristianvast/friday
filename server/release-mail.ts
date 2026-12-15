import manifest from "../site-v2/media/mail/manifest.json";
import { mail, site } from "./email";
import { artKey, type ArtKind } from "./mail-art";

export const assets = `${site}/media/mail`;

export type ReleaseNotes = {
  subject: string; preview: string; intro: string; why: string;
  changes: { title: string; text: string }[]; how: string;
};

const sizes = manifest as Record<string, { w: number; h: number }>;

function art(kind: string, text: string) {
  const key = artKey(kind as ArtKind, text);
  const light = sizes[`${key}-light`], dark = sizes[`${key}-dark`];
  if (!light || !dark) return undefined;
  const image = (mode: "light" | "dark", { w, h }: { w: number; h: number }) =>
    `<img class="${mode === "light" ? "l" : "d"}" src="${assets}/${key}-${mode}.png" width="${w}" height="${h}" alt="${text.replace(/"/g, "&quot;")}" style="display:${mode === "light" ? "inline-block" : "none"};max-width:100%;height:auto;border:0;vertical-align:middle">`;
  return image("light", light) + image("dark", dark);
}

export const releaseMail = (notes: ReleaseNotes, unsubscribe: string) => mail({
  subject: notes.subject,
  preview: notes.preview,
  title: "( What's new )",
  intro: notes.intro,
  art,
  extras: {
    hero: `${assets}/neon.jpg`, eyes: `${assets}/eyes.gif`, dot: `${assets}/dot.gif`,
    grid: { light: `${assets}/grid-light.png`, dark: `${assets}/grid-dark.png` },
  },
  cards: [{
    lines: [notes.why],
    items: notes.changes,
    buttons: [{ label: "Get Friday", href: `${site}/contact/` }],
    after: [notes.how, "Friday updates itself when Update automatically is on. If not, open Dashboard, then Updates, and choose Download & Install."],
  }, {
    heading: "Build it with us",
    lines: [
      "Friday is open source, and we want contributors. Pull the code and change whatever you like.",
      "One prompt has your coding agent set up your own copy, ask what you want changed or added, build it, and help you send it back as a pull request.",
    ],
    buttons: [{ label: "1  Open in Friday Chat", href: `${site}/contribute/?open` }, { label: "2  Copy the prompt", href: `${site}/contribute/` }],
    after: ["No Friday Chat yet? Install Friday Agents from Friday's Extensions page, or paste the prompt into any coding agent."],
  }],
  unsubscribe,
});
