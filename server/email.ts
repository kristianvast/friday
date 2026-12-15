import { googleHeaders } from "./quota";

export const site = "https://friday.vastveit.dev";
export const sender = process.env.EMAIL_FROM ?? "Friday <friday@vastveit.dev>";

export type Mail = { readonly subject: string; readonly html: string; readonly text: string };

const escape = (value: string) => value.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const font = "font-family:Doto,ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;text-transform:uppercase";
const repo = "https://github.com/kristianvast/friday";

export type Art = (kind: string, text: string) => string | undefined;
export type Extras = { hero: string; eyes: string; dot: string; grid: { light: string; dark: string } };
type Button = { label: string; href: string };
type Card = {
  heading?: string; lines: string[]; items?: { title: string; text: string }[];
  buttons: Button[]; after: string[]; link?: string;
};

export function mail(input: {
  subject: string; preview: string; title: string; intro?: string; cards: Card[]; unsubscribe?: string;
  art?: Art; extras?: Extras;
}): Mail {
  const art = input.art ?? (() => undefined);
  const paragraph = (text: string, size: number, tone: "ink" | "soft" | "dim", weight: number, margin = "0 0 14px", glow = false) =>
    `<p class="${tone}${glow ? " glow" : ""}" style="margin:${margin};${font};font-size:${size}px;font-weight:${weight};line-height:1.4;letter-spacing:.02em;color:${{ ink: "#050505", soft: "#4d4d4d", dim: "#737373" }[tone]}">${escape(text)}</p>`;
  const anchor = (label: string, href: string, tone: "ink" | "dim") =>
    `<a class="${tone}" href="${escape(href)}" style="color:${tone === "ink" ? "#050505" : "#737373"};text-decoration:none">${escape(label)}</a>`;
  const linked = (href: string, inner: string) => `<a href="${escape(href)}" style="text-decoration:none">${inner}</a>`;
  const button = ({ label, href }: Button) => `<div style="margin:0 0 12px">${art("button", label) ? linked(href, art("button", label)!)
    : `<table role="presentation" cellpadding="0" cellspacing="0"><tr><td class="btn" style="background:#050505;border-radius:5px"><a class="btnt" href="${escape(href)}" style="display:inline-block;padding:9px 12px;${font};font-size:14px;font-weight:900;line-height:1;color:#ffffff;text-decoration:none">${escape(label)}</a></td></tr></table>`}</div>`;
  const item = ({ title, text }: { title: string; text: string }, index: number) => {
    const number = String(index + 1).padStart(2, "0");
    return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 0 24px"><tr>
<td valign="top" width="76">${art("number", number) ?? `<span class="ink" style="${font};font-size:40px;font-weight:900;line-height:.8;letter-spacing:-.07em;color:#050505">${number}</span>`}</td>
<td valign="top" style="padding-top:4px">${paragraph(title, 16, "ink", 800, "0 0 6px", true)}${paragraph(text, 13, "dim", 700, "0")}</td>
</tr></table>`;
  };
  const linkBox = (link: string) =>
    `<p class="box" style="margin:10px 0 0;padding:8px 11px;border:1px solid #999999;border-radius:5px;background:#f2f2f2;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:11px;font-weight:700;line-height:1.35;word-break:break-all">${anchor(link, link, "ink")}</p>`;
  const card = (card: Card) => `<tr><td class="card" style="background:#ffffff;border:1px solid #999999;border-radius:48px;padding:44px 36px 30px">
${card.heading ? art("heading", card.heading) ? `<div style="margin:0 0 16px">${art("heading", card.heading)}</div>` : paragraph(card.heading, 22, "ink", 900, "0 0 18px", true) : ""}
${card.lines.map((line) => paragraph(line, 15, "soft", 700)).join("\n")}
${card.items?.length ? `<div style="height:12px"></div>${card.items.map(item).join("\n")}` : ""}
${card.buttons.length ? `<div style="height:8px"></div>${card.buttons.map(button).join("\n")}` : ""}
${card.after.map((line) => paragraph(line, 12, "dim", 700, "6px 0 8px")).join("\n")}
${card.link ? linkBox(card.link) : ""}
</td></tr>`;
  const links = [["Source", repo], ["Contributing", `${repo}/blob/main/CONTRIBUTING.md`], ["Issues", `${repo}/issues`]]
    .map(([label, href]) => art("link", label) ? linked(href, art("link", label)!)
      : `<a class="ink" href="${href}" style="color:#050505;text-decoration:none;white-space:nowrap"><span class="dim" style="color:#737373">&gt;</span>&nbsp;${label}</a>`)
    .join("&nbsp; &nbsp; &nbsp;");
  const extras = input.extras;
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${escape(input.subject)}</title>
<style>
@font-face{font-family:Doto;src:url(${site}/fonts/Doto-latin.woff2) format("woff2");font-weight:100 900}
:root{color-scheme:light dark;supported-color-schemes:light dark}
@media (prefers-color-scheme:dark){
.bg{background-color:#050505!important${extras ? `;background-image:url(${extras.grid.dark})!important` : ""}}
.card{background:#050505!important;border-color:rgba(255,255,255,.5)!important}
.ink{color:#ffffff!important}.soft{color:rgba(255,255,255,.7)!important}.dim{color:rgba(255,255,255,.55)!important}
.glow{text-shadow:0 0 6px rgba(230,230,230,.7)}
.btn{background:#ffffff!important}.btnt{color:#000000!important}
.box{background:#000000!important;border-color:rgba(255,255,255,.5)!important}
.l{display:none!important}.d{display:inline-block!important}
}
</style>
</head>
<body class="bg" style="margin:0;padding:0;background:#ffffff">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escape(input.preview)}</div>
<table role="presentation" class="bg" width="100%" cellpadding="0" cellspacing="0" style="background-color:#ffffff${extras ? `;background-image:url(${extras.grid.light})` : ""}">
<tr><td align="center" style="padding:28px 16px 40px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px">
<tr><td style="padding:0 4px 26px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td>${art("logo", "Friday") ? linked(site, art("logo", "Friday")!) : `<span style="${font};font-size:16px;font-weight:900">${anchor("Friday", site, "ink")}</span>`}</td>
<td align="right">${art("nav", "Get Friday") ? linked(`${site}/contact/`, art("nav", "Get Friday")!) : `<span style="${font};font-size:13px;font-weight:700">${anchor("Get Friday", `${site}/contact/`, "ink")}</span>`}${extras ? `<img src="${extras.dot}" width="4" height="4" alt="" style="display:inline-block;border:0;vertical-align:middle;margin-left:4px">` : ""}</td>
</tr></table></td></tr>
${extras ? `<tr><td style="padding-bottom:30px"><img src="${extras.hero}" width="560" alt="Friday's neon sign wall: Mail, Notes, Finder, Calendar, Safari, Terminal, Music, Xcode" style="display:block;width:100%;max-width:560px;height:auto;border:0;border-radius:6px"></td></tr>` : ""}
<tr><td style="padding:0 4px 30px">
${extras ? `<img src="${extras.eyes}" width="112" height="64" alt="Friday's eyes" style="display:block;border:0;border-radius:10px;margin:0 0 20px">` : ""}
${art("title", input.title) ?? `<h1 class="ink glow" style="margin:0;${font};font-size:38px;font-weight:900;line-height:1.1;letter-spacing:-.07em;word-spacing:-.12em;color:#050505">${escape(input.title)}</h1>`}
${input.intro ? paragraph(input.intro, 16, "ink", 800, "12px 0 0") : ""}
</td></tr>
${input.cards.map(card).join('\n<tr><td style="height:22px"></td></tr>\n')}
<tr><td align="center" style="padding:34px 0 0;${font};font-size:13px;font-weight:700;line-height:2">${links}</td></tr>
<tr><td style="padding:40px 4px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td style="${font};font-size:11px;font-weight:700">${anchor("Privacy policy", `${site}/privacy/`, "dim")}</td>
<td align="center" class="dim" style="${font};font-size:11px;font-weight:700;color:#737373">Friday is open source</td>
<td align="right" class="dim" style="${font};font-size:11px;font-weight:700;color:#737373">&copy;${new Date().getUTCFullYear()}</td>
</tr></table></td></tr>
${input.unsubscribe ? `<tr><td align="center" style="padding-top:18px;${font};font-size:11px;font-weight:700">${anchor("Unsubscribe", input.unsubscribe, "dim")}</td></tr>` : ""}
</table>
</td></tr>
</table>
</body>
</html>`;
  const text = [input.title, "", ...input.intro ? [input.intro, ""] : [], ...input.cards.flatMap((card) => [
    ...card.heading ? [card.heading, ""] : [],
    ...card.lines,
    ...(card.items ?? []).map((item, index) => `${index + 1}. ${item.title}: ${item.text}`),
    "",
    ...card.buttons.map((button) => `${button.label}: ${button.href}`),
    "",
    ...card.after.length ? [...card.after, ""] : [],
  ]), site, ...input.unsubscribe ? [`Unsubscribe: ${input.unsubscribe}`] : []].join("\n");
  return { subject: input.subject, html, text };
}

export const signInMail = (email: string, link: string) => mail({
  subject: "Sign in to Friday",
  preview: "Your Friday sign-in link.",
  title: "( Sign in )",
  cards: [{
    lines: [`Tap below to sign in as ${email}.`],
    buttons: [{ label: "Sign in", href: link }],
    after: ["The link works once. Open it on the Mac where you asked for it.", "Didn't ask for this? Ignore this email."],
    link,
  }],
});

export const inviteMail = (email: string, inviter?: string) => mail({
  subject: inviter ? `${inviter} invited you to Friday` : "You're in: Friday Cloud is ready",
  preview: inviter ? `${inviter} invited you to Friday Cloud.` : "Friday Cloud is on for your account.",
  title: "( You're in )",
  cards: [{
    lines: [
      inviter ? `${inviter} invited you to Friday. Friday Cloud is on for ${email}.` : `Friday Cloud is on for ${email}.`,
      "Download Friday, open it and choose Sign in with this address. Setup takes a minute.",
    ],
    buttons: [{ label: "Get Friday", href: `${site}/contact/` }],
    after: [inviter ? `Reply to this email to reach ${inviter}.` : "Questions? Reply to this email."],
    link: `${site}/contact/`,
  }],
});

export async function signInLink(project: string, email: string, continueUrl: string) {
  const reply = await fetch(`https://identitytoolkit.googleapis.com/v1/projects/${project}/accounts:sendOobCode`, {
    method: "POST",
    headers: { ...await googleHeaders(), "x-goog-user-project": project },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({ requestType: "EMAIL_SIGNIN", email, continueUrl, canHandleCodeInApp: true, returnOobLink: true }),
  });
  const body: unknown = await reply.json().catch(() => null);
  const link = typeof body === "object" && body !== null && "oobLink" in body ? body.oobLink : null;
  if (!reply.ok || typeof link !== "string") throw new Error(`Sign-in link failed (${reply.status})`);
  return link;
}

export async function sendMail(apiKey: string, to: string, message: Mail, replyTo?: string) {
  const reply = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { authorization: `Bearer ${apiKey}`, "content-type": "application/json" },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({ from: sender, to: [to], subject: message.subject, html: message.html, text: message.text,
      ...replyTo ? { reply_to: replyTo } : {} }),
  });
  if (!reply.ok) throw new Error(`Resend failed (${reply.status}): ${(await reply.text()).slice(0, 200)}`);
}
