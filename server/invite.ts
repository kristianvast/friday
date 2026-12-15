import { inviteMail } from "./email";
import { database, listInvites, ownerHeaders, sendWithCli } from "./owner";

const args = process.argv.slice(2);
const emails = args.filter((arg) => !arg.startsWith("--")).map((email) => email.trim().toLowerCase());
if (emails.some((email) => !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) || (emails.length === 0 && !args.includes("--list"))) {
  console.error("Usage: bun invite.ts <email>...    approve and email an invite\n       bun invite.ts --list        show who is waiting\n       --no-email                  approve without emailing");
  process.exit(1);
}

const headers = await ownerHeaders();
const documentName = (email: string) =>
  `${database}/documents/fridayInvites/${new Bun.CryptoHasher("sha256").update(email).digest("hex")}`;

if (emails.length === 0) {
  const rows = await listInvites(headers);
  const waiting = rows.filter((row) => !row.approved).sort((a, b) => a.requestedAt.localeCompare(b.requestedAt));
  console.log(`${waiting.length} waiting, ${rows.length - waiting.length} approved`);
  for (const row of waiting) console.log(`${row.requestedAt}  ${row.email}`);
  process.exit(0);
}

const approval = await fetch(`https://firestore.googleapis.com/v1/${database}/documents:commit`, {
  method: "POST",
  headers,
  body: JSON.stringify({
    writes: emails.map((email) => ({
      update: {
        name: documentName(email),
        fields: { email: { stringValue: email }, approved: { booleanValue: true }, approvedAt: { timestampValue: new Date().toISOString() } },
      },
      updateMask: { fieldPaths: ["email", "approved", "approvedAt"] },
    })),
  }),
});
if (!approval.ok) {
  console.error(`Approval failed (${approval.status}): ${await approval.text()}`);
  process.exit(1);
}
console.log(`Approved ${emails.join(", ")}`);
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
