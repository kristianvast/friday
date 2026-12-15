import { $ } from "bun";
import { tmpdir } from "node:os";
import { sender, type Mail } from "./email";

export const project = process.env.FIRESTORE_PROJECT_ID ?? "friday-voice-tvomt";
export const replyTo = process.env.INVITE_REPLY_TO ?? "kristian@agrointel.no";
export const inviter = process.env.INVITER_EMAIL ?? "kristianvastveit@gmail.com";
export const database = `projects/${project}/databases/(default)`;

export async function ownerHeaders() {
  const token = (await $`gcloud auth print-access-token`.text()).trim();
  return { authorization: `Bearer ${token}`, "content-type": "application/json", "x-goog-user-project": project };
}

export type Invite = { email: string; approved: boolean; requestedAt: string };

export async function listInvites(headers: Record<string, string>) {
  type Field = { stringValue?: string; booleanValue?: boolean; timestampValue?: string };
  const rows: Invite[] = [];
  let page = "";
  do {
    const reply = await fetch(`https://firestore.googleapis.com/v1/${database}/documents/fridayInvites?pageSize=300${page ? `&pageToken=${page}` : ""}`, { headers });
    if (!reply.ok) throw new Error(`Listing failed (${reply.status}): ${await reply.text()}`);
    const body = await reply.json() as { documents?: { fields: Record<string, Field> }[]; nextPageToken?: string };
    for (const { fields } of body.documents ?? []) {
      rows.push({
        email: fields.email?.stringValue ?? "?",
        approved: fields.approved?.booleanValue === true,
        requestedAt: fields.requestedAt?.timestampValue?.slice(0, 16).replace("T", " ") ?? "",
      });
    }
    page = body.nextPageToken ?? "";
  } while (page);
  return rows;
}

export async function withMailFiles<T>(message: Mail, use: (html: string, text: string) => Promise<T>) {
  const html = `${tmpdir()}/friday-mail-${crypto.randomUUID()}.html`;
  const text = `${html}.txt`;
  await Bun.write(html, message.html);
  await Bun.write(text, message.text);
  try {
    return await use(html, text);
  } finally {
    await Promise.all([Bun.file(html).delete(), Bun.file(text).delete()]);
  }
}

export const sendWithCli = (to: string, message: Mail, attachments: string[] = []) => withMailFiles(message, async (html, text) => {
  const inline = attachments.length ? ["--attachment", ...attachments] : [];
  const sent = await $`resend emails send --json --from ${sender} --to ${to} --reply-to ${replyTo} --subject ${message.subject} --html-file ${html} --text-file ${text} ${inline}`.nothrow().quiet();
  if (sent.exitCode !== 0) throw new Error(sent.stderr.toString().trim() || sent.stdout.toString().trim());
  return (JSON.parse(sent.stdout.toString()) as { id: string }).id;
});
