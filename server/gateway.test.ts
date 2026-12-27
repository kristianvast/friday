import { afterAll, beforeAll, expect, test } from "bun:test";
import { exportJWK, generateKeyPair, SignJWT } from "jose";
import type { Mail } from "./email";
import { createHmac } from "node:crypto";
import { stripeBilling } from "./billing";
import { cost, gateway } from "./index";
import { createFcmSender, MemoryDevices } from "./push";
import type { ApnsSender, DeviceRegistration, PushPayload } from "./push";
import { codingBudgetRatios, FirestoreQuota, MemoryInvites, MemoryQuota, nextWeek, planBudgets } from "./quota";
import { attestationIssuer, localAttestor } from "./tee";
import { createLocalJWKSet, jwtVerify } from "jose";

const projectId = "friday-local";
const issuer = `https://securetoken.google.com/${projectId}`;
const keys = await generateKeyPair("RS256");
const { privateKey: unrelated } = await generateKeyPair("RS256");
const jwk = { ...await exportJWK(keys.publicKey), kid: "local", alg: "RS256" };
const streamed = 'data: {"candidates":[{"content":{"parts":[{"text":"ans"}]}}]}\r\n\r\ndata: {"candidates":[{"content":{"parts":[{"text":"wer"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":10}}\r\n\r\n';
const [slowStart, slowEnd] = streamed.split("\r\n\r\n").filter(Boolean).map((event) => `${event}\r\n\r\n`) as [string, string];
let finishSlow = () => {};
const slowGate = new Promise<void>((resolve) => { finishSlow = resolve; });
const liveSetups: unknown[] = [];
const liveUsage = {
  promptTokenCount: 600, promptTokensDetails: [{ modality: "TEXT", tokenCount: 400 }, { modality: "AUDIO", tokenCount: 200 }],
  responseTokenCount: 50, responseTokensDetails: [{ modality: "AUDIO", tokenCount: 50 }], thoughtsTokenCount: 20,
};
const upstream = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  async fetch(request, server) {
    const path = new URL(request.url).pathname;
    if (path === "/jwks") return Response.json({ keys: [jwk] });
    if (path === "/live" && new URL(request.url).searchParams.get("key") === "test-value" && server.upgrade(request)) return;
    if (request.method !== "POST" || request.headers.get("x-goog-api-key") !== "test-value") {
      return Response.json({ error: { message: "Wrong upstream method or auth" } }, { status: 400 });
    }
    const body = await request.json();
    if ((path === "/v1beta/models/gemini-3.8-flash:generateContent" || path === "/v1beta/models/gemini-4-neon:generateContent" || path === "/v1beta/models/gemini-helium:generateContent") && body.contents?.[0] === "test prompt") {
      return Response.json({ candidates: [{ content: { parts: [{ text: "answer" }] } }], usageMetadata: { promptTokenCount: 1000, candidatesTokenCount: 100 } });
    }
    if (path === "/v1beta/models/gemini-nano-banana-3:generateContent" && body.contents?.[0] === "draw a pelican") {
      return Response.json({
        candidates: [{ content: { parts: [{ inlineData: { mimeType: "image/png", data: "iVBORw0K" } }] } }],
        usageMetadata: { promptTokenCount: 100, candidatesTokenCount: 1130,
          candidatesTokensDetails: [{ modality: "IMAGE", tokenCount: 1120 }, { modality: "TEXT", tokenCount: 10 }] },
      });
    }
    if (path === "/v1beta/models/gemini-4-hydrogen:streamGenerateContent" && body.contents?.[0] === "test prompt") {
      return new Response(streamed, { headers: { "content-type": "text/event-stream" } });
    }
    if (path === "/v1beta/models/gemini-4-hydrogen:streamGenerateContent" && body.contents?.[0] === "slow prompt") {
      return new Response(new ReadableStream({
        async start(controller) {
          controller.enqueue(new TextEncoder().encode(slowStart));
          await slowGate;
          controller.enqueue(new TextEncoder().encode(slowEnd));
          controller.close();
        },
      }), { headers: { "content-type": "text/event-stream" } });
    }
    return Response.json({ error: { message: "Unexpected upstream payload" } }, { status: 400 });
  },
  websocket: {
    message(socket, raw) {
      const message = JSON.parse(String(raw));
      if (message.setup) {
        liveSetups.push(message.setup);
        socket.send(JSON.stringify({ setupComplete: {} }));
      }
      if (message.realtimeInput) socket.send(JSON.stringify({ serverContent: { turnComplete: true }, usageMetadata: liveUsage }));
    },
  },
});
const fetched: string[] = [];
const redirect = (location: string, status = 302) => new Response(null, { status, headers: { location } });
const page = (html: string) => new Response(html, { headers: { "content-type": "text/html; charset=utf-8" } });
const pages: Record<string, () => Response> = {
  "https://vertexaisearch.cloud.google.com/grounding-api-redirect/abc": () => redirect("https://www.example.com/start"),
  "https://www.example.com/start": () => redirect("/article", 301),
  "https://www.example.com/article": () => page(`<html><head><title>Fallback</title>
    <meta property="og:title" content="Pelicans &amp; friends"><meta property="og:site_name" content='Bird News'>
    <meta name="description" content="Where pelicans nest."><meta property="og:image" content="/img/p.jpg">
    <link rel="shortcut icon" href="//static.example.com/i.png"></head><body>${"x".repeat(600_000)}</body></html>`),
  "https://cdn.example.com/photo.png": () => new Response("png", { headers: { "content-type": "image/png" } }),
  "https://evil.example.com/": () => redirect("https://10.0.0.1/"),
  "https://sneaky.example.com/": () => redirect("https://metadata.google.internal/computeMetadata"),
};
const web = async (url: string) => {
  fetched.push(url);
  const hop = /^https:\/\/hop\.example\.com\/(\d+)$/.exec(url)?.[1];
  if (hop !== undefined) return Number(hop) < 10 ? redirect(`/${Number(hop) + 1}`) : page("<title>Hop end</title>");
  return pages[url]?.() ?? new Response("missing", { status: 404 });
};
const config = {
  firebase: { apiKey: "public-test-value", authDomain: "test.firebaseapp.com", projectId },
  jwksURL: new URL("/jwks", upstream.url),
  limits: { invite: 2, email: 2, emailCaller: 10, preview: 6, relay: 20 },
  web,
  budget: 1000,
  codingBudget: 6000,
  liveURL: new URL("/live", upstream.url).href.replace(/^http/, "ws"),
  upstream: Object.assign(
    (input: Parameters<typeof fetch>[0], init?: RequestInit) => fetch(new URL(new URL(String(input)).pathname, upstream.url), init),
    { preconnect: fetch.preconnect },
  ),
};
const invites = new MemoryInvites();
for (const name of [
  "alice", "bob", "generate-user", "stream-user", "turn-user", "image-user", "preview-user", "push-user", "neon-user", "helium-user", "coding-user",
  "plan-user", "free-budget-user", "pro-budget-user", "live-pro-user", "discovery-user", "other-discovery-user",
]) invites.approvals.add(`${name}@example.com`);
const sent: ({ to: string; replyTo?: string } & Mail)[] = [];
const mail = {
  link: async (email: string, continueUrl: string) =>
    `https://friday-local.firebaseapp.com/__/auth/action?apiKey=web-key&mode=signIn&oobCode=code-${encodeURIComponent(email)}&continueUrl=${encodeURIComponent(continueUrl)}&lang=en`,
  send: async (to: string, message: Mail, replyTo?: string) => { sent.push({ to, replyTo, ...message }); },
};
const quota = new MemoryQuota();
const devices = new MemoryDevices();
const pushes: { device: DeviceRegistration; payload: PushPayload }[] = [];
const expiredToken = "deadbeef".repeat(8);
const apnsSender: ApnsSender = async (device, payload) => {
  pushes.push({ device, payload });
  if (device.token === expiredToken) return { ok: false, status: 410, invalidToken: true, reason: "Unregistered" };
  return { ok: true, status: 200 };
};
const server = (apiKey?: string) => Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  ...gateway({ ...config, quota: apiKey ? quota : new MemoryQuota(), invites, owners: new Set(["owner@example.com"]), allowance: 2, apiKey,
    devices: apiKey ? devices : new MemoryDevices(),
    apnsSender: apiKey ? apnsSender : undefined,
    mail: apiKey ? mail : undefined }),
});
const keyed = server("test-value");
const unkeyed = server();

function sign(subject: string, audience = projectId, expiresIn = 3600, correctKey = true, verified = true) {
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ auth_time: now, email: `${subject}@Example.com`, email_verified: verified })
    .setProtectedHeader({ alg: "RS256", kid: "local" })
    .setIssuedAt(now)
    .setIssuer(issuer)
    .setAudience(audience)
    .setSubject(subject)
    .setExpirationTime(now + expiresIn)
    .sign(correctKey ? keys.privateKey : unrelated);
}

const post = (base: URL, path: string, token?: string, body?: unknown) => fetch(new URL(path, base), {
  method: "POST",
  headers: {
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    ...(body ? { "content-type": "application/json" } : {}),
  },
  body: body ? JSON.stringify(body) : undefined,
});
const live = "/v1/live";
test("Agents relay enforces auth, pairs same-user sockets, isolates users, and forwards binary frames", async () => {
  const macId = "01".repeat(16);
  const badUrl = new URL("/v1/agents/relay?mac=bad&role=mac", unkeyed.url);
  const url = (role: "mac" | "phone") => new URL(`/v1/agents/relay?mac=${macId}&role=${role}`, unkeyed.url);
  const aliceToken = await sign("alice");
  const bobToken = await sign("bob");
  expect((await fetch(url("mac"))).status).toBe(401);
  expect((await fetch(url("mac"), { headers: { authorization: `Bearer ${await sign("outsider")}` } })).status).toBe(403);
  expect((await fetch(badUrl, { headers: { authorization: `Bearer ${aliceToken}` } })).status).toBe(400);
  expect((await fetch(url("mac"), { headers: { authorization: `Bearer ${aliceToken}` } })).status).toBe(426);

  const openWs = (target: URL, token: string) => {
    const ws = new WebSocket(target.href.replace(/^http/, "ws"), { headers: { authorization: `Bearer ${token}` } });
    ws.binaryType = "arraybuffer";
    const queue: Array<string | Uint8Array> = [];
    let wake: (() => void) | undefined;
    ws.onmessage = (event) => {
      queue.push(typeof event.data === "string" ? event.data : new Uint8Array(event.data as ArrayBuffer));
      wake?.();
      wake = undefined;
    };
    const next = () => new Promise<string | Uint8Array>((resolve, reject) => {
      const immediate = queue.shift();
      if (immediate !== undefined) return resolve(immediate);
      const timer = setTimeout(() => reject(new Error("Timed out waiting for relay frame")), 3000);
      wake = () => {
        clearTimeout(timer);
        resolve(queue.shift()!);
      };
    });
    return { ws, next };
  };

  const mac = openWs(url("mac"), aliceToken);
  const bobPhone = openWs(url("phone"), bobToken);
  const alicePhone = openWs(url("phone"), aliceToken);
  expect(await mac.next()).toBe("paired");
  expect(await alicePhone.next()).toBe("paired");

  const payload = new Uint8Array([0xde, 0xad, 0xbe, 0xef]);
  alicePhone.ws.send(payload);
  expect(await mac.next()).toEqual(payload);
  mac.ws.send(new Uint8Array([1, 2, 3]));
  expect(await alicePhone.next()).toEqual(new Uint8Array([1, 2, 3]));

  const closed = new Promise<number>((resolve) => { mac.ws.onclose = (event) => resolve(event.code); });
  alicePhone.ws.close();
  expect(await closed).toBe(1001);
  bobPhone.ws.close();
});
const liveRequest = (base: URL, token: string) => fetch(new URL(live, base), { headers: { Authorization: `Bearer ${token}` } });
const generate = "/v1/generate";
let alice: string;
let bob: string;

beforeAll(async () => {
  [alice, bob] = await Promise.all([sign("alice"), sign("bob")]);
});

afterAll(async () => {
  await Promise.all([keyed.stop(true), unkeyed.stop(true), upstream.stop(true)]);
});

test("health, source and sign-in are served without credentials", async () => {
  const health = await fetch(new URL("/health", unkeyed.url));
  const signin = await fetch(new URL("/signin", unkeyed.url));
  const source = await fetch(new URL("/source", unkeyed.url), { redirect: "manual" });
  expect(source.status).toBe(302);
  expect(source.headers.get("location")).toBe("https://github.com/kristianvast/friday");
  expect(health.status).toBe(200);
  expect(await health.json()).toEqual({ ok: true });
  expect(signin.status).toBe(200);
  expect(signin.headers.get("content-type")).toContain("text/html");
  expect(await signin.text()).toContain("public-test-value");
});

test("a sealed gateway attests with the nonce and its TLS key, an unsealed one has no attestation", async () => {
  const attestor = await localAttestor(`sha256:${"b".repeat(64)}`);
  const tls = Buffer.from(new Uint8Array(32).fill(9)).toString("base64url");
  const sealed = gateway({ ...config, quota: new MemoryQuota(), invites, owners: new Set(), allowance: 0,
    sealed: { base: "https://gateway.test", attest: attestor.attest, tls: () => tls } });
  const nonce = Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
  const reply = await sealed.fetch(new Request(`https://gateway.test/v1/attest?nonce=${nonce}`), undefined as never);
  expect(reply!.status).toBe(200);
  const body = await reply!.json();
  const { payload } = await jwtVerify(body.token, createLocalJWKSet(attestor.jwks), { issuer: attestationIssuer, audience: "https://gateway.test" });
  expect(payload.eat_nonce).toEqual([nonce, tls]);
  expect(body.publicKey).toBeUndefined();
  expect(body.imageDigest).toBe(`sha256:${"b".repeat(64)}`);
  expect((await sealed.fetch(new Request("https://gateway.test/v1/attest?nonce=short"), undefined as never))!.status).toBe(400);
  expect((await fetch(new URL(`/v1/attest?nonce=${nonce}`, unkeyed.url))).status).toBe(404);
});

test("invite requests need no sign-in, answer the browser preflight, validate input and are capped per caller", async () => {
  const invite = "/v1/invite";
  const from = (address: string, body: unknown) => fetch(new URL(invite, unkeyed.url), {
    method: "POST",
    headers: { "content-type": "application/json", "x-forwarded-for": `10.0.0.1, ${address}` },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
  const preflight = await fetch(new URL(invite, unkeyed.url), { method: "OPTIONS" });
  expect(preflight.status).toBe(204);
  expect(preflight.headers.get("access-control-allow-origin")).toBe("*");

  for (const bad of ["not json", {}, { email: "no-at-sign" }, { email: "a@b" }, { email: "a@b.co", github: "bad name" },
    { email: `${"x".repeat(2000)}@b.co` }]) {
    expect((await from("1.1.1.1", bad)).status).toBe(400);
  }
  expect(invites.entries.size).toBe(0);

  const accepted = await from("2.2.2.2", { email: " Maya@Example.com ", github: "maya-dev" });
  expect(accepted.status).toBe(200);
  expect(accepted.headers.get("access-control-allow-origin")).toBe("*");
  expect(await accepted.json()).toEqual({ ok: true });
  expect((await from("2.2.2.2", { email: "maya@example.com" })).status).toBe(200);
  expect((await from("2.2.2.2", { email: "third@example.com" })).status).toBe(429);
  expect((await from("3.3.3.3", { email: "jonas@example.com" })).status).toBe(200);
  expect([...invites.entries.values()]).toEqual([{ email: "maya@example.com" }, { email: "jonas@example.com" }]);
});

test("email sign-in links go out through the mailer to /signin with the app state, escaped and capped per address", async () => {
  const send = (base: URL, body: unknown) => fetch(new URL("/v1/email-link", base), {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body),
  });
  expect((await send(unkeyed.url, { email: "a@b.co" })).status).toBe(503);
  for (const bad of [{}, { email: "nope" }, { email: "a@b.co", state: "short" }]) {
    expect((await send(keyed.url, bad)).status).toBe(400);
  }
  const state = "ab".repeat(32);
  const accepted = await send(keyed.url, { email: " Mail<x>@Example.com ", state });
  expect(accepted.status).toBe(200);
  const [message] = sent;
  expect(message?.to).toBe("mail<x>@example.com");
  expect(message?.html).toContain("mail&#60;x&#62;@example.com");
  expect(message?.html).not.toContain("<x>");
  const link = new URL(/Sign in: (\S+)/.exec(message?.text ?? "")?.[1] ?? "");
  expect(link.origin).toBe(new URL(keyed.url).origin);
  expect(link.pathname).toBe("/signin");
  expect(Object.fromEntries(link.searchParams)).toEqual({
    apiKey: "web-key", mode: "signIn", oobCode: "code-mail<x>@example.com", lang: "en", state,
  });
  expect((await send(keyed.url, { email: "mail<x>@example.com" })).status).toBe(200);
  expect((await send(keyed.url, { email: "mail<x>@example.com" })).status).toBe(429);
  expect(sent.length).toBe(2);
});

test("the website's account page calls the gateway across origins and its sign-in links return to /account", async () => {
  const site = "https://friday.vastveit.dev";
  const page = await (await fetch(new URL("/signin", keyed.url))).text();
  expect(page).toContain(`const api = ${JSON.stringify(new URL(keyed.url).origin)};`);
  const preflight = await fetch(new URL("/v1/access", keyed.url), { method: "OPTIONS" });
  expect(preflight.status).toBe(204);
  expect(preflight.headers.get("access-control-allow-origin")).toBe(site);
  expect(preflight.headers.get("access-control-allow-headers")).toContain("authorization");
  const unsigned = await post(keyed.url, "/v1/invites");
  expect(unsigned.status).toBe(401);
  expect(unsigned.headers.get("access-control-allow-origin")).toBe(site);
  expect((await fetch(new URL(live, keyed.url), { method: "OPTIONS" })).headers.get("access-control-allow-origin")).toBeNull();
  const before = sent.length;
  const reply = await fetch(new URL("/v1/email-link", keyed.url), {
    method: "POST", headers: { "content-type": "application/json", origin: site }, body: JSON.stringify({ email: "site@example.com" }),
  });
  expect(reply.status).toBe(200);
  const link = new URL(/Sign in: (\S+)/.exec(sent[before]?.text ?? "")?.[1] ?? "");
  expect(link.origin + link.pathname).toBe(`${site}/account`);
  expect(link.searchParams.get("oobCode")).toBe("code-site@example.com");
});

test.each(["missing", "garbage", "expired", "wrong audience", "wrong signature"])("rejects %s JWT before looking for a Gemini key", async (kind) => {
  const token = kind === "missing" ? undefined : kind === "garbage" ? "garbage" :
    kind === "expired" ? await sign("alice", projectId, -60) :
    kind === "wrong audience" ? await sign("alice", "other-project") :
    await sign("alice", projectId, 3600, false);
  const result = await post(unkeyed.url, generate, token);
  expect(result.status).toBe(401);
});

test("valid signed JWT reaches the missing-key gate for generation and Live", async () => {
  for (const response of [await post(unkeyed.url, generate, alice), await liveRequest(unkeyed.url, alice)]) {
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ error: { message: "Gemini API key is not configured" } });
  }
});

test("only approved, verified emails and owners reach Gemini; others are told they are on the list", async () => {
  const waiting = await liveRequest(keyed.url, await sign("stranger"));
  expect(waiting.status).toBe(403);
  expect((await waiting.json()).error.message).toContain("on the list");
  const prompt = { model: "gemini-3.8-flash", body: { contents: ["test prompt"] } };
  expect((await post(keyed.url, generate, await sign("stranger"), prompt)).status).toBe(403);
  expect((await post(keyed.url, generate, await sign("alice", projectId, 3600, true, false), prompt)).status).toBe(403);
  expect((await post(keyed.url, generate, await sign("owner"), prompt)).status).toBe(200);
});

test("access reports approval and puts unapproved callers on the waitlist", async () => {
  const access = "/v1/access";
  expect((await post(unkeyed.url, access)).status).toBe(401);
  const approved = await post(unkeyed.url, access, await sign("alice"));
  expect(await approved.json()).toEqual({ email: "alice@example.com", access: "approved" });
  const waiting = await post(unkeyed.url, access, await sign("newcomer"));
  expect(await waiting.json()).toEqual({ email: "newcomer@example.com", access: "waitlist" });
  expect(invites.entries.get("newcomer@example.com")).toEqual({ email: "newcomer@example.com" });
  expect(invites.approvals.has("newcomer@example.com")).toBe(false);
});

test("Live is relayed with the model pinned, charged from real usage and cut off once the budget is spent", async () => {
  const url = new URL(live, keyed.url);
  url.protocol = "ws:";
  const BunWebSocket = WebSocket as unknown as new (url: string, options: Bun.WebSocketOptions) => WebSocket;
  const socket = new BunWebSocket(url.href, { headers: { Authorization: `Bearer ${bob}` } });
  const received: unknown[] = [];
  const closed = new Promise<CloseEvent>((resolve) => { socket.onclose = resolve; });
  socket.onmessage = (event) => {
    const message = JSON.parse(String(event.data));
    received.push(message);
    if (message.setupComplete) socket.send(JSON.stringify({ realtimeInput: { text: "hi" } }));
  };
  socket.onopen = () => socket.send(JSON.stringify({ setup: { model: "models/other", generationConfig: { responseModalities: ["AUDIO"] } } }));
  expect((await closed).code).toBe(1008);
  expect(liveSetups).toEqual([{ model: "models/gemini-live-1", generationConfig: { responseModalities: ["AUDIO"] } }]);
  expect(received).toEqual([{ setupComplete: {} }, { serverContent: { turnComplete: true }, usageMetadata: liveUsage }]);
  expect(await quota.spent("bob")).toBe(1590);
  expect((await liveRequest(keyed.url, bob)).status).toBe(429);
});

test("generation allowlists models, forwards the body, charges real usage and stops at the daily budget", async () => {
  const token = await sign("generate-user");
  const body = { contents: ["test prompt"] };
  expect((await post(keyed.url, generate, token, { model: "gemini-live-1", body })).status).toBe(400);
  const allowed = { model: "gemini-3.8-flash", body };
  const response = await post(keyed.url, generate, token, allowed);
  expect(response.status).toBe(200);
  expect((await response.json()).candidates).toEqual([{ content: { parts: [{ text: "answer" }] } }]);
  expect(await quota.spent("generate-user")).toBe(1125);
  expect((await post(keyed.url, generate, token, allowed)).status).toBe(429);
  expect((await liveRequest(keyed.url, token)).status).toBe(429);
});

test("the image model is allowlisted and its image output is charged at the image rate", async () => {
  const token = await sign("image-user");
  const response = await post(keyed.url, generate, token, { model: "gemini-nano-banana-3", body: { contents: ["draw a pelican"] } });
  expect(response.status).toBe(200);
  expect((await response.json()).candidates[0].content.parts[0].inlineData.mimeType).toBe("image/png");
  expect(await quota.spent("image-user")).toBe(100 * 1.5 + 1120 * 30 + 10 * 7.5);
});

test("link previews follow https redirects, refuse private hosts, cap redirects, cache per url and are capped per user", async () => {
  const token = await sign("preview-user");
  const ask = (target?: string, as: string | null = token) => fetch(new URL(`/v1/preview${target === undefined ? "" : `?url=${encodeURIComponent(target)}`}`, keyed.url),
    { headers: as ? { Authorization: `Bearer ${as}` } : {} });
  const grounding = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/abc";
  expect((await ask(grounding, null)).status).toBe(401);
  expect((await ask(grounding, await sign("stranger"))).status).toBe(403);
  expect((await post(keyed.url, "/v1/preview", token)).status).toBe(404);
  for (const bad of [undefined, "http://www.example.com/", "https://127.0.0.1/", "https://[::1]/", "https://localhost/", "https://printer.local/",
    "https://metadata.google.internal/", "https://www.example.com:8443/"]) {
    expect((await ask(bad)).status).toBe(400);
  }
  expect(fetched).toEqual([]);
  const article = {
    url: "https://www.example.com/article", title: "Pelicans & friends", site: "Bird News", description: "Where pelicans nest.",
    image: "https://www.example.com/img/p.jpg", icon: "https://static.example.com/i.png",
  };
  expect(await (await ask(grounding)).json()).toEqual(article);
  expect(fetched).toEqual([grounding, "https://www.example.com/start", "https://www.example.com/article"]);
  expect(await (await ask(grounding)).json()).toEqual(article);
  expect(fetched).toHaveLength(3);
  expect(await (await ask("https://cdn.example.com/photo.png")).json()).toEqual({ url: "https://cdn.example.com/photo.png" });
  expect((await ask("https://evil.example.com/")).status).toBe(502);
  expect((await ask("https://sneaky.example.com/")).status).toBe(502);
  expect(fetched.filter((url) => url.includes("10.0.0.1") || url.includes(".internal"))).toEqual([]);
  expect((await ask("https://hop.example.com/0")).status).toBe(502);
  expect(fetched.filter((url) => url.startsWith("https://hop.example.com/"))).toHaveLength(6);
  expect(await (await ask("https://hop.example.com/5")).json()).toEqual({
    url: "https://hop.example.com/10", title: "Hop end", site: "hop.example.com", icon: "https://hop.example.com/favicon.ico",
  });
  const capped = await ask("https://cdn.example.com/other.png");
  expect(capped.status).toBe(429);
  expect(await quota.spent("preview-user")).toBe(0);
});

test("generation streams server-sent events when asked", async () => {
  const token = await sign("stream-user");
  const body = { contents: ["test prompt"] };
  expect((await post(keyed.url, generate, token, { model: "gemini-4-hydrogen", body, stream: "yes" })).status).toBe(400);
  const response = await post(keyed.url, generate, token, { model: "gemini-4-hydrogen", body, stream: true });
  expect(response.status).toBe(200);
  expect(response.headers.get("content-type")).toBe("text/event-stream");
  expect(await response.text()).toBe(streamed);
  expect(await quota.spent("stream-user")).toBe(90);
});

test("Gemini 4 Neon is allowed and charged at its own rate", async () => {
  const response = await post(keyed.url, generate, await sign("neon-user"), { model: "gemini-4-neon", body: { contents: ["test prompt"] } });
  expect(response.status).toBe(200);
  expect(await quota.spent("neon-user")).toBe(1000 * 3 + 100 * 15);
});

test("Gemini Helium is allowed on the daily and coding budgets and charged at its own rate", async () => {
  const token = await sign("helium-user");
  const call = { model: "gemini-helium", body: { contents: ["test prompt"] } };
  expect((await post(keyed.url, generate, token, call)).status).toBe(200);
  expect(await quota.spent("helium-user")).toBe(1000 * 1.5 + 100 * 7.5);
  expect((await post(keyed.url, generate, token, { ...call, pot: "coding" })).status).toBe(200);
  expect(await quota.spent("helium-user", "coding")).toBe(1000 * 1.5 + 100 * 7.5);
});

test("cached prompt tokens are charged at the model's cached rate", () => {
  const usage = { promptTokenCount: 1000, cachedContentTokenCount: 800, cacheTokensDetails: [{ modality: "TEXT", tokenCount: 800 }], candidatesTokenCount: 10 };
  expect(cost("gemini-4-neon", usage)).toBe(Math.ceil(200 * 3 + 800 * 0.15 + 10 * 15));
  const voice = [{ modality: "TEXT", tokenCount: 4000 }, { modality: "AUDIO", tokenCount: 1000 }, { modality: "IMAGE", tokenCount: 1000 }];
  expect(cost("gemini-live-1", { promptTokenCount: 6000, promptTokensDetails: voice, cachedContentTokenCount: 6000, cacheTokensDetails: voice }))
    .toBe(4000 * 0.0375 + 1000 * 0.15 + 1000 * 0.05);
  expect(cost("gemini-3.1-flash-image", { promptTokenCount: 100, cachedContentTokenCount: 100 })).toBe(100 * 0.5);
});

test("coding calls on Neon and Hydrogen spend the weekly coding budget, not the daily one, and end with a quota error", async () => {
  const token = await sign("coding-user");
  const body = { contents: ["test prompt"] };
  expect((await post(keyed.url, generate, token, { model: "gemini-3.8-flash", body, pot: "coding" })).status).toBe(400);
  expect((await post(keyed.url, generate, token, { model: "gemini-4-neon", body, pot: "daily" })).status).toBe(400);
  const coding = { model: "gemini-4-neon", body, pot: "coding" };
  expect((await post(keyed.url, generate, token, coding)).status).toBe(200);
  expect((await post(keyed.url, generate, token, coding)).status).toBe(200);
  expect(await quota.spent("coding-user", "coding")).toBe(9000);
  expect(await quota.spent("coding-user")).toBe(0);
  const capped = await post(keyed.url, generate, token, { ...coding, stream: true });
  expect(capped.status).toBe(429);
  const message: string = (await capped.json()).error.message;
  expect(message).toStartWith("insufficient_quota:");
  expect(message).toContain(nextWeek());
  expect((await post(keyed.url, generate, token, { model: "gemini-4-neon", body })).status).toBe(200);
  const plan = await fetch(new URL("/v1/plan", keyed.url), { headers: { Authorization: `Bearer ${token}` } });
  expect((await plan.json()).coding).toEqual({ budget: 6000, used: 9000, resets: nextWeek() });
});

test("a turn keeps streaming after its reader drops; the owner reattaches from the last event id and is charged once", async () => {
  const token = await sign("turn-user");
  const get = (path: string, as = token) => fetch(new URL(path, keyed.url), { headers: { Authorization: `Bearer ${as}` } });
  expect((await post(keyed.url, "/v1/turns", token, { model: "gemini-live-1", body: {} })).status).toBe(400);
  const started = await post(keyed.url, "/v1/turns", token, { model: "gemini-4-hydrogen", body: { contents: ["slow prompt"] } });
  expect(started.status).toBe(200);
  expect(started.headers.get("content-type")).toBe("text/event-stream");
  const reader = started.body!.getReader();
  const decoder = new TextDecoder();
  let head = "";
  while (!head.includes("id: 1\n")) head += decoder.decode((await reader.read()).value, { stream: true });
  await reader.cancel();
  const id = /event: turn\ndata: \{"id":"([0-9a-f-]{36})"\}/.exec(head)?.[1] ?? "";
  expect(head).toContain('id: 1\ndata: {"candidates":[{"content":{"parts":[{"text":"ans"}]}}]}\n\n');
  expect((await get(`/v1/turns/${id}?after=1`, alice)).status).toBe(404);
  expect((await get(`/v1/turns/${id}?after=9`)).status).toBe(400);
  const resumed = await get(`/v1/turns/${id}?after=1`);
  finishSlow();
  const tail = await resumed.text();
  expect(tail).not.toContain("id: 1\n");
  expect(tail).toContain('id: 2\ndata: {"candidates":[{"content":{"parts":[{"text":"wer"}]}}],"usageMetadata"');
  expect((await (await get(`/v1/turns/${id}`)).text()).match(/^id: /gm)).toHaveLength(2);
  expect(await quota.spent("turn-user")).toBe(90);
  expect((await get("/v1/turns/3f1c0c52-6a51-4c0e-9a57-0c7d2f4b8a11")).status).toBe(404);
});

test("Cloud users invite up to their allowance; invitees get Friday Cloud and Plus, show as joined, and owners are unlimited", async () => {
  const list = async (token: string) => post(keyed.url, "/v1/invites", token);
  const invite = (token: string, email: string) => post(keyed.url, "/v1/invites/send", token, { email });
  expect((await list(await sign("waiting-user"))).status).toBe(403);
  invites.approvals.add("inviter@example.com");
  const inviter = await sign("inviter");
  expect(await (await list(inviter)).json()).toEqual({ left: 2, sent: [] });
  expect((await invite(inviter, "nope")).status).toBe(400);
  expect((await invite(inviter, "inviter@example.com")).status).toBe(409);
  expect((await invite(inviter, "alice@example.com")).status).toBe(409);
  const first = await invite(inviter, " Friend1@Example.com ");
  expect(first.status).toBe(200);
  expect(await first.json()).toEqual({ left: 1, sent: [{ email: "friend1@example.com", joined: false }] });
  const mail = sent.at(-1);
  expect(mail?.to).toBe("friend1@example.com");
  expect(mail?.replyTo).toBe("inviter@example.com");
  expect(mail?.subject).toBe("inviter@example.com invited you to Friday");
  expect(await (await post(keyed.url, "/v1/access", await sign("friend1"))).json()).toEqual({ email: "friend1@example.com", access: "approved" });
  expect((await (await list(inviter)).json()).sent).toEqual([{ email: "friend1@example.com", joined: true }]);
  expect((await quota.account("friend1")).plan).toBe("plus");
  invites.approvals.add("listed@example.com");
  await post(keyed.url, "/v1/access", await sign("listed"));
  expect((await quota.account("listed")).plan).toBe("free");
  expect((await invite(inviter, "friend2@example.com")).status).toBe(200);
  const over = await invite(inviter, "friend3@example.com");
  expect(over.status).toBe(403);
  expect((await over.json()).error.message).toBe("You have no invites left");
  expect(await invites.lookup("friend3@example.com")).toBeNull();
  expect((await list(await sign("friend1"))).status).toBe(200);
  const owner = await sign("owner");
  for (const name of ["o1", "o2", "o3"]) expect((await invite(owner, `${name}@example.com`)).status).toBe(200);
  expect((await (await list(owner)).json()).left).toBeNull();
});

test("push registration validates tokens and auth, delivers via APNs, prunes 410 devices, and reports unconfigured APNs", async () => {
  const token = await sign("push-user");
  const goodToken = "0123456789abcdef".repeat(4);
  const del = (base: URL, jwt?: string, body?: unknown) => fetch(new URL("/v1/push/register", base), {
    method: "DELETE",
    headers: { ...(jwt ? { Authorization: `Bearer ${jwt}` } : {}), "content-type": "application/json" },
    body: JSON.stringify(body),
  });

  expect((await post(keyed.url, "/v1/push/register", undefined, { token: goodToken })).status).toBe(401);
  expect((await post(keyed.url, "/v1/push/register", await sign("stranger"), { token: goodToken })).status).toBe(403);
  for (const bad of [{}, { token: "short" }, { token: "z".repeat(64) }, { token: goodToken, environment: "staging" },
    { token: goodToken, platform: "web" }, { token: "short", platform: "android" }, { token: "has space in fcm token value", platform: "android" }]) {
    expect((await post(keyed.url, "/v1/push/register", token, bad)).status).toBe(400);
  }

  expect((await post(keyed.url, "/v1/push/register", token, { token: goodToken.toUpperCase(), environment: "sandbox", deviceId: "iphone-1" })).status).toBe(200);
  expect((await post(keyed.url, "/v1/push/register", token, { token: expiredToken, environment: "production", deviceId: "iphone-old" })).status).toBe(200);
  expect((await post(keyed.url, "/v1/push/send", token, { title: " ", body: "hi" })).status).toBe(400);
  expect((await post(keyed.url, "/v1/push/send", token, { title: "hi", body: "" })).status).toBe(400);

  const first = await post(keyed.url, "/v1/push/send", token, {
    title: "Agent needs input", body: "Approve deploy?", eventId: "evt-1", kind: "question", agent: "omo", sessionId: "sess-1",
  });
  expect(first.status).toBe(200);
  expect(await first.json()).toEqual({ sent: 1, failed: 1, removed: 1, configured: true });
  expect(pushes).toHaveLength(2);
  expect(pushes.find((entry) => entry.device.token === goodToken)).toMatchObject({
    device: { token: goodToken, environment: "sandbox", deviceId: "iphone-1", platform: "ios" },
    payload: { title: "Agent needs input", body: "Approve deploy?", eventId: "evt-1", kind: "question", agent: "omo", sessionId: "sess-1" },
  });

  const second = await post(keyed.url, "/v1/push/send", token, { title: "Follow-up", body: "Still here" });
  expect(await second.json()).toEqual({ sent: 1, failed: 0, removed: 0, configured: true });
  expect(pushes).toHaveLength(3);

  expect((await del(keyed.url, token, { token: "not-hex" })).status).toBe(400);
  expect((await del(keyed.url, token, { token: goodToken })).status).toBe(200);
  const afterDelete = await post(keyed.url, "/v1/push/send", token, { title: "After delete", body: "Nobody home" });
  expect(await afterDelete.json()).toEqual({ sent: 0, failed: 0, removed: 0, configured: true });
  expect(pushes).toHaveLength(3);

  expect((await post(unkeyed.url, "/v1/push/register", token, { token: goodToken })).status).toBe(200);
  const unconfigured = await post(unkeyed.url, "/v1/push/send", token, { title: "Local", body: "No APNs" });
  expect(unconfigured.status).toBe(200);
  expect(await unconfigured.json()).toEqual({ sent: 0, failed: 0, removed: 0, configured: false });
});

test("push registration and delivery support Android FCM HTTP v1 and prune UNREGISTERED and INVALID_ARGUMENT tokens", async () => {
  const fcmCalls: { url: string; auth: string | null; body: unknown }[] = [];
  const goodFcm = "dQw4w9WgXcQ:APA91bHun4MxP5egoKMwt2KZFBaFUH-1RYqxGoodToken_01";
  const unregisteredFcm = "dQw4w9WgXcQ:APA91bHun4MxP5egoKMwt2KZFBaFUH-1RYqxGoneToken_02";
  const invalidFcm = "dQw4w9WgXcQ:APA91bHun4MxP5egoKMwt2KZFBaFUH-1RYqxBadToken_03";
  const transientFcm = "dQw4w9WgXcQ:APA91bHun4MxP5egoKMwt2KZFBaFUH-1RYqxRetryToken_04";
  const fcmFetcher = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    const headers = new Headers(init?.headers);
    const body = JSON.parse(String(init?.body ?? "{}")) as { message?: { token?: string } };
    fcmCalls.push({ url, auth: headers.get("authorization"), body });
    const target = body.message?.token;
    if (target === unregisteredFcm) {
      return Response.json({
        error: {
          code: 404,
          status: "NOT_FOUND",
          message: "Requested entity was not found.",
          details: [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode: "UNREGISTERED" }],
        },
      }, { status: 404 });
    }
    if (target === invalidFcm) {
      return Response.json({
        error: {
          code: 400,
          status: "INVALID_ARGUMENT",
          message: "The registration token is not a valid FCM registration token",
          details: [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode: "INVALID_ARGUMENT" }],
        },
      }, { status: 400 });
    }
    if (target === transientFcm) {
      return Response.json({ error: { code: 500, status: "INTERNAL", message: "Backend error" } }, { status: 500 });
    }
    return Response.json({ name: "projects/friday-voice-tvomt/messages/msg-1" }, { status: 200 });
  }) as unknown as typeof fetch;

  const androidDevices = new MemoryDevices();
  const iosPushes: { device: DeviceRegistration; payload: PushPayload }[] = [];
  const fcmServer = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    ...gateway({
      ...config,
      quota: new MemoryQuota(),
      invites,
      owners: new Set(["owner@example.com"]),
      allowance: 2,
      devices: androidDevices,
      apnsSender: async (device, payload) => {
        iosPushes.push({ device, payload });
        return { ok: true, status: 200 };
      },
      fcmSender: createFcmSender("friday-voice-tvomt", {
        fetcher: fcmFetcher,
        headers: async () => ({ authorization: "Bearer metadata-token", "content-type": "application/json" }),
      }),
    }),
  });
  try {
    const token = await sign("push-user");
    const iosToken = "abcdef0123456789".repeat(4);
    expect((await post(fcmServer.url, "/v1/push/register", token, { token: iosToken, environment: "production", deviceId: "iphone-2" })).status).toBe(200);
    expect((await post(fcmServer.url, "/v1/push/register", token, { token: goodFcm, environment: "production", deviceId: "pixel-1", platform: "android" })).status).toBe(200);
    expect((await post(fcmServer.url, "/v1/push/register", token, { token: unregisteredFcm, environment: "production", deviceId: "pixel-old", platform: "android" })).status).toBe(200);
    expect((await post(fcmServer.url, "/v1/push/register", token, { token: invalidFcm, environment: "sandbox", deviceId: "pixel-bad", platform: "android" })).status).toBe(200);
    expect((await post(fcmServer.url, "/v1/push/register", token, { token: transientFcm, environment: "production", deviceId: "pixel-retry", platform: "android" })).status).toBe(200);

    const first = await post(fcmServer.url, "/v1/push/send", token, {
      title: "Heads up", body: "Meeting in 5m", kind: "friday_headsup", eventId: "evt-android-1",
    });
    expect(first.status).toBe(200);
    expect(await first.json()).toEqual({ sent: 2, failed: 3, removed: 2, configured: true });
    expect(iosPushes).toHaveLength(1);
    expect(fcmCalls).toHaveLength(4);
    const goodCall = fcmCalls.find((call) => (call.body as { message?: { token?: string } }).message?.token === goodFcm);
    expect(goodCall).toEqual({
      url: "https://fcm.googleapis.com/v1/projects/friday-voice-tvomt/messages:send",
      auth: "Bearer metadata-token",
      body: {
        message: {
          token: goodFcm,
          notification: { title: "Heads up", body: "Meeting in 5m" },
          android: { priority: "HIGH", notification: { channel_id: "friday-heads-up", sound: "default" } },
          data: { eventId: "evt-android-1", kind: "friday_headsup" },
        },
      },
    });

    const second = await post(fcmServer.url, "/v1/push/send", token, { title: "Retry", body: "Still here" });
    expect(await second.json()).toEqual({ sent: 2, failed: 1, removed: 0, configured: true });

    const del = await fetch(new URL("/v1/push/register", fcmServer.url), {
      method: "DELETE",
      headers: { Authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ token: goodFcm, platform: "android" }),
    });
    expect(del.status).toBe(200);
    const third = await post(fcmServer.url, "/v1/push/send", token, { title: "After delete", body: "Only iOS + retry left" });
    expect(await third.json()).toEqual({ sent: 1, failed: 1, removed: 0, configured: true });
  } finally {
    fcmServer.stop(true);
  }
});

test("plans default to free, answer 409 coming_soon without billing while recording interest, and reject unauthenticated callers", async () => {
  const getPlan = (token?: string) => fetch(new URL("/v1/plan", keyed.url), {
    headers: token ? { Authorization: `Bearer ${token}` } : {},
  });
  expect((await getPlan()).status).toBe(401);
  expect((await post(keyed.url, "/v1/plan", undefined, { plan: "free" })).status).toBe(401);
  expect((await post(keyed.url, "/v1/admin/plan", undefined, { uid: "plan-user", plan: "plus" })).status).toBe(401);
  expect((await getPlan(await sign("stranger"))).status).toBe(200);
  expect((await getPlan(await sign("plan-user", projectId, 3600, true, false))).status).toBe(403);

  const token = await sign("plan-user");
  const initial = await getPlan(token);
  expect(initial.status).toBe(200);
  const coding = { coding: { budget: 6000, used: 0, resets: nextWeek() } };
  expect(await initial.json()).toEqual({ plan: "free", budget: 1000, used: 0, purchasable: false, ...coding });

  for (const bad of [{}, { plan: "enterprise" }, { plan: 42 }]) {
    expect((await post(keyed.url, "/v1/plan", token, bad)).status).toBe(400);
  }

  for (const paid of ["plus", "ultra"] as const) {
    const reply = await post(keyed.url, "/v1/plan", token, { plan: paid, uid: "alice", budget: 999_999 });
    expect(reply.status).toBe(409);
    expect(await reply.json()).toEqual({ status: "coming_soon", plan: paid });
    expect(await quota.account("plan-user")).toMatchObject({ plan: "free", planInterest: paid });
    expect(await (await getPlan(token)).json()).toEqual({ plan: "free", budget: 1000, used: 0, purchasable: false, ...coding });
  }
  expect((await quota.account("alice")).planInterest).toBeUndefined();

  const freeSet = await post(keyed.url, "/v1/plan", token, { plan: "free" });
  expect(freeSet.status).toBe(200);
  expect(await freeSet.json()).toEqual({ plan: "free", budget: 1000, used: 0, purchasable: false });
  expect((await quota.account("plan-user")).plan).toBe("free");

  expect(planBudgets(3_000_000)).toEqual({ free: 3_000_000, plus: 3_000_000, ultra: 15_000_000 });
  expect(planBudgets(10_000_000, codingBudgetRatios)).toEqual({ free: 10_000_000, plus: 50_000_000, ultra: 250_000_000 });
});

test("admin grant sets paid plans and per-plan daily budgets are enforced without allowing quota bypass", async () => {
  const freeToken = await sign("free-budget-user");
  const proToken = await sign("pro-budget-user");
  const ownerToken = await sign("owner");
  const getPlan = (token: string) => fetch(new URL("/v1/plan", keyed.url), {
    headers: { Authorization: `Bearer ${token}` },
  });
  const coding = { coding: { budget: 6000, used: 0, resets: nextWeek() } };
  const ultraCoding = { coding: { budget: 150_000, used: 0, resets: nextWeek() } };

  expect((await post(keyed.url, "/v1/admin/plan", proToken, { uid: "pro-budget-user", plan: "ultra" })).status).toBe(403);
  expect((await quota.account("pro-budget-user")).plan).toBe("free");

  for (const bad of [{}, { uid: "", plan: "ultra" }, { uid: "has space", plan: "ultra" }, { uid: "pro-budget-user", plan: "pro" }]) {
    expect((await post(keyed.url, "/v1/admin/plan", ownerToken, bad)).status).toBe(400);
  }

  const granted = await post(keyed.url, "/v1/admin/plan", ownerToken, { uid: "pro-budget-user", plan: "ultra" });
  expect(granted.status).toBe(200);
  expect(await granted.json()).toEqual({ uid: "pro-budget-user", plan: "ultra", budget: 5000 });
  expect(await (await getPlan(proToken)).json()).toEqual({ plan: "ultra", budget: 5000, used: 0, purchasable: false, ...ultraCoding });

  const prompt = { model: "gemini-3.8-flash", body: { contents: ["test prompt"] } };
  expect((await post(keyed.url, generate, freeToken, prompt)).status).toBe(200);
  expect((await post(keyed.url, generate, proToken, prompt)).status).toBe(200);
  expect(await quota.spent("free-budget-user")).toBe(1125);
  expect(await quota.spent("pro-budget-user")).toBe(1125);

  expect((await post(keyed.url, generate, freeToken, prompt)).status).toBe(429);
  expect((await post(keyed.url, generate, proToken, prompt)).status).toBe(200);
  expect(await quota.spent("pro-budget-user")).toBe(2250);
  expect(await (await getPlan(proToken)).json()).toEqual({ plan: "ultra", budget: 5000, used: 2250, purchasable: false, ...ultraCoding });

  expect((await post(keyed.url, "/v1/plan", freeToken, { plan: "free" })).status).toBe(200);
  expect((await post(keyed.url, generate, freeToken, prompt)).status).toBe(429);

  expect((await post(keyed.url, "/v1/plan", proToken, { plan: "free" })).status).toBe(200);
  expect(await (await getPlan(proToken)).json()).toEqual({ plan: "free", budget: 1000, used: 2250, purchasable: false, ...coding });
  expect((await post(keyed.url, generate, proToken, prompt)).status).toBe(429);

  expect((await post(keyed.url, "/v1/admin/plan", ownerToken, { uid: "live-pro-user", plan: "ultra" })).status).toBe(200);
  const livePro = await sign("live-pro-user");
  const url = new URL(live, keyed.url);
  url.protocol = "ws:";
  const BunWebSocket = WebSocket as unknown as new (url: string, options: Bun.WebSocketOptions) => WebSocket;
  const socket = new BunWebSocket(url.href, { headers: { Authorization: `Bearer ${livePro}` } });
  let turns = 0;
  await new Promise<void>((resolve, reject) => {
    socket.onclose = (event) => {
      if (turns < 2) reject(new Error(`closed early with ${event.code}: ${event.reason}`));
    };
    socket.onmessage = (event) => {
      const message = JSON.parse(String(event.data));
      if (message.setupComplete) socket.send(JSON.stringify({ realtimeInput: { text: "hi" } }));
      if (message.usageMetadata) {
        turns++;
        if (turns === 1) socket.send(JSON.stringify({ realtimeInput: { text: "second turn" } }));
        else resolve();
      }
    };
    socket.onopen = () => socket.send(JSON.stringify({ setup: { model: "models/other" } }));
  });
  socket.close();
  expect(turns).toBe(2);
  expect(await quota.spent("live-pro-user")).toBe(3180);
  expect((await liveRequest(keyed.url, livePro)).status).toBe(426);
});

test("discovery attribution validates channels and detail cap, enforces first-write-wins, and rejects unauthenticated callers", async () => {
  const path = "/v1/account/discovery";
  expect((await post(keyed.url, path, undefined, { channel: "youtube" })).status).toBe(401);
  expect((await post(keyed.url, path, await sign("stranger"), { channel: "youtube" })).status).toBe(403);

  const token = await sign("discovery-user");
  for (const bad of [
    {},
    { channel: "" },
    { channel: "facebook" },
    { channel: "YouTube" },
    { channel: 123 },
    { channel: "other", detail: 42 },
    { channel: "other", detail: "x".repeat(201) },
  ]) {
    expect((await post(keyed.url, path, token, bad)).status).toBe(400);
  }
  expect((await quota.account("discovery-user")).discovery).toBeUndefined();

  const detail = "  saw the onboarding demo  ";
  const first = await post(keyed.url, path, token, { channel: "youtube", detail, uid: "other-discovery-user", plan: "max" });
  expect(first.status).toBe(200);
  expect(await first.json()).toEqual({ ok: true, stored: true });
  expect((await quota.account("discovery-user")).discovery).toMatchObject({ channel: "youtube", detail: "saw the onboarding demo" });
  expect((await quota.account("discovery-user")).plan).toBe("free");
  expect((await quota.account("other-discovery-user")).discovery).toBeUndefined();

  const second = await post(keyed.url, path, token, { channel: "friend", detail: "overwrite attempt" });
  expect(second.status).toBe(200);
  expect(await second.json()).toEqual({ ok: true, stored: false });
  expect((await quota.account("discovery-user")).discovery).toMatchObject({ channel: "youtube", detail: "saw the onboarding demo" });

  const channels = [
    "instagramAd", "instagram", "youtubeAd", "youtube", "tiktok",
    "xAd", "x", "linkedin", "reddit", "chatgpt", "claude", "google", "friend", "other",
  ];
  for (const channel of channels) {
    const uid = `chan-${channel}`;
    invites.approvals.add(`${uid.toLowerCase()}@example.com`);
    const reply = await post(keyed.url, path, await sign(uid), { channel, detail: "a".repeat(200) });
    expect(reply.status).toBe(200);
    expect(await reply.json()).toEqual({ ok: true, stored: true });
    expect((await quota.account(uid)).discovery).toMatchObject({ channel, detail: "a".repeat(200) });
  }
});

test("texting Friday: a signed-in user gets a one-time code, only the relay claims it, and relay calls are charged to that user", async () => {
  invites.approvals.add("text-user@example.com");
  const textQuota = new MemoryQuota();
  const texting = Bun.serve({ hostname: "127.0.0.1", port: 0, ...gateway({ ...config, quota: textQuota, invites, owners: new Set(),
    allowance: 2, apiKey: "test-value", imessage: { secret: "relay-secret", address: "friday@example.com" } }) });
  const token = await sign("text-user");
  expect((await post(unkeyed.url, "/v1/imessage/link", token, {})).status).toBe(503);
  expect((await post(texting.url, "/v1/imessage/link", undefined, {})).status).toBe(401);
  expect((await post(texting.url, "/v1/imessage/link", await sign("stranger"), {})).status).toBe(403);
  expect((await post(texting.url, "/v1/imessage/link", token, { context: "bad token with spaces" })).status).toBe(400);
  const linked = await (await post(texting.url, "/v1/imessage/link", token, { context: "fri_abc" })).json();
  expect(linked.address).toBe("friday@example.com");
  expect(linked.code).toMatch(/^[A-HJ-NP-Z2-9]{6}$/);
  expect((await post(texting.url, "/v1/imessage/claim", token, { code: linked.code })).status).toBe(401);
  expect((await post(texting.url, "/v1/imessage/claim", "wrong", { code: linked.code })).status).toBe(401);
  const claimed = await post(texting.url, "/v1/imessage/claim", "relay-secret", { code: linked.code.toLowerCase() });
  expect(await claimed.json()).toEqual({ uid: "text-user", email: "text-user@example.com", context: "fri_abc" });
  expect((await post(texting.url, "/v1/imessage/claim", "relay-secret", { code: linked.code })).status).toBe(404);
  const body = { contents: ["test prompt"] };
  const call = { uid: "text-user", email: "text-user@example.com", model: "gemini-3.8-flash", body };
  expect((await post(texting.url, "/v1/imessage/generate", token, call)).status).toBe(401);
  expect((await post(texting.url, "/v1/imessage/generate", "relay-secret", { ...call, model: "gemini-live-1" })).status).toBe(400);
  expect((await post(texting.url, "/v1/imessage/generate", "relay-secret", { ...call, email: "stranger@example.com" })).status).toBe(403);
  const reply = await post(texting.url, "/v1/imessage/generate", "relay-secret", call);
  expect((await reply.json()).candidates).toEqual([{ content: { parts: [{ text: "answer" }] } }]);
  expect(await textQuota.spent("text-user")).toBe(1125);
  expect((await post(texting.url, "/v1/imessage/generate", "relay-secret", call)).status).toBe(429);
  texting.stop(true);
});

test("FirestoreQuota caches spent and account reads, updates spent on charge, invalidates account on setPlan, and refreshes after TTL", async () => {
  let clock = 1_000;
  let reads = 0;
  let commits = 0;
  let storedSpent = 500;
  let storedPlan = "free";
  const fetcher = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    if (init?.method === "POST" && url.endsWith(":commit")) {
      commits++;
      const parsed = JSON.parse(String(init.body)) as { writes: Array<{ update?: { fields?: { plan?: { stringValue?: string } } }; updateTransforms?: Array<{ increment?: { integerValue?: string } }> }> };
      const write = parsed.writes[0];
      const inc = Number(write?.updateTransforms?.[0]?.increment?.integerValue ?? 0);
      if (inc) storedSpent += inc;
      const nextPlan = write?.update?.fields?.plan?.stringValue;
      if (nextPlan) storedPlan = nextPlan;
      return Response.json({});
    }
    reads++;
    if (url.endsWith("-account")) {
      return Response.json({ fields: { plan: { stringValue: storedPlan } } });
    }
    return Response.json({ fields: { spent: { integerValue: String(storedSpent) } } });
  }) as typeof fetch;

  const cached = new FirestoreQuota("proj", {
    cacheTtlMs: 60_000,
    now: () => clock,
    fetcher,
    headers: async () => ({ authorization: "Bearer test", "content-type": "application/json" }),
  });

  expect(await cached.spent("u1")).toBe(500);
  expect((await cached.account("u1")).plan).toBe("free");
  expect(reads).toBe(2);

  // Repeated lookups within TTL hit cache without calling Firestore.
  expect(await cached.spent("u1")).toBe(500);
  expect((await cached.account("u1")).plan).toBe("free");
  expect(reads).toBe(2);

  // charge() updates cached spent in place.
  await cached.charge("u1", 250);
  expect(commits).toBe(1);
  expect(await cached.spent("u1")).toBe(750);
  expect(reads).toBe(2);

  // setPlan() invalidates cached account so the next read sees the new plan.
  await cached.setPlan("u1", "ultra");
  expect(commits).toBe(2);
  expect((await cached.account("u1")).plan).toBe("ultra");
  expect(reads).toBe(3);

  // Expiry refreshes from Firestore.
  storedSpent = 900;
  clock += 60_001;
  expect(await cached.spent("u1")).toBe(900);
  expect(reads).toBe(4);
});

test("Stripe billing: checkout with a free month, signed webhooks set the plan and let a waitlisted buyer in, subscribers get the portal", async () => {
  const webhookSecret = "whsec_test";
  const forms: Record<string, URLSearchParams> = {};
  let subscription = { id: "sub_1", customer: "cus_1", status: "trialing", metadata: { uid: "buyer" },
    items: { data: [{ price: { lookup_key: "friday_plus_monthly" } }] } };
  const stripe = Bun.serve({ hostname: "127.0.0.1", port: 0, async fetch(request) {
    const url = new URL(request.url);
    if (request.headers.get("authorization") !== "Bearer sk_test") return Response.json({}, { status: 401 });
    if (url.pathname === "/v1/prices") return Response.json({ data: [{ id: "price_other", lookup_key: "other" }, { id: `price_${url.searchParams.get("lookup_keys[]")}`, lookup_key: url.searchParams.get("lookup_keys[]") }] });
    if (url.pathname === "/v1/subscriptions/sub_1") return Response.json(subscription);
    forms[url.pathname] = new URLSearchParams(await request.text());
    return Response.json({ url: `https://stripe.test${url.pathname}` });
  } });
  const billingQuota = new MemoryQuota();
  const billed = Bun.serve({ hostname: "127.0.0.1", port: 0, ...gateway({ ...config, quota: billingQuota, invites: new MemoryInvites(),
    owners: new Set(), allowance: 0, apiKey: "test-value",
    billing: stripeBilling({ secretKey: "sk_test", webhookSecret, tax: false, api: stripe.url.origin }) }) });
  const hook = (type: string, object: unknown, secret = webhookSecret) => {
    const body = JSON.stringify({ type, data: { object } });
    const time = Math.floor(Date.now() / 1000);
    const v1 = createHmac("sha256", secret).update(`${time}.${body}`).digest("hex");
    return fetch(new URL("/v1/billing/webhook", billed.url), { method: "POST", headers: { "stripe-signature": `t=${time},v1=${v1}` }, body });
  };
  const prompt = { model: "gemini-3.8-flash", body: { contents: ["test prompt"] } };
  try {
    const token = await sign("buyer");
    const plan = () => fetch(new URL("/v1/plan", billed.url), { headers: { Authorization: `Bearer ${token}` } }).then((reply) => reply.json());
    expect((await post(billed.url, generate, token, prompt)).status).toBe(403);
    expect(await plan()).toMatchObject({ plan: "free", purchasable: true, trial: true, prices: { plus: 20, ultra: 100 } });

    expect(await (await post(billed.url, "/v1/plan", token, { plan: "plus" })).json()).toEqual({ url: "https://stripe.test/v1/checkout/sessions" });
    const first = forms["/v1/checkout/sessions"]!;
    expect(first.get("line_items[0][price]")).toBe("price_friday_plus_monthly");
    expect(first.get("subscription_data[trial_period_days]")).toBe("30");
    expect(first.get("subscription_data[metadata][uid]")).toBe("buyer");
    expect(first.get("customer_email")).toBe("buyer@example.com");

    const completed = { mode: "subscription", customer: "cus_1", metadata: { uid: "buyer", email: "buyer@example.com" } };
    expect((await hook("checkout.session.completed", completed, "whsec_wrong")).status).toBe(400);
    expect(await billingQuota.account("buyer")).toEqual({ plan: "free" });
    expect((await hook("checkout.session.completed", completed)).status).toBe(200);
    expect((await hook("customer.subscription.created", { id: "sub_1", status: "incomplete" })).status).toBe(200);
    expect(await billingQuota.account("buyer")).toEqual({ plan: "plus", customer: "cus_1" });
    expect((await post(billed.url, generate, token, prompt)).status).toBe(200);

    expect(await (await post(billed.url, "/v1/plan", token, { plan: "ultra" })).json()).toEqual({ url: "https://stripe.test/v1/billing_portal/sessions" });
    expect(forms["/v1/billing_portal/sessions"]!.get("customer")).toBe("cus_1");

    subscription = { ...subscription, status: "canceled" };
    expect((await hook("customer.subscription.deleted", { id: "sub_1" })).status).toBe(200);
    expect(await plan()).toMatchObject({ plan: "free", trial: false });
    await post(billed.url, "/v1/plan", token, { plan: "plus" });
    expect(forms["/v1/checkout/sessions"]!.get("customer")).toBe("cus_1");
    expect(forms["/v1/checkout/sessions"]!.has("subscription_data[trial_period_days]")).toBe(false);
  } finally {
    billed.stop(true);
    stripe.stop(true);
  }
});
