import { googleHeaders } from "./quota";

export const site = "https://friday.vastveit.dev";
export const sender = process.env.EMAIL_FROM ?? "Friday <friday@vastveit.dev>";

export type Mail = { readonly subject: string; readonly html: string; readonly text: string };

const escape = (value: string) => value.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const font = "font-family:Doto,ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;text-transform:uppercase";
const soft = "rgba(255,255,255,.7)";
const dim = "rgba(255,255,255,.55)";
const repo = "https://github.com/kristianvast/friday";

type Button = { label: string; href: string };
type Card = {
  heading?: string; lines: string[]; items?: { title: string; text: string }[];
  buttons: Button[]; after: string[]; link?: string;
};

function mail(input: {
  subject: string; preview: string; title: string; intro?: string; hero?: boolean; cards: Card[]; unsubscribe?: string;
}): Mail {
  const paragraph = (text: string, size: number, color: string, weight: number, margin = "0 0 14px") =>
    `<p style="margin:${margin};${font};font-size:${size}px;font-weight:${weight};line-height:1.4;letter-spacing:.02em;color:${color}">${escape(text)}</p>`;
  const anchor = (label: string, href: string, color: string) =>
    `<a href="${escape(href)}" style="color:${color};text-decoration:none">${escape(label)}</a>`;
  const button = ({ label, href }: Button) =>
    `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 0 12px"><tr><td style="background:#ffffff;border-radius:5px"><a href="${escape(href)}" style="display:inline-block;padding:9px 12px;${font};font-size:14px;font-weight:900;line-height:1;color:#000000;text-decoration:none">${escape(label)}</a></td></tr></table>`;
  const item = ({ title, text }: { title: string; text: string }, index: number) =>
    `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 0 24px"><tr>
<td valign="top" width="66" style="${font};font-size:40px;font-weight:900;line-height:.8;letter-spacing:-.07em;color:#ffffff">${String(index + 1).padStart(2, "0")}</td>
<td valign="top">${paragraph(title, 16, "#ffffff", 800, "0 0 6px")}${paragraph(text, 13, dim, 700, "0")}</td>
</tr></table>`;
  const linkBox = (link: string) =>
    `<p style="margin:10px 0 0;padding:8px 11px;border:1px solid rgba(255,255,255,.5);border-radius:5px;background:#000000;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:11px;font-weight:700;line-height:1.35;word-break:break-all">${anchor(link, link, "#ffffff")}</p>`;
  const card = (card: Card) => `<tr><td style="border:1px solid rgba(255,255,255,.5);border-radius:48px;padding:44px 36px 30px">
${card.heading ? paragraph(card.heading, 22, "#ffffff", 900, "0 0 18px") : ""}
${card.lines.map((line) => paragraph(line, 15, soft, 700)).join("\n")}
${card.items?.length ? `<div style="height:12px"></div>${card.items.map(item).join("\n")}` : ""}
${card.buttons.length ? `<div style="height:8px"></div>${card.buttons.map(button).join("\n")}` : ""}
${card.after.map((line) => paragraph(line, 12, dim, 700, "6px 0 8px")).join("\n")}
${card.link ? linkBox(card.link) : ""}
</td></tr>`;
  const links = [["Source", repo], ["Contributing", `${repo}/blob/main/CONTRIBUTING.md`], ["Issues", `${repo}/issues`]]
    .map(([label, href]) => `<a href="${href}" style="color:#ffffff;text-decoration:none;white-space:nowrap"><span style="color:${dim}">&gt;</span>&nbsp;${label}</a>`)
    .join("&nbsp; &nbsp; &nbsp;");
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="dark">
<meta name="supported-color-schemes" content="dark">
<title>${escape(input.subject)}</title>
<style>@font-face{font-family:Doto;src:url(${site}/fonts/Doto-latin.woff2) format("woff2");font-weight:100 900}</style>
</head>
<body style="margin:0;padding:0;background:#050505">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escape(input.preview)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#050505">
<tr><td align="center" style="padding:28px 16px 40px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px">
<tr><td style="padding:0 4px 26px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td style="${font};font-size:16px;font-weight:900;letter-spacing:.02em">${anchor("Friday", site, "#ffffff")}</td>
<td align="right" style="${font};font-size:13px;font-weight:700">${anchor("Get Friday", `${site}/contact/`, "#ffffff")}&nbsp;<span style="display:inline-block;width:4px;height:4px;background:#adfaa7;vertical-align:middle"></span></td>
</tr></table></td></tr>
${input.hero ? `<tr><td style="padding-bottom:30px"><img src="${site}/media/last.jpg" width="560" alt="" style="display:block;width:100%;max-width:560px;height:auto;border:0"></td></tr>` : ""}
<tr><td style="padding:0 4px 30px">
<h1 style="margin:0;${font};font-size:38px;font-weight:900;line-height:1.1;letter-spacing:-.07em;word-spacing:-.12em;color:#ffffff">( ${escape(input.title)} )</h1>
${input.intro ? paragraph(input.intro, 16, "#ffffff", 800, "12px 0 0") : ""}
</td></tr>
${input.cards.map(card).join('\n<tr><td style="height:22px"></td></tr>\n')}
<tr><td align="center" style="padding:34px 0 0;${font};font-size:13px;font-weight:700;line-height:2">${links}</td></tr>
<tr><td style="padding:40px 4px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td style="${font};font-size:11px;font-weight:700">${anchor("Privacy policy", `${site}/privacy/`, dim)}</td>
<td align="center" style="${font};font-size:11px;font-weight:700;color:${dim}">Friday is open source</td>
<td align="right" style="${font};font-size:11px;font-weight:700;color:${dim}">&copy;${new Date().getUTCFullYear()}</td>
</tr></table></td></tr>
${input.unsubscribe ? `<tr><td align="center" style="padding-top:18px;${font};font-size:11px;font-weight:700">${anchor("Unsubscribe", input.unsubscribe, dim)}</td></tr>` : ""}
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
  title: "Sign in",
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
  title: "You're in",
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

export type ReleaseNotes = {
  subject: string; preview: string; intro: string; why: string;
  changes: { title: string; text: string }[]; how: string;
};

export const releaseMail = (notes: ReleaseNotes, unsubscribe: string) => mail({
  subject: notes.subject,
  preview: notes.preview,
  title: "What's new",
  intro: notes.intro,
  hero: true,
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
