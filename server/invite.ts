import { inviteMail } from "./email";
import { database, inviter, listInvites, ownerHeaders, sendWithCli } from "./owner";

const args = process.argv.slice(2);
const emails = args.filter((arg) => !arg.startsWith("--")).map((email) => email.trim().toLowerCase());
if (emails.some((email) => !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) || (emails.length === 0 && !args.includes("--list"))) {
  console.error("Usage: bun invite.ts <email>...    approve and email an invite (someone not on the waitlist counts as your invite and gets Plus on first sign-in)\n       bun invite.ts --list        show who is waiting\n       --no-email                  approve without emailing");
  process.exit(1);
}

const headers = await ownerHeaders();
const documentName = (collection: string, email: string) =>
  `${database}/documents/${collection}/${new Bun.CryptoHasher("sha256").update(email).digest("hex")}`;

const rows = await listInvites(headers);
if (emails.length === 0) {
  const waiting = rows.filter((row) => !row.approved).sort((a, b) => a.requestedAt.localeCompare(b.requestedAt));
  console.log(`${waiting.length} waiting, ${rows.length - waiting.length} approved`);
  for (const row of waiting) console.log(`${row.requestedAt}  ${row.email}`);
  process.exit(0);
}

const waitlisted = new Set(rows.filter((row) => row.requestedAt).map((row) => row.email.toLowerCase()));
const invited = emails.filter((email) => !waitlisted.has(email));
const approval = await fetch(`https://firestore.googleapis.com/v1/${database}/documents:commit`, {
  method: "POST",
  headers,
  body: JSON.stringify({
    writes: [
      ...emails.map((email) => {
        const fields = {
          email: { stringValue: email },
          approved: { booleanValue: true },
          approvedAt: { timestampValue: new Date().toISOString() },
          ...(invited.includes(email) ? { invitedBy: { stringValue: inviter } } : {}),
        };
        return { update: { name: documentName("fridayInvites", email), fields }, updateMask: { fieldPaths: Object.keys(fields) } };
      }),
      ...(invited.length ? [{
        update: { name: documentName("fridayInviters", inviter), fields: { email: { stringValue: inviter } } },
        updateMask: { fieldPaths: ["email"] },
        updateTransforms: [{ fieldPath: "sent", appendMissingElements: { values: invited.map((email) => ({ stringValue: email })) } }],
      }] : []),
    ],
  }),
});
if (!approval.ok) {
  console.error(`Approval failed (${approval.status}): ${await approval.text()}`);
  process.exit(1);
}
console.log(`Approved ${emails.join(", ")}${invited.length ? ` (your invites, Plus on first sign-in: ${invited.join(", ")})` : ""}`);
if (args.includes("--no-email")) process.exit(0);

let failed = false;
for (const email of emails) {
  try {
    console.log(`Invited ${email} (${await sendWithCli(email, inviteMail(email))})`);
  } catch (error) {
    failed = true;
    console.error(`Invite email to ${email} failed: ${(error as Error).message}`);
  }
}
process.exit(failed ? 1 : 0);
