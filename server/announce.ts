import { $ } from "bun";
import { homedir } from "node:os";
import { sender, type Mail } from "./email";
import { listInvites, ownerHeaders, project, replyTo, sendWithCli, withMailFiles } from "./owner";
import { assets, releaseMail, type ReleaseNotes } from "./release-mail";

const dir = process.env.FRIDAY_RELEASE_LOGS ?? `${homedir()}/Library/Logs/Friday/releases`;
const previewTo = process.env.ANNOUNCE_PREVIEW_TO ?? replyTo;
const model = process.env.ANNOUNCE_MODEL ?? "gemini-4-neon";
const segmentName = "Friday users";
const assetDir = new URL("../site-v2/media/mail", import.meta.url).pathname;
type Draft = ReleaseNotes & { build: number; commit: string; since: string };

const writer = `You write Friday's release email to its users. Friday is an open source assistant for Mac, Windows, Linux and iPhone: it talks with you, looks at your screen when asked, writes in any text field, draws to explain things, does tasks in your apps and remembers your context. Its hosted service is Friday Cloud; never name a model, AI lab or cloud vendor.
You get the commit subjects since the last email. Pick the 3 to 6 changes a user will notice and care about. Merge related commits. Skip refactors, tests, docs, build and release plumbing, and fixes for things users never saw.
Write plain, friendly English for people who are not developers: short sentences, no jargon, no hype, no emoji.
Answer with JSON only, in this shape:
{"subject": "under 60 characters, names the biggest change",
 "preview": "one sentence under 90 characters",
 "intro": "one or two sentences on what this update gives them",
 "why": "one or two sentences on why these changes were made",
 "changes": [{"title": "2 to 5 words", "text": "one or two sentences: what it does and how it helps them"}],
 "how": "one or two sentences on how to try the biggest change"}`;

function notesFrom(value: unknown): ReleaseNotes {
  const record = (value ?? {}) as Record<string, unknown>;
  const text = (key: string) => {
    const field = record[key];
    if (typeof field !== "string" || !field.trim()) throw new Error(`The draft has no ${key}.`);
    return field.trim();
  };
  const changes = (Array.isArray(record.changes) ? record.changes : []).flatMap((change: { title?: unknown; text?: unknown }) =>
    typeof change?.title === "string" && typeof change.text === "string" ? [{ title: change.title.trim(), text: change.text.trim() }] : []);
  if (changes.length === 0) throw new Error("The draft lists no changes.");
  return { subject: text("subject"), preview: text("preview"), intro: text("intro"), why: text("why"), changes, how: text("how") };
}

async function readDraft(path: string): Promise<Draft> {
  const value = await Bun.file(path).json() as Partial<Draft>;
  if (!Number.isInteger(value.build) || typeof value.commit !== "string" || typeof value.since !== "string") {
    throw new Error(`${path} has no build, commit or since.`);
  }
  return { ...notesFrom(value), build: value.build!, commit: value.commit, since: value.since };
}

async function lastAnnounced() {
  const announced = Bun.file(`${dir}/announced`);
  if (await announced.exists()) return (await announced.text()).trim();
  const ledger = Bun.file(`${dir}/ledger.txt`);
  const releases = (await ledger.exists() ? await ledger.text() : "").split("\n").flatMap((line) => line.match(/ at (\w+) PUBLISHED /)?.[1] ?? []);
  if (releases.length < 2) throw new Error("No earlier announcement or release to start from. Pass --since <commit>.");
  return releases.at(-2)!;
}

async function write(subjects: string) {
  const key = (await $`gcloud secrets versions access latest --secret=friday-gemini-api-key --project=${project}`.text()).trim();
  const reply = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: "POST",
    headers: { "x-goog-api-key": key, "content-type": "application/json" },
    signal: AbortSignal.timeout(120_000),
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: writer }] },
      contents: [{ role: "user", parts: [{ text: subjects }] }],
      generationConfig: { responseMimeType: "application/json" },
    }),
  });
  if (!reply.ok) throw new Error(`Writing the draft failed (${reply.status}): ${(await reply.text()).slice(0, 300)}`);
  const body = await reply.json() as { candidates?: { content?: { parts?: { text?: string }[] } }[] };
  return notesFrom(JSON.parse(body.candidates?.[0]?.content?.parts?.map((part) => part.text ?? "").join("") ?? ""));
}

async function draft(since?: string) {
  const start = since ?? await lastAnnounced();
  const commit = (await $`git rev-parse origin/main`.text()).trim();
  const subjects = (await $`git log --no-merges --format=%s ${start}..${commit}`.text()).trim();
  if (!subjects) throw new Error(`Nothing new on origin/main since ${start}.`);
  const build = Number((await $`git rev-list --count ${commit}`.text()).trim());
  const path = `${dir}/announce-${build}.json`;
  await Bun.write(path, `${JSON.stringify({ build, commit, since: start, ...await write(subjects) }, null, 2)}\n`);
  await preview(path);
}

function inlineImages(message: Mail) {
  const names = [...new Set(message.html.split(`${assets}/`).slice(1).map((part) => part.match(/^[\w.-]+/)![0]))];
  const html = message.html.replaceAll(`${assets}/`, "cid:");
  return { message: { ...message, html }, attachments: names.map((name) => `${assetDir}/${name};cid=${name}`) };
}

async function preview(path: string) {
  const draft = await readDraft(path);
  const { message, attachments } = inlineImages(releaseMail(draft, "#"));
  const id = await sendWithCli(previewTo, message, attachments);
  console.log(`Preview of build ${draft.build} sent to ${previewTo} (${id}). Draft: ${path}`);
  console.log(`After editing it: bun server/announce.ts preview ${path}`);
  console.log(`Send to everyone: bun server/announce.ts send ${path}`);
}

async function resend(args: string[]): Promise<any> {
  for (let attempt = 1; ; attempt++) {
    const run = await $`resend ${args} --json`.nothrow().quiet();
    if (run.exitCode === 0) return JSON.parse(run.stdout.toString());
    const output = (run.stderr.toString() || run.stdout.toString()).trim();
    if (attempt === 4 || !/rate.?limit|429/i.test(output)) throw new Error(`resend ${args.slice(0, 2).join(" ")}: ${output}`);
    await Bun.sleep(1000 * attempt);
  }
}

async function send(path: string) {
  const draft = await readDraft(path);
  const live = await fetch(`${assets}/manifest.json`).then((reply) => reply.ok ? reply.text() : "");
  if (live !== await Bun.file(`${assetDir}/manifest.json`).text()) {
    throw new Error(`The email's images at ${assets} do not match this checkout yet. Publish with scripts/release.sh first.`);
  }
  const emails = new Set((await listInvites(await ownerHeaders())).map((row) => row.email.toLowerCase()).filter((email) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)));
  const segments = await resend(["segments", "list"]) as { data: { id: string; name: string }[] };
  const segment: string = segments.data.find((item) => item.name === segmentName)?.id ?? (await resend(["segments", "create", "--name", segmentName])).id;

  const members = new Set<string>();
  for (let after = ""; ;) {
    const page = await resend(["segments", "contacts", segment, "--limit", "100", ...after ? ["--after", after] : []]) as { data: { id: string; email: string }[]; has_more: boolean };
    for (const contact of page.data) members.add(contact.email.toLowerCase());
    if (!page.has_more || page.data.length === 0) break;
    after = page.data.at(-1)!.id;
  }
  const failed: string[] = [];
  for (const email of [...emails].filter((email) => !members.has(email))) {
    try {
      await resend(["contacts", "create", "--email", email, "--segment-id", segment]);
    } catch (created) {
      try {
        await resend(["contacts", "add-segment", email, "--segment-id", segment]);
      } catch (added) {
        failed.push(`${email}: ${(created as Error).message} / ${(added as Error).message}`);
        continue;
      }
    }
    members.add(email);
  }

  const broadcast = await withMailFiles(releaseMail(draft, "{{{RESEND_UNSUBSCRIBE_URL}}}"), (html, text) => resend([
    "broadcasts", "create", "--send", "--from", sender, "--reply-to", replyTo, "--segment-id", segment,
    "--subject", draft.subject, "--preview-text", draft.preview, "--html-file", html, "--text-file", text,
    "--name", `Friday build ${draft.build}`,
  ]));
  await Bun.write(`${dir}/announced`, `${draft.commit}\n`);
  console.log(`Sent build ${draft.build} to the "${segmentName}" segment, ${members.size} contacts; Resend skips anyone who unsubscribed (broadcast ${broadcast.id}).`);
  if (failed.length > 0) {
    console.error(`${failed.length} addresses could not be added and did not get it:\n${failed.join("\n")}`);
    process.exit(1);
  }
}

const [mode, path] = process.argv.slice(2);
const since = process.argv.includes("--since") ? process.argv[process.argv.indexOf("--since") + 1] : undefined;
try {
  if (mode === "draft") await draft(since);
  else if (mode === "preview" && path) await preview(path);
  else if (mode === "send" && path) await send(path);
  else {
    console.error("Usage: bun server/announce.ts draft [--since <commit>]   write the release email from commits and send a preview\n       bun server/announce.ts preview <draft.json>        send the preview again after editing\n       bun server/announce.ts send <draft.json>           email everyone in fridayInvites");
    process.exit(2);
  }
} catch (error) {
  console.error((error as Error).message);
  process.exit(1);
}
