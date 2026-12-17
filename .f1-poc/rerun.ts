// F1 post-fix rerun (2026-12-17 audit). Drives the real `Friday --selftest updater` live-URL
// branch through three manifest states to prove verifyManifestSignature is the gate that flips
// the verdict (built on .f1-poc/poc-f1.sh's forged DMG + manifest):
//   RUN A  unsigned manifest + FRIDAY_RELEASE_PUBKEY set  -> expect FAIL (signature missing)
//   RUN B  signed manifest   + FRIDAY_RELEASE_PUBKEY set  -> expect PASS (positive control)
//   RUN C  unsigned manifest + FRIDAY_RELEASE_PUBKEY unset -> expect PASS (nil-skip, documented)
// Signed message is the canonical "<url>\n<sha256>\n<build>" the Swift verifier checks.
import { generateKeyPairSync, sign, createPrivateKey, createPublicKey } from "node:crypto";
import { writeFileSync, mkdirSync, existsSync, statSync, readFileSync } from "node:fs";
import { execSync, spawn } from "node:child_process";

const POC = `${process.env.HOME}/Documents/friday-audit/.f1-poc`;
const BIN = `${process.env.HOME}/Documents/friday-audit/.build/debug/Friday`;
const WWW = `${POC}/www`;
const PORT = 47231;
const KEYDIR = `${POC}/keys`;
mkdirSync(KEYDIR, { recursive: true });

const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const spki = publicKey.export({ format: "der", type: "spki" });
const PUBHEX = Buffer.from(spki.subarray(spki.length - 32)).toString("hex");
console.log(`release pubkey (hex): ${PUBHEX}`);

const DMG = `${WWW}/Friday.dmg`;
const SHA = execSync(`shasum -a 256 ${DMG}`).toString().split(" ")[0];
const SIZE = statSync(DMG).size;
const URL = `http://127.0.0.1:${PORT}/Friday.dmg`;
const MANIFEST_URL = `http://127.0.0.1:${PORT}/latest.json`;
const BUILD = 999999;

const server = spawn("python3", ["-m", "http.server", String(PORT), "--bind", "127.0.0.1"], { cwd: WWW, stdio: "ignore" });
const stop = () => { try { server.kill(); } catch {} };
process.on("exit", stop);
await new Promise((r) => setTimeout(r, 800));

const writeManifest = (mode) => {
  let sig = "";
  if (mode === "signed") {
    const message = Buffer.from(`${URL}\n${SHA}\n${BUILD}`);
    sig = sign(null, message, privateKey).toString("base64");
  }
  writeFileSync(`${WWW}/latest.json`, JSON.stringify({
    version: "9.9.9", build: BUILD,
    commit: "a".repeat(40), shortCommit: "aaaaaaa",
    publishedAt: "2026-12-17T00:00:00Z",
    url: URL, sha256: SHA, size: SIZE, minMacOS: "14.0",
    notes: ["forged by attacker, sha256 of attacker DMG"],
    signature: sig,
  }, null, 2));
};

const runSelftest = async (label, withKey) => {
  const home = execSync("mktemp -d /tmp/f1-rerun.XXXX").toString().trim();
  const env = { ...process.env, FRIDAY_HOME: home, FRIDAY_TEST_UPDATE_URL: MANIFEST_URL };
  if (withKey) env.FRIDAY_RELEASE_PUBKEY = PUBHEX; else delete env.FRIDAY_RELEASE_PUBKEY;
  console.log(`\n=== ${label} (FRIDAY_RELEASE_PUBKEY=${withKey ? "set" : "unset"}) ===`);
  const child = spawn(BIN, ["--selftest", "updater"], { env });
  let out = "";
  child.stdout.on("data", (d) => { out += d; });
  child.stderr.on("data", (d) => { out += d; });
  const code = await new Promise((r) => child.on("close", r));
  console.log(out.trim().split("\n").slice(-4).join("\n"));
  console.log(`exit: ${code}`);
  execSync(`rm -rf ${home}`);
};

writeManifest("unsigned"); await runSelftest("RUN A: unsigned manifest, key set", true);
writeManifest("signed"); await runSelftest("RUN B: signed manifest, key set", true);
writeManifest("unsigned"); await runSelftest("RUN C: unsigned manifest, no key", false);
stop();