import type { Server, ServerWebSocket } from "bun";
import { agentsRelay, type AgentsRelay } from "./agentsRelay";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { codingBudgetRatios, FirestoreInvites, FirestoreQuota, isPlanKey, MemoryInvites, MemoryQuota, nextWeek, planBudgets } from "./quota";
import { planPrices, stripeBilling } from "./billing";
import type { Billing } from "./billing";
import type { Invites, Meter, PlanKey, Pot, Quota } from "./quota";
import { inviteMail, sendMail, signInLink, signInMail } from "./email";
import type { Mail } from "./email";
import { allowedURL, linkPreviews } from "./preview";
import type { Fetcher } from "./preview";
import { signInPage } from "./signin";
import type { FirebaseConfig } from "./signin";
import { createApnsSender, createFcmSender, FirestoreDevices, hashUser, MemoryDevices, readApnsConfig, sendPushToUser } from "./push";
import type { ApnsConfig, ApnsSender, DeviceStore, PushPayload, PushSender, PushSenders } from "./push";
import { CloudSessions, handleCloud } from "./cloud";
import type { BoxFactory } from "./cloud";
import { E2BBox } from "./provider";
import { imessageRoutes } from "./imessage";
import type { IMessageConfig } from "./imessage";
import { attestation, launcherToken, secret, serveSealed } from "./tee";
import type { Attest } from "./tee";

export const googleJWKS = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken%40system.gserviceaccount.com";
const gemini = "https://generativelanguage.googleapis.com";
const geminiLive = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
const liveModel = "gemini-live-1";
// Hydrogen, 3.8 Flash and 3.1 Flash Image stay for installed apps that still ask for them.
const generateModels = new Set(["gemini-4-neon", "gemini-helium", "gemini-3.5-flash-lite", "gemini-nano-banana-3",
  "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.1-flash-image"]);
const codingModels = new Set(["gemini-4-neon", "gemini-helium", "gemini-4-hydrogen"]);

type Rates = { readonly input: Readonly<Record<string, number>>; readonly output: Readonly<Record<string, number>>; readonly cached?: Readonly<Record<string, number>> };
// USD per 1M tokens, which is microdollars per token (ai.google.dev/gemini-api/docs/pricing, paid tier).
const prices: Readonly<Record<string, Rates>> = {
  [liveModel]: { input: { TEXT: 0.75, AUDIO: 3, IMAGE: 1, VIDEO: 1 }, output: { TEXT: 4.5, AUDIO: 12 }, cached: { TEXT: 0.0375, AUDIO: 0.15, IMAGE: 0.05, VIDEO: 0.05 } },
  "gemini-4-neon": { input: { TEXT: 3 }, output: { TEXT: 15 }, cached: { TEXT: 0.15 } },
  "gemini-helium": { input: { TEXT: 1.5 }, output: { TEXT: 7.5 }, cached: { TEXT: 0.075 } },
  "gemini-4-hydrogen": { input: { TEXT: 1.5 }, output: { TEXT: 7.5 }, cached: { TEXT: 0.075 } },
  "gemini-3.8-flash": { input: { TEXT: 0.75 }, output: { TEXT: 3.75 }, cached: { TEXT: 0.075 } },
  "gemini-3.5-flash-lite": { input: { TEXT: 0.3 }, output: { TEXT: 2.5 }, cached: { TEXT: 0.03 } },
  "gemini-nano-banana-3": { input: { TEXT: 1.5 }, output: { TEXT: 7.5, IMAGE: 30 } },
  "gemini-3.1-flash-image": { input: { TEXT: 0.5, IMAGE: 0.5 }, output: { TEXT: 3, IMAGE: 60 } },
};

export function cost(model: string, usage: unknown) {
  const rates = prices[model];
  if (!rates || !isObject(usage)) return 0;
  const tokens = (value: unknown) => typeof value === "number" && Number.isFinite(value) && value > 0 ? value : 0;
  const priced = (total: unknown, details: unknown, table: Readonly<Record<string, number>>) => {
    const text = table.TEXT ?? 0;
    let rest = tokens(total);
    let sum = 0;
    for (const item of Array.isArray(details) ? details : []) {
      if (!isObject(item)) continue;
      const count = Math.min(tokens(item.tokenCount), rest);
      rest -= count;
      sum += count * (table[String(item.modality)] ?? text);
    }
    return sum + rest * text;
  };
  const cached = Math.min(tokens(usage.cachedContentTokenCount), tokens(usage.promptTokenCount));
  const cacheSaving = rates.cached === undefined ? 0 :
    priced(cached, usage.cacheTokensDetails, rates.input) - priced(cached, usage.cacheTokensDetails, rates.cached);
  return Math.ceil(
    priced(usage.promptTokenCount, usage.promptTokensDetails, rates.input) - cacheSaving +
    priced(usage.toolUsePromptTokenCount, usage.toolUsePromptTokensDetails, rates.input) +
    priced(usage.candidatesTokenCount ?? usage.responseTokenCount,
      usage.candidatesTokensDetails ?? usage.responseTokensDetails, rates.output) +
    tokens(usage.thoughtsTokenCount) * (rates.output.TEXT ?? 0),
  );
}

export type Caller = { readonly uid: string; readonly email: string | null };

export function firebaseVerifier(project: string, jwksURL: URL) {
  const jwks = createRemoteJWKSet(jwksURL);
  return async (request: Request): Promise<Caller | null> => {
    const token = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "")?.[1];
    if (!token || !project) return null;
    try {
      const { payload, protectedHeader } = await jwtVerify(token, jwks, {
        algorithms: ["RS256"],
        issuer: `https://securetoken.google.com/${project}`,
        audience: project,
        requiredClaims: ["exp", "sub", "iat", "auth_time"],
      });
      const now = Math.floor(Date.now() / 1000);
      if (!protectedHeader.kid || payload.aud !== project ||
          !payload.sub || payload.sub.length > 128 ||
          typeof payload.iat !== "number" || payload.iat > now ||
          typeof payload.auth_time !== "number" || payload.auth_time > now) return null;
      const email = payload.email_verified === true && typeof payload.email === "string" &&
        payload.email.length <= 254 ? payload.email.toLowerCase() : null;
      return { uid: payload.sub, email };
    } catch {
      return null;
    }
  };
}

const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: { "cache-control": "no-store" } });
const fail = (message: string, status: number) => json({ error: { message } }, status);
function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
const parseJSON = (text: string): unknown => {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
};

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-allow-headers": "content-type",
  "access-control-max-age": "86400",
};
const site = "https://friday.vastveit.dev";
const fromSite = {
  "access-control-allow-origin": site,
  "access-control-allow-methods": "GET, POST, OPTIONS",
  "access-control-allow-headers": "authorization, content-type",
  "access-control-max-age": "86400",
  vary: "origin",
};
const sitePaths = new Set(["/v1/email-link", "/v1/access", "/v1/invites", "/v1/invites/send", "/v1/plan"]);
const signedInMethods = new Map<string, readonly string[]>([
  ["/v1/live", ["GET"]],
  ["/v1/agents/relay", ["GET"]],
  ["/v1/turns", ["POST"]],
  ["/v1/generate", ["POST"]],
  ["/v1/preview", ["GET"]],
  ["/v1/push/register", ["POST", "DELETE"]],
  ["/v1/push/send", ["POST"]],
  ["/v1/plan", ["GET", "POST"]],
  ["/v1/admin/plan", ["POST"]],
  ["/v1/account/discovery", ["POST"]],
  ["/v1/cloud", ["POST"]],
  ["/v1/access", ["POST"]],
  ["/v1/invites", ["POST"]],
  ["/v1/invites/send", ["POST"]],
  ["/v1/imessage/link", ["POST"]],
]);
const open = (response: Response, headers: Record<string, string> = cors) => {
  for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
  return response;
};
const origin = (request: Request) => {
  const url = new URL(request.url);
  if (url.hostname !== "localhost" && url.hostname !== "127.0.0.1") url.protocol = "https:";
  return url.origin;
};
const emailShape = /^[^\s@]{1,64}@[^\s@.]+(\.[^\s@.]+)+$/;
const stateShape = /^[a-f0-9]{64}$/;
const readJSON = async (request: Request): Promise<unknown> => {
  const text = await request.text();
  return text.length <= 2000 ? parseJSON(text) : null;
};
const spentOut = "You've used today's Friday Cloud usage. It resets at midnight UTC.";
// omo reads insufficient_quota / "usage limit reached" as a billing failure and moves to the user's fallback model.
const codingSpentOut = () =>
  `insufficient_quota: Friday Cloud's weekly coding budget is used up (Weekly usage limit reached). It resets on ${nextWeek()} UTC.`;
type Relay = { readonly uid: string; spent: number; readonly budget: number; upstream?: WebSocket; setup: boolean; readonly pending: string[] };
type Turn = { readonly uid: string; readonly events: string[]; done: boolean; expires: number; readonly waiting: Set<() => void> };
const turnLifetime = 5 * 60_000;
const turnPath = /^\/v1\/turns\/([0-9a-f-]{36})$/;
const callerOf = (request: Request) => request.headers.get("x-forwarded-for")?.split(",").at(-1)?.trim() || "local";
const githubShape = /^[A-Za-z0-9-]{1,39}$/;
const apnsTokenShape = /^[0-9a-fA-F]{32,256}$/;
const fcmTokenShape = /^[A-Za-z0-9:._-]{20,512}$/;
const uidShape = /^[\x21-\x7e]{1,128}$/;
const discoveryChannels = new Set([
  "instagramAd", "instagram", "youtubeAd", "youtube", "tiktok",
  "xAd", "x", "linkedin", "reddit", "chatgpt", "claude", "google", "friend", "other",
]);

type Gateway = {
  readonly firebase: FirebaseConfig;
  readonly jwksURL: URL;
  readonly quota: Quota;
  readonly invites: Invites;
  readonly owners: ReadonlySet<string>;
  readonly allowance: number;
  readonly limits: Readonly<Record<Meter, number>>;
  readonly budget: number;
  readonly budgets?: Readonly<Record<PlanKey, number>>;
  readonly codingBudget?: number;
  readonly codingBudgets?: Readonly<Record<PlanKey, number>>;
  readonly billing?: Billing;
  readonly apiKey?: string;
  readonly upstream?: typeof fetch;
  readonly web?: Fetcher;
  readonly liveURL?: string;
  readonly sealed?: { readonly base: string; readonly attest: Attest; readonly tls: () => string };
  readonly devices?: DeviceStore;
  readonly apns?: ApnsConfig;
  readonly apnsSender?: ApnsSender;
  readonly fcmProject?: string;
  readonly fcmSender?: PushSender;
  readonly boxFactory?: BoxFactory;
  readonly imessage?: IMessageConfig;
  readonly mail?: {
    link(email: string, continueUrl: string): Promise<string>;
    send(to: string, message: Mail, replyTo?: string): Promise<void>;
  };
};

export function gateway(config: Gateway) {
  const agents = agentsRelay();
  const verify = firebaseVerifier(config.firebase.projectId, config.jwksURL);
  const budgets = config.budgets ?? planBudgets(config.budget);
  const codingBudgets = config.codingBudgets ?? planBudgets(config.codingBudget ?? 10_000_000, codingBudgetRatios);
  const billing = config.billing;
  const accountPage = `${site}/account`;
  const upstream = config.upstream ?? fetch;
  const previews = linkPreviews(config.web ?? fetch);
  const devices = config.devices ?? new MemoryDevices();
  const pushSenders: PushSenders = {
    ios: config.apnsSender ?? (config.apns ? createApnsSender(config.apns) : undefined),
    android: config.fcmSender ?? (config.fcmProject ? createFcmSender(config.fcmProject) : undefined),
  };
  const attest = config.sealed && attestation(config.sealed.base, config.sealed.attest, config.sealed.tls);
  const handlePlan = async (request: Request, uid: string, email: string) => {
    if (request.method === "GET") {
      try {
        const [account, used, coding] = await Promise.all([
          config.quota.account(uid), config.quota.spent(uid), config.quota.spent(uid, "coding"),
        ]);
        return json({
          plan: account.plan, budget: budgets[account.plan], used, purchasable: !!billing,
          ...(billing ? { prices: planPrices, trial: !account.customer } : {}),
          coding: { budget: codingBudgets[account.plan], used: coding, resets: nextWeek() },
        });
      } catch {
        return fail("Quota store unavailable", 503);
      }
    }
    const input = await readJSON(request);
    if (!isObject(input) || !isPlanKey(input.plan)) {
      return fail("Expected {plan: free|plus|ultra}", 400);
    }
    try {
      const account = await config.quota.account(uid);
      if (billing && account.customer && account.plan !== "free") {
        return json({ url: await billing.portal(account.customer, accountPage) });
      }
      if (input.plan === "free") {
        await config.quota.setPlan(uid, "free", "self");
        const used = await config.quota.spent(uid);
        return json({ plan: "free", budget: budgets.free, used, purchasable: !!billing });
      }
      if (!billing) {
        await config.quota.recordPlanInterest(uid, input.plan);
        return json({ status: "coming_soon", plan: input.plan }, 409);
      }
      return json({ url: await billing.checkout({ uid, email, plan: input.plan, customer: account.customer, returnURL: accountPage }) });
    } catch (error) {
      console.error(`plan: ${error instanceof Error ? error.message : String(error)}`);
      return fail("Billing is unavailable right now", 503);
    }
  };
  const handleBillingWebhook = async (request: Request) => {
    if (!billing) return fail("Not found", 404);
    const event = billing.verify(await request.text(), request.headers.get("stripe-signature"));
    if (!event) return fail("Invalid Stripe signature", 400);
    try {
      if (event.kind === "checkout") {
        await config.quota.setCustomer(event.uid, event.customer);
        await config.invites.approve(event.email, "stripe");
      } else if (event.kind === "subscription") {
        const sub = await billing.subscription(event.id);
        if (sub) {
          await config.quota.setCustomer(sub.uid, sub.customer);
          await config.quota.setPlan(sub.uid, sub.plan, "stripe");
        }
      }
    } catch (error) {
      console.error(`billing: ${error instanceof Error ? error.message : String(error)}`);
      return fail("Billing update failed", 503);
    }
    return json({ received: true });
  };
  const handleAdminPlan = async (request: Request, adminEmail: string) => {
    if (!config.owners.has(adminEmail)) return fail("Admin access required", 403);
    const input = await readJSON(request);
    const uid = isObject(input) && typeof input.uid === "string" ? input.uid.trim() : "";
    if (!isObject(input) || !uidShape.test(uid) || !isPlanKey(input.plan)) {
      return fail("Expected {uid, plan: free|plus|ultra}", 400);
    }
    try {
      await config.quota.setPlan(uid, input.plan, adminEmail);
      return json({ uid, plan: input.plan, budget: budgets[input.plan] });
    } catch {
      return fail("Quota store unavailable", 503);
    }
  };
  const handleDiscovery = async (request: Request, uid: string) => {
    const input = await readJSON(request);
    if (!isObject(input) || typeof input.channel !== "string" || !discoveryChannels.has(input.channel)) {
      return fail("Expected {channel, detail?}", 400);
    }
    let detail: string | undefined;
    if (input.detail !== undefined && input.detail !== null) {
      if (typeof input.detail !== "string") return fail("Expected detail to be a string", 400);
      const trimmed = input.detail.trim();
      if (trimmed.length > 200) return fail("Detail must be 200 characters or fewer", 400);
      if (trimmed) detail = trimmed;
    }
    try {
      const stored = await config.quota.recordDiscovery(uid, detail ? { channel: input.channel, detail } : { channel: input.channel });
      return json({ ok: true, stored });
    } catch {
      return fail("Quota store unavailable", 503);
    }
  };
  const cloudSessions = config.boxFactory && new CloudSessions(
    config.boxFactory,
    async (uid, sessionId, summary) => {
      await sendPushToUser(devices, pushSenders, hashUser(uid), { title: "Your cloud task needs you", body: summary, kind: "cloud_question", sessionId });
    },
  );
  const optionalField = (input: Record<string, unknown>, key: string) => {
    const value = input[key];
    if (value === undefined) return "";
    if (typeof value !== "string" || value.length > 128) return null;
    return value;
  };
  const handlePush = async (request: Request, path: string, uid: string) => {
    const userHash = hashUser(uid);
    const input = await readJSON(request);
    if (!isObject(input)) return fail("Expected a JSON object", 400);
    if (path === "/v1/push/register" && request.method === "POST") {
      const token = typeof input.token === "string" ? input.token.trim() : "";
      const environment = input.environment === undefined ? "production" : input.environment;
      const deviceId = optionalField(input, "deviceId");
      const platform = input.platform === undefined ? "ios" : input.platform;
      const validPlatform = platform === "ios" || platform === "android";
      const validToken = platform === "android" ? fcmTokenShape.test(token) : apnsTokenShape.test(token);
      if (!validPlatform || !validToken || (environment !== "production" && environment !== "sandbox") || deviceId === null) {
        return fail("Expected {token, environment?, deviceId?, platform?: ios|android}", 400);
      }
      const normalizedToken = platform === "ios" ? token.toLowerCase() : token;
      try {
        await devices.upsert(userHash, { token: normalizedToken, environment, deviceId, platform, updatedAt: Date.now() });
      } catch (error) {
        if (error instanceof Error) return fail("Push store unavailable", 503);
        throw error;
      }
      return json({ ok: true });
    }
    if (path === "/v1/push/register" && request.method === "DELETE") {
      const token = typeof input.token === "string" ? input.token.trim() : "";
      const platform = input.platform;
      if (platform !== undefined && platform !== "ios" && platform !== "android") {
        return fail("Expected {token, platform?: ios|android}", 400);
      }
      let normalizedToken: string | null = null;
      if (platform === "ios") {
        if (apnsTokenShape.test(token)) normalizedToken = token.toLowerCase();
      } else if (platform === "android") {
        if (fcmTokenShape.test(token)) normalizedToken = token;
      } else if (apnsTokenShape.test(token)) {
        normalizedToken = token.toLowerCase();
      } else if (fcmTokenShape.test(token)) {
        normalizedToken = token;
      }
      if (!normalizedToken) return fail("Expected {token, platform?: ios|android}", 400);
      try {
        await devices.remove(userHash, normalizedToken);
      } catch (error) {
        if (error instanceof Error) return fail("Push store unavailable", 503);
        throw error;
      }
      return json({ ok: true });
    }
    const title = typeof input.title === "string" ? input.title.trim() : "";
    const body = typeof input.body === "string" ? input.body.trim() : "";
    const eventId = optionalField(input, "eventId");
    const kind = optionalField(input, "kind");
    const agent = optionalField(input, "agent");
    const sessionId = optionalField(input, "sessionId");
    if (!title || title.length > 200 || !body || body.length > 1000 ||
        eventId === null || kind === null || agent === null || sessionId === null) {
      return fail("Expected {title, body, eventId?, kind?, agent?, sessionId?}", 400);
    }
    const payload: PushPayload = {
      title,
      body,
      ...(eventId ? { eventId } : {}),
      ...(kind ? { kind } : {}),
      ...(agent ? { agent } : {}),
      ...(sessionId ? { sessionId } : {}),
    };
    try {
      return json(await sendPushToUser(devices, pushSenders, userHash, payload));
    } catch (error) {
      if (error instanceof Error) return fail("Push store unavailable", 503);
      throw error;
    }
  };
  const preview = async (url: URL, uid: string) => {
    const target = allowedURL(url.searchParams.get("url") ?? "");
    if (!target) return fail("Expected url: an https address on a public host", 400);
    const known = previews.cached(target.href);
    if (known) return json(known);
    try {
      if (!await config.quota.take(uid, "preview", config.limits.preview)) return fail("Too many link previews today", 429);
    } catch {
      return fail("Quota store unavailable", 503);
    }
    const found = await previews.resolve(target);
    return found ? json(found) : fail("Couldn't reach that link", 502);
  };
  const approvedUntil = new Map<string, number>();
  const allowed = async (email: string | null) => {
    if (!email) return false;
    if (config.owners.has(email) || (approvedUntil.get(email) ?? 0) > Date.now()) return true;
    if (!(await config.invites.lookup(email))?.approved) return false;
    approvedUntil.set(email, Date.now() + 5 * 60_000);
    return true;
  };
  const waitlisted = "Friday Cloud is invite-only and you're on the list. We'll email you when you're in.";
  const allowance = (email: string) => config.owners.has(email) ? null : config.allowance;
  const inviteList = async (email: string) => {
    const sent = await config.invites.sent(email);
    const statuses = await Promise.all(sent.map((invitee) => config.invites.lookup(invitee)));
    const limit = allowance(email);
    return json({
      left: limit === null ? null : Math.max(0, limit - sent.length),
      sent: sent.map((invitee, index) => ({ email: invitee, joined: statuses[index]?.joined ?? false })),
    });
  };
  const sendInvite = async (request: Request, inviter: string) => {
    const input = await readJSON(request);
    const invitee = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    if (invitee.length > 254 || !emailShape.test(invitee)) return fail("Expected an email address", 400);
    if (invitee === inviter || config.owners.has(invitee) || (await config.invites.lookup(invitee))?.approved) {
      return fail(`${invitee} already has Friday Cloud`, 409);
    }
    if (!config.mail) return fail("Email is not configured", 503);
    if (!await config.invites.grant(inviter, invitee, allowance(inviter))) return fail("You have no invites left", 403);
    try {
      await config.mail.send(invitee, inviteMail(invitee, inviter), inviter);
    } catch (error) {
      console.error(`invite: ${error instanceof Error ? error.message : String(error)}`);
      return fail("The invite is saved, but the email didn't go out. Ask them to sign in at friday.vastveit.dev.", 502);
    }
    return inviteList(inviter);
  };
  const send = (path: string, body: unknown) => upstream(`${gemini}/${path}`, {
    method: "POST",
    headers: { "x-goog-api-key": config.apiKey ?? "", "content-type": "application/json" },
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(100_000),
  });

  const emailLink = async (request: Request) => {
    const input = await readJSON(request);
    const email = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const state = isObject(input) && input.state !== undefined ? input.state : "";
    if (email.length > 254 || !emailShape.test(email) || typeof state !== "string" || (state !== "" && !stateShape.test(state))) {
      return fail("Expected an email address", 400);
    }
    if (!config.mail) return fail("Email sign-in is not configured", 503);
    try {
      if (!await config.quota.take(callerOf(request), "emailCaller", config.limits.emailCaller) ||
          !await config.quota.take(email, "email", config.limits.email)) {
        return fail("Too many sign-in emails today. Try again tomorrow.", 429);
      }
    } catch {
      return fail("Quota store unavailable", 503);
    }
    const page = new URL(!state && request.headers.get("origin") === site ? `${site}/account` : `${origin(request)}/signin`);
    try {
      const oob = new URL(await config.mail.link(email, page.href)).searchParams;
      for (const name of ["apiKey", "mode", "oobCode", "lang"]) {
        const value = oob.get(name);
        if (value) page.searchParams.set(name, value);
      }
      if (state) page.searchParams.set("state", state);
      await config.mail.send(email, signInMail(email, page.href));
    } catch (error) {
      console.error(`email-link: ${error instanceof Error ? error.message : String(error)}`);
      return fail("Couldn't send the sign-in email. Try again in a moment.", 502);
    }
    return json({ ok: true });
  };

  const invite = async (request: Request) => {
    const input = await readJSON(request);
    const email = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const github = isObject(input) && input.github !== undefined ? input.github : "";
    if (email.length > 254 || !emailShape.test(email) ||
        typeof github !== "string" || (github !== "" && !githubShape.test(github))) {
      return fail("Expected an email and an optional GitHub username", 400);
    }
    try {
      if (!await config.quota.take(callerOf(request), "invite", config.limits.invite)) {
        return fail("Too many invite requests today", 429);
      }
      await config.invites.add(github ? { email, github } : { email });
    } catch {
      return fail("Invite store unavailable", 503);
    }
    return json({ ok: true });
  };

  const charge = async (uid: string, microdollars: number, pot: Pot = "daily") => {
    if (microdollars <= 0) return;
    try {
      await config.quota.charge(uid, microdollars, pot);
    } catch (error) {
      console.error(`usage: ${error instanceof Error ? error.message : String(error)}`);
    }
  };
  const imessage = config.imessage && imessageRoutes(config.imessage, {
    allowed,
    models: generateModels,
    generate: async (uid, model, body) => {
      if (!config.apiKey) return fail("Gemini API key is not configured", 503);
      try {
        const [used, account] = await Promise.all([config.quota.spent(uid), config.quota.account(uid)]);
        if (used >= budgets[account.plan]) return fail(spentOut, 429);
      } catch {
        return fail("Quota store unavailable", 503);
      }
      try {
        const reply = await send(`v1beta/models/${model}:generateContent`, body);
        const result: unknown = await reply.json();
        if (isObject(result)) await charge(uid, cost(model, result.usageMetadata));
        return json(result, reply.status);
      } catch {
        return fail("Gemini request failed", 502);
      }
    },
  });
  const metered = (uid: string, model: string, body: ReadableStream<Uint8Array>, pot: Pot) => {
    const decoder = new TextDecoder();
    let buffer = "";
    let usage: unknown;
    const scan = (text: string) => {
      const lines = (buffer + text).split("\n");
      buffer = lines.pop() ?? "";
      for (const line of lines) {
        const chunk = line.startsWith("data:") ? parseJSON(line.slice(5)) : null;
        if (isObject(chunk) && chunk.usageMetadata) usage = chunk.usageMetadata;
      }
    };
    return body.pipeThrough(new TransformStream<Uint8Array, Uint8Array>({
      transform(chunk, controller) {
        controller.enqueue(chunk);
        scan(decoder.decode(chunk, { stream: true }));
      },
      async flush() {
        scan(decoder.decode() + "\n");
        await charge(uid, cost(model, usage), pot);
      },
    }));
  };

  const turns = new Map<string, Turn>();
  const pump = async (turn: Turn, body: ReadableStream<Uint8Array>) => {
    const decoder = new TextDecoder();
    let buffer = "";
    const wake = () => {
      for (const waiter of turn.waiting) waiter();
      turn.waiting.clear();
    };
    try {
      for await (const chunk of body) {
        const lines = (buffer + decoder.decode(chunk, { stream: true })).split("\n");
        buffer = lines.pop() ?? "";
        for (const line of lines) if (line.startsWith("data:")) turn.events.push(line.slice(5).trim());
        wake();
      }
      if (buffer.startsWith("data:")) turn.events.push(buffer.slice(5).trim());
    } catch {
      turn.events.push(JSON.stringify({ error: { message: "Gemini stream failed" } }));
    }
    turn.done = true;
    turn.expires = Date.now() + turnLifetime;
    wake();
  };
  const follow = (id: string, turn: Turn, after: number) => {
    const encoder = new TextEncoder();
    let next = after;
    let waiter: (() => void) | undefined;
    return new Response(new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(encoder.encode(`event: turn\ndata: ${JSON.stringify({ id })}\n\n`));
      },
      async pull(controller) {
        while (next >= turn.events.length && !turn.done) {
          await new Promise<void>((resolve) => {
            waiter = resolve;
            turn.waiting.add(resolve);
          });
        }
        if (next >= turn.events.length) return controller.close();
        controller.enqueue(encoder.encode(`id: ${next + 1}\ndata: ${turn.events[next]}\n\n`));
        next++;
      },
      cancel() {
        if (waiter) turn.waiting.delete(waiter);
      },
    }), { headers: { "content-type": "text/event-stream", "cache-control": "no-store" } });
  };

  const handle = async (request: Request, server: Server<Relay | AgentsRelay>): Promise<Response | undefined> => {
    const url = new URL(request.url);
    const path = url.pathname;
    if (request.method === "GET" && path === "/health") return json({ ok: true });
    if (request.method === "GET" && path === "/source") return Response.redirect("https://github.com/kristianvast/friday", 302);
    if (request.method === "GET" && path === "/signin") return signInPage(config.firebase, origin(request));
    if (request.method === "GET" && path === "/v1/attest") return attest ? attest(url) : fail("Not found", 404);
    if (request.method === "POST" && path === "/v1/email-link") return emailLink(request);
    if (path === "/v1/invite") {
      if (request.method === "OPTIONS") return open(new Response(null, { status: 204 }));
      if (request.method === "POST") return open(await invite(request));
    }
    if (imessage?.relayPaths.has(path)) return imessage.relay(request, path);
    if (request.method === "POST" && path === "/v1/billing/webhook") return handleBillingWebhook(request);
    const turnID = turnPath.exec(path)?.[1];
    const methods = turnID ? ["GET"] : signedInMethods.get(path);
    if (!methods?.includes(request.method)) return fail("Not found", 404);
    const caller = await verify(request);
    if (!caller) return fail("Invalid or missing Firebase ID token", 401);
    const email = caller.email;
    if (!email) return fail("Sign in with a verified email address", 403);
    let access: boolean;
    try {
      access = await allowed(email);
    } catch {
      return fail("Invite store unavailable", 503);
    }
    if (path === "/v1/access") {
      if (access) {
        if (!config.owners.has(email)) {
          try {
            const status = await config.invites.lookup(email);
            if (status && !status.joined) {
              await config.invites.joined(email);
              if (status.invited && (await config.quota.account(caller.uid)).plan === "free") {
                await config.quota.setPlan(caller.uid, "plus", "invite");
              }
            }
          } catch (error) {
            console.error(`access: ${error instanceof Error ? error.message : String(error)}`);
          }
        }
        return json({ email, access: "approved" });
      }
      try {
        if (await config.quota.take(caller.uid, "invite", config.limits.invite)) {
          await config.invites.add({ email });
        }
      } catch {
        return fail("Invite store unavailable", 503);
      }
      return json({ email, access: "waitlist" });
    }
    if (path === "/v1/plan") return handlePlan(request, caller.uid, email);
    if (!access) return fail(waitlisted, 403);
    if (path === "/v1/imessage/link") return imessage ? imessage.link(request, caller.uid, email) : fail("Texting Friday is not available", 503);
    if (path === "/v1/agents/relay") {
      const room = url.searchParams.get("mac");
      const role = url.searchParams.get("role");
      if (!room || !/^[a-f0-9]{32}$/.test(room) || (role !== "phone" && role !== "mac")) return fail("Invalid relay address", 400);
      try {
        if (!await config.quota.take(caller.uid, "relay", config.limits.relay ?? 600)) {
          return fail("Too many relay connections today", 429);
        }
      } catch {
        return fail("Quota store unavailable", 503);
      }
      return server.upgrade(request, { data: { kind: "agents", uid: caller.uid, room, role } })
        ? undefined : fail("Expected a WebSocket upgrade", 426);
    }
    if (path === "/v1/preview") return preview(url, caller.uid);
    if (path === "/v1/push/register" || path === "/v1/push/send") return handlePush(request, path, caller.uid);
    if (path === "/v1/admin/plan") return handleAdminPlan(request, email);
    if (path === "/v1/account/discovery") return handleDiscovery(request, caller.uid);
    if (path === "/v1/cloud") return cloudSessions ? handleCloud(request, caller.uid, cloudSessions) : fail("Cloud hand-off is not available yet", 503);
    if (path === "/v1/invites" || path === "/v1/invites/send") {
      try {
        return path === "/v1/invites" ? await inviteList(email) : await sendInvite(request, email);
      } catch {
        return fail("Invite store unavailable", 503);
      }
    }
    const uid = caller.uid;
    if (!config.apiKey) return fail("Gemini API key is not configured", 503);
    if (turnID) {
      const turn = turns.get(turnID);
      const after = Number(url.searchParams.get("after") ?? 0);
      if (!turn || turn.uid !== uid || turn.expires <= Date.now()) return fail("That reply is no longer available", 404);
      if (!Number.isSafeInteger(after) || after < 0 || after > turn.events.length) return fail("Expected after: the last event id received", 400);
      return follow(turnID, turn, after);
    }

    let generation: { model: string; body: Record<string, unknown>; stream: boolean; pot: Pot } | undefined;
    if (path !== "/v1/live") {
      const input: unknown = await request.json().catch(() => null);
      if (!isObject(input) || typeof input.model !== "string" || !generateModels.has(input.model) ||
          !isObject(input.body) || (input.stream !== undefined && typeof input.stream !== "boolean") ||
          (input.pot !== undefined && !(input.pot === "coding" && codingModels.has(input.model)))) {
        return fail("Expected an allowlisted model and a JSON body", 400);
      }
      generation = { model: input.model, body: input.body, stream: input.stream === true, pot: input.pot === "coding" ? "coding" : "daily" };
    }
    const coding = generation?.pot === "coding";
    let spent: number;
    let budget: number;
    try {
      const [used, account] = await Promise.all([config.quota.spent(uid, coding ? "coding" : "daily"), config.quota.account(uid)]);
      spent = used;
      budget = (coding ? codingBudgets : budgets)[account.plan];
    } catch {
      return fail("Quota store unavailable", 503);
    }
    if (spent >= budget) return fail(coding ? codingSpentOut() : spentOut, 429);
    if (!generation) {
      const relay: Relay = { uid, spent, budget, setup: false, pending: [] };
      return server.upgrade(request, { data: relay }) ? undefined : fail("Expected a WebSocket upgrade", 426);
    }
    try {
      if (path === "/v1/turns" || generation.stream) {
        const reply = await send(`v1beta/models/${generation.model}:streamGenerateContent?alt=sse`, generation.body);
        if (!reply.ok || !reply.body) return json(await reply.json(), reply.ok ? 502 : reply.status);
        const stream = metered(uid, generation.model, reply.body, generation.pot);
        if (path !== "/v1/turns") {
          return new Response(stream, {
            headers: { "content-type": "text/event-stream", "cache-control": "no-store" },
          });
        }
        const now = Date.now();
        for (const [id, turn] of turns) if (turn.expires <= now) turns.delete(id);
        const id = crypto.randomUUID();
        const turn: Turn = { uid, events: [], done: false, expires: Infinity, waiting: new Set() };
        turns.set(id, turn);
        void pump(turn, stream);
        return follow(id, turn, 0);
      }
      const reply = await send(`v1beta/models/${generation.model}:generateContent`, generation.body);
      const body: unknown = await reply.json();
      if (isObject(body)) await charge(uid, cost(generation.model, body.usageMetadata), generation.pot);
      return json(body, reply.status);
    } catch {
      return fail("Gemini request failed", 502);
    }
  };

  const decoder = new TextDecoder();
  const text = (message: string | ArrayBuffer | Uint8Array) => typeof message === "string" ? message : decoder.decode(message);
  const closable = (code: number) => [1005, 1006, 1015].includes(code) ? 1011 : code;
  const websocket = {
    maxPayloadLength: 32 * 1024 * 1024,
    idleTimeout: 960,
    open(client: ServerWebSocket<Relay | AgentsRelay>) {
      if ("kind" in client.data) return agents.open(client, client.data);
      const data = client.data;
      const upstream = new WebSocket(`${config.liveURL ?? geminiLive}?key=${encodeURIComponent(config.apiKey ?? "")}`);
      upstream.binaryType = "arraybuffer";
      client.data.upstream = upstream;
      upstream.onopen = () => {
        for (const message of data.pending.splice(0)) upstream.send(message);
      };
      upstream.onmessage = (event: MessageEvent<string | ArrayBuffer>) => {
        const message = text(event.data);
        client.send(message);
        if (!message.includes("\"usageMetadata\"")) return;
        const reply = parseJSON(message);
        const amount = isObject(reply) ? cost(liveModel, reply.usageMetadata) : 0;
        data.spent += amount;
        void charge(data.uid, amount);
        if (data.spent >= data.budget) client.close(1008, spentOut);
      };
      upstream.onclose = (event: CloseEvent) => client.close(closable(event.code), event.reason);
    },
    message(client: ServerWebSocket<Relay | AgentsRelay>, raw: string | Buffer) {
      if ("kind" in client.data) return agents.message(client, client.data, raw);
      let message = text(raw);
      if (!client.data.setup) {
        const first = parseJSON(message);
        if (!isObject(first) || !isObject(first.setup)) return client.close(1008, "Expected a setup message first");
        client.data.setup = true;
        message = JSON.stringify({ ...first, setup: { ...first.setup, model: `models/${liveModel}` } });
      }
      const upstream = client.data.upstream;
      if (upstream?.readyState === WebSocket.OPEN) upstream.send(message);
      else client.data.pending.push(message);
    },
    close(client: ServerWebSocket<Relay | AgentsRelay>) {
      if ("kind" in client.data) return agents.close(client, client.data);
      client.data.upstream?.close();
    },
  };

  return {
    websocket,
    async fetch(request: Request, server: Server<Relay | AgentsRelay>) {
      if (!sitePaths.has(new URL(request.url).pathname)) return handle(request, server);
      if (request.method === "OPTIONS") return open(new Response(null, { status: 204 }), fromSite);
      const response = await handle(request, server);
      return response && open(response, fromSite);
    },
  };
}

function limit(name: string, fallback: number) {
  const value = Number(process.env[name] ?? fallback);
  if (!Number.isSafeInteger(value) || value < 0) throw new Error(`Invalid ${name}`);
  return value;
}

if (import.meta.main) {
  const env = process.env;
  const host = env.GATEWAY_HOST;
  const cloud = !!host;
  const projectId = env.FIREBASE_PROJECT_ID ?? "";
  const firestoreProject = env.FIRESTORE_PROJECT_ID ?? projectId;
  if (cloud && (!projectId || !firestoreProject || env.JWKS_URL)) {
    throw new Error("The sealed gateway requires project IDs and the Google JWKS");
  }
  if (host) {
    const secrets = { GEMINI_API_KEY: "friday-gemini-api-key", FIREBASE_API_KEY: "friday-firebase-web-api-key",
      RESEND_API_KEY: "friday-resend-api-key", APNS_KEY_P8: "friday-apns-key" };
    for (const [name, id] of Object.entries(secrets)) env[name] ??= await secret(projectId, id);
    try {
      env.STRIPE_SECRET_KEY ??= await secret(projectId, "friday-stripe-secret-key");
      env.STRIPE_WEBHOOK_SECRET ??= await secret(projectId, "friday-stripe-webhook-secret");
    } catch {
      console.log("Billing is off: no Stripe secrets");
    }
    try {
      env.IMESSAGE_RELAY_SECRET ??= await secret(projectId, "friday-imessage-relay-secret");
      env.IMESSAGE_ADDRESS ??= await secret(projectId, "friday-imessage-address");
    } catch {
      console.log("Texting Friday is off: no iMessage relay secrets");
    }
  }
  const dailyUSD = Number(env.DAILY_BUDGET_USD ?? 3);
  if (!Number.isFinite(dailyUSD) || dailyUSD < 0) throw new Error("Invalid DAILY_BUDGET_USD");
  const budgetUSD = (name: string, fallback: number) => {
    const raw = env[name];
    const value = raw === undefined || raw === "" ? fallback : Number(raw);
    if (!Number.isFinite(value) || value < 0) throw new Error(`Invalid ${name}`);
    return value;
  };

  const tls = { hash: "" };
  const useFirestore = cloud || Boolean(env.FIRESTORE_PROJECT_ID);
  const handlers = gateway({
    firebase: { projectId, apiKey: env.FIREBASE_API_KEY ?? "", authDomain: env.FIREBASE_AUTH_DOMAIN ?? "" },
    jwksURL: new URL(env.JWKS_URL ?? googleJWKS),
    quota: useFirestore ? new FirestoreQuota(firestoreProject) : new MemoryQuota(),
    invites: useFirestore ? new FirestoreInvites(firestoreProject) : new MemoryInvites(),
    devices: useFirestore ? new FirestoreDevices(firestoreProject) : new MemoryDevices(),
    apns: readApnsConfig(env),
    fcmProject: useFirestore && projectId ? projectId : undefined,
    boxFactory: env.E2B_API_KEY
      ? (id: string) => new E2BBox(id, { apiKey: env.E2B_API_KEY!, template: env.E2B_TEMPLATE, bin: env.E2B_OMO_BIN, home: env.E2B_OMO_HOME })
      : undefined,
    allowance: limit("INVITES_PER_USER", 3),
    owners: new Set((env.OWNER_EMAILS ?? "").split(/[,;]/).map((email) => email.trim().toLowerCase()).filter(Boolean)),
    budget: Math.round(dailyUSD * 1_000_000),
    codingBudget: Math.round(budgetUSD("CODING_BUDGET_USD", 10) * 1_000_000),
    billing: env.STRIPE_SECRET_KEY?.trim() && env.STRIPE_WEBHOOK_SECRET?.trim()
      ? stripeBilling({ secretKey: env.STRIPE_SECRET_KEY.trim(), webhookSecret: env.STRIPE_WEBHOOK_SECRET.trim(), tax: true })
      : undefined,
    limits: {
      invite: limit("INVITES_PER_DAY", 5),
      email: limit("EMAILS_PER_ADDRESS_PER_DAY", 5),
      emailCaller: limit("EMAILS_PER_CALLER_PER_DAY", 20),
      preview: limit("PREVIEWS_PER_DAY", 300),
      relay: limit("RELAYS_PER_DAY", 600),
    },
    apiKey: env.GEMINI_API_KEY?.trim(),
    imessage: env.IMESSAGE_RELAY_SECRET?.trim() && env.IMESSAGE_ADDRESS?.trim()
      ? { secret: env.IMESSAGE_RELAY_SECRET.trim(), address: env.IMESSAGE_ADDRESS.trim() } : undefined,
    mail: env.RESEND_API_KEY ? {
      link: (email, continueUrl) => signInLink(projectId, email, continueUrl),
      send: (to, message, replyTo) => sendMail(env.RESEND_API_KEY!.trim(), to, message, replyTo),
    } : undefined,
    sealed: host ? { base: `https://${host}`, attest: launcherToken, tls: () => tls.hash } : undefined,
  });
  const limits = { idleTimeout: 120, maxRequestBodySize: 8 * 1024 * 1024 };
  if (host) {
    await serveSealed(host, handlers, tls, limits, { directory: env.ACME_DIRECTORY, email: env.ACME_EMAIL });
    console.log(`Friday gateway listening on ${host}`);
  } else {
    const server = Bun.serve({ hostname: env.HOST ?? "127.0.0.1", port: Number(env.PORT ?? 8080), ...limits, ...handlers });
    console.log(`Friday gateway listening on ${server.port}`);
  }
}
