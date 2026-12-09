#!/usr/bin/env bun
// Usage: bun scripts/testflight.ts [build number]
import { sign } from "node:crypto";
import { readFileSync } from "node:fs";

const app = "6840610815";
const groupName = "Friday Beta";
const keyId = process.env.ASC_KEY_ID ?? "9Q5DLBF9P9";
const issuer = process.env.ASC_ISSUER_ID ?? "19b90ce7-6c90-4d8e-8c57-c2c7eff6c309";
const key = readFileSync(process.env.ASC_KEY_PATH ?? `${process.env.HOME}/.private/AuthKey_${keyId}.p8`, "utf8");
const wanted = process.argv[2];

const base64url = (value: string | Buffer) => Buffer.from(value).toString("base64url");
const token = () => {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid: keyId, typ: "JWT" }))}.${base64url(JSON.stringify({ iss: issuer, iat: now, exp: now + 1100, aud: "appstoreconnect-v1" }))}`;
  return `${unsigned}.${base64url(sign("sha256", Buffer.from(unsigned), { key, dsaEncoding: "ieee-p1363" }))}`;
};
const asc = async (path: string, body?: unknown) => {
  const reply = await fetch(`https://api.appstoreconnect.apple.com${path}`, {
    method: body ? "POST" : "GET",
    headers: { authorization: `Bearer ${token()}`, "content-type": "application/json" },
    body: body && JSON.stringify(body),
  });
  const text = await reply.text();
  if (!reply.ok) throw new Error(`${body ? "POST" : "GET"} ${path} failed (${reply.status}): ${text}`);
  return text ? JSON.parse(text) : null;
};

type Build = { id: string; attributes: { version: string; processingState: string; expired: boolean } };
const findBuild = async (): Promise<Build | undefined> => {
  const filter = wanted ? `&filter[version]=${wanted}` : "&filter[processingState]=VALID&filter[expired]=false";
  return (await asc(`/v1/builds?filter[app]=${app}${filter}&sort=-uploadedDate&limit=1`)).data[0];
};

let build = await findBuild();
for (let waited = 0; wanted && build?.attributes.processingState !== "VALID"; waited++) {
  if (waited === 60 || ["FAILED", "INVALID"].includes(build?.attributes.processingState ?? "")) {
    throw new Error(`Build ${wanted} is ${build?.attributes.processingState ?? "not uploaded"} after ${waited} min`);
  }
  console.log(`Build ${wanted}: ${build?.attributes.processingState ?? "not in App Store Connect yet"}, checking again in 1 min`);
  await Bun.sleep(60_000);
  build = await findBuild();
}
if (!build) throw new Error("No valid, unexpired build");
const version = build.attributes.version;

const group = (await asc(`/v1/apps/${app}/betaGroups?limit=200`)).data.find((g: { attributes: { name: string } }) => g.attributes.name === groupName);
if (!group) throw new Error(`No beta group named ${groupName}`);
const inGroup = (await asc(`/v1/betaGroups/${group.id}/builds?limit=200&fields[builds]=version`)).data.some((b: Build) => b.id === build.id);
if (!inGroup) await asc(`/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: "builds", id: build.id }] });

let review = (await asc(`/v1/builds/${build.id}/betaAppReviewSubmission`)).data;
if (!review) review = (await asc("/v1/betaAppReviewSubmissions", { data: { type: "betaAppReviewSubmissions", relationships: { build: { data: { type: "builds", id: build.id } } } } })).data;

console.log(`TESTFLIGHT: build ${version} in ${groupName}, beta review ${review.attributes.betaReviewState}, link ${group.attributes.publicLink}`);
