import { exportJWK, generateKeyPair, SignJWT, createRemoteJWKSet, jwtVerify } from "jose";
import { MemoryQuota } from "./quota";
import { gateway } from "./index";

const projectId = "friday-local";
const issuer = `https://securetoken.google.com/${projectId}`;
const keys = await generateKeyPair("RS256");
const jwk = { ...await exportJWK(keys.publicKey), kid: "local", alg: "RS256" };

const jwks = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  fetch: () => Response.json({ keys: [jwk] }),
});

function sign(subject: string) {
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ auth_time: now, email: `${subject}@example.com`, email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "local" })
    .setIssuedAt(now)
    .setIssuer(issuer)
    .setAudience(projectId)
    .setSubject(subject)
    .setExpirationTime(now + 3600)
    .sign(keys.privateKey);
}

const jwksURL = new URL("/jwks", jwks.url);
console.log("jwksURL:", jwksURL.href);
const fetched = await fetch(jwksURL);
console.log("jwks endpoint:", fetched.status, JSON.stringify(await fetched.json()).slice(0, 200));

const token = sign("preview-user");
try {
  const { payload } = await jwtVerify(token, createRemoteJWKSet(jwksURL), {
    algorithms: ["RS256"],
    issuer,
    audience: projectId,
    requiredClaims: ["exp", "sub", "iat", "auth_time"],
  });
  console.log("local jwtVerify OK:", JSON.stringify(payload));
} catch (error) {
  console.log("local jwtVerify FAILED:", (error as Error).name, (error as Error).message);
}

const gw = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  ...gateway({
    firebase: { apiKey: "public-test-value", authDomain: "test.firebaseapp.com", projectId },
    jwksURL,
    limits: { invite: 2, email: 2, emailCaller: 10, preview: 6, relay: 20 },
    budget: 1000,
    codingBudget: 6000,
    quota: new MemoryQuota(),
    apiKey: "test-value",
  } as never),
});

const res = await fetch(new URL("/v1/preview?url=https%3A%2F%2Fwiki.corp.example.com%2F", gw.url), {
  headers: { Authorization: `Bearer ${token}` },
});
console.log("gateway says:", res.status, JSON.stringify(await res.json()).slice(0, 300));

jwks.stop(true);
gw.stop(true);