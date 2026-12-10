import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
import http2 from "node:http2";
import { googleHeaders } from "./quota";

export type PushPlatform = "ios" | "android";

export type DeviceRegistration = {
  readonly token: string;
  readonly environment: "production" | "sandbox";
  readonly deviceId: string;
  readonly platform: PushPlatform;
  readonly updatedAt: number;
};

export interface DeviceStore {
  list(userHash: string): Promise<DeviceRegistration[]>;
  upsert(userHash: string, reg: DeviceRegistration): Promise<void>;
  remove(userHash: string, token: string): Promise<void>;
}

export type PushPayload = {
  readonly title: string;
  readonly body: string;
  readonly eventId?: string;
  readonly kind?: string;
  readonly agent?: string;
  readonly sessionId?: string;
};

export type ApnsConfig = {
  readonly keyId: string;
  readonly teamId: string;
  readonly keyP8: string;
  readonly bundleId: string;
};

export type PushSendResult = {
  readonly ok: boolean;
  readonly status: number;
  readonly invalidToken?: boolean;
  readonly reason?: string;
};
export type ApnsSendResult = PushSendResult;

export type PushSender = (device: DeviceRegistration, payload: PushPayload) => Promise<PushSendResult>;
export type ApnsSender = PushSender;
export type PushSenders = {
  readonly ios?: PushSender;
  readonly android?: PushSender;
};
export type PushSummary = { readonly sent: number; readonly failed: number; readonly removed: number; readonly configured: boolean };

const firestore = "https://firestore.googleapis.com/v1";
const sha256 = (value: string) => new Bun.CryptoHasher("sha256").update(value).digest("hex");
export const hashUser = (uid: string) => sha256(uid);

export class MemoryDevices implements DeviceStore {
  private readonly byUser = new Map<string, Map<string, DeviceRegistration>>();

  async list(userHash: string): Promise<DeviceRegistration[]> {
    return [...(this.byUser.get(userHash)?.values() ?? [])];
  }

  async upsert(userHash: string, reg: DeviceRegistration): Promise<void> {
    let devices = this.byUser.get(userHash);
    if (!devices) {
      devices = new Map();
      this.byUser.set(userHash, devices);
    }
    devices.set(reg.token, reg);
  }

  async remove(userHash: string, token: string): Promise<void> {
    this.byUser.get(userHash)?.delete(token);
  }
}

type FirestoreFields = Record<string, { stringValue?: string; integerValue?: string }>;
type FirestoreDoc = { readonly fields?: FirestoreFields };

export class FirestoreDevices implements DeviceStore {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  private docName(userHash: string, token: string) {
    return `${this.database}/documents/fridayDevices/${userHash}-${sha256(token).slice(0, 16)}`;
  }

  private async commit(writes: readonly unknown[], message: string): Promise<void> {
    const response = await fetch(`${firestore}/${this.database}/documents:commit`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({ writes }),
    });
    if (!response.ok) throw new Error(message);
  }

  async list(userHash: string): Promise<DeviceRegistration[]> {
    const response = await fetch(`${firestore}/${this.database}/documents:runQuery`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: "fridayDevices" }],
          where: { fieldFilter: { field: { fieldPath: "userHash" }, op: "EQUAL", value: { stringValue: userHash } } },
        },
      }),
    });
    if (!response.ok) throw new Error("Device list failed");
    const rows = (await response.json()) as { document?: FirestoreDoc }[];
    const devices: DeviceRegistration[] = [];
    for (const row of rows) {
      const f = row.document?.fields;
      const token = f?.token?.stringValue;
      const environment = f?.environment?.stringValue;
      if (!token || (environment !== "production" && environment !== "sandbox")) continue;
      const rawPlatform = f?.platform?.stringValue;
      const platform: PushPlatform = rawPlatform === "android" ? "android" : "ios";
      devices.push({
        token,
        environment,
        deviceId: f?.deviceId?.stringValue ?? "",
        platform,
        updatedAt: Number(f?.updatedAt?.integerValue ?? 0),
      });
    }
    return devices;
  }

  async upsert(userHash: string, reg: DeviceRegistration): Promise<void> {
    await this.commit([{
      update: {
        name: this.docName(userHash, reg.token),
        fields: {
          userHash: { stringValue: userHash },
          token: { stringValue: reg.token },
          environment: { stringValue: reg.environment },
          deviceId: { stringValue: reg.deviceId },
          platform: { stringValue: reg.platform },
          updatedAt: { integerValue: String(Math.trunc(reg.updatedAt)) },
        },
      },
    }], "Device write failed");
  }

  async remove(userHash: string, token: string): Promise<void> {
    await this.commit([{ delete: this.docName(userHash, token) }], "Device delete failed");
  }
}

const b64url = (data: string | Buffer) => Buffer.from(data).toString("base64url");
const invalidReasons = new Set(["BadDeviceToken", "Unregistered"]);

export function readApnsConfig(env: Readonly<Record<string, string | undefined>>): ApnsConfig | undefined {
  const keyId = env.APNS_KEY_ID?.trim();
  const teamId = env.APNS_TEAM_ID?.trim();
  let keyP8 = env.APNS_KEY_P8?.trim();
  const keyPath = env.APNS_KEY_PATH?.trim();
  if (!keyP8 && keyPath) {
    try {
      keyP8 = readFileSync(keyPath, "utf8").trim();
    } catch (error) {
      if (error instanceof Error) return undefined;
      throw error;
    }
  }
  if (!keyId || !teamId || !keyP8) return undefined;
  return { keyId, teamId, keyP8: keyP8.replaceAll("\\n", "\n"), bundleId: env.APNS_BUNDLE_ID?.trim() || "com.kristianvastveit.friday" };
}

export function createApnsSender(config: ApnsConfig): ApnsSender {
  let cached: { readonly token: string; readonly expiresAt: number } | undefined;

  const jwt = () => {
    const nowSec = Math.floor(Date.now() / 1000);
    if (cached && cached.expiresAt > nowSec) return cached.token;
    const input = `${b64url(JSON.stringify({ alg: "ES256", kid: config.keyId }))}.${b64url(JSON.stringify({ iss: config.teamId, iat: nowSec }))}`;
    const signer = createSign("SHA256").update(input);
    signer.end();
    const token = `${input}.${b64url(signer.sign({ key: config.keyP8, dsaEncoding: "ieee-p1363" }))}`;
    cached = { token, expiresAt: nowSec + 3000 };
    return token;
  };

  return (device, payload) => new Promise<ApnsSendResult>((resolve) => {
    const authority = device.environment === "sandbox" ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
    const body = JSON.stringify({
      aps: { alert: { title: payload.title, body: payload.body }, sound: "default", ...(payload.kind ? { category: payload.kind } : {}) },
      ...(payload.eventId ? { eventId: payload.eventId } : {}),
      ...(payload.kind ? { kind: payload.kind } : {}),
      ...(payload.agent ? { agent: payload.agent } : {}),
      ...(payload.sessionId ? { sessionId: payload.sessionId } : {}),
    });

    let settled = false;
    const client = http2.connect(authority);
    const finish = (result: ApnsSendResult) => {
      if (settled) return;
      settled = true;
      client.close();
      resolve(result);
    };

    client.on("error", () => finish({ ok: false, status: 0, reason: "ConnectionError" }));
    const req = client.request({
      ":method": "POST",
      ":path": `/3/device/${device.token}`,
      authorization: `bearer ${jwt()}`,
      "apns-topic": config.bundleId,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    });
    req.setTimeout(10_000, () => {
      req.close();
      finish({ ok: false, status: 0, reason: "Timeout" });
    });

    let status = 0;
    const chunks: Buffer[] = [];
    req.on("response", (headers) => {
      const code = headers[":status"];
      status = typeof code === "number" ? code : Number(code ?? 0);
    });
    req.on("data", (chunk: Buffer | string) => chunks.push(typeof chunk === "string" ? Buffer.from(chunk) : chunk));
    req.on("error", () => finish({ ok: false, status, reason: "RequestError" }));
    req.on("end", () => {
      const ok = status >= 200 && status < 300;
      let reason: string | undefined;
      if (!ok && chunks.length > 0) {
        try {
          const parsed: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8"));
          if (typeof parsed === "object" && parsed !== null && "reason" in parsed && typeof parsed.reason === "string") reason = parsed.reason;
        } catch (error) {
          if (error instanceof SyntaxError) reason = undefined;
          else throw error;
        }
      }
      const invalidToken = status === 410 || (reason !== undefined && invalidReasons.has(reason));
      finish({ ok, status, ...(invalidToken ? { invalidToken: true } : {}), ...(reason ? { reason } : {}) });
    });
    req.end(body);
  });
}

const fcmBase = "https://fcm.googleapis.com/v1";

type FcmErrorDetail = {
  readonly "@type"?: string;
  readonly errorCode?: string;
  readonly fieldViolations?: readonly { readonly field?: string }[];
};
type FcmErrorBody = {
  readonly error?: {
    readonly status?: string;
    readonly message?: string;
    readonly details?: readonly FcmErrorDetail[];
  };
};

function parseFcmError(body: unknown): { readonly invalidToken: boolean; readonly reason?: string } {
  if (typeof body !== "object" || body === null) return { invalidToken: false };
  const err = (body as FcmErrorBody).error;
  if (!err || typeof err !== "object") return { invalidToken: false };
  const details = Array.isArray(err.details) ? err.details : [];
  const fcmCode = details.find((d) => typeof d?.errorCode === "string")?.errorCode;
  const status = typeof err.status === "string" ? err.status : undefined;
  const reason = fcmCode ?? status;
  if (fcmCode === "UNREGISTERED" || status === "UNREGISTERED") {
    return { invalidToken: true, reason };
  }
  if (fcmCode === "INVALID_ARGUMENT" || status === "INVALID_ARGUMENT") {
    const violations = details.flatMap((d) => (Array.isArray(d?.fieldViolations) ? d.fieldViolations : []));
    const invalidToken = violations.length === 0 || violations.some((v) => v?.field === "message.token");
    return { invalidToken, reason };
  }
  return { invalidToken: false, ...(reason ? { reason } : {}) };
}

export function createFcmSender(
  project: string,
  options?: { readonly fetcher?: typeof fetch; readonly headers?: () => Promise<Record<string, string>> },
): PushSender {
  const fetcher = options?.fetcher ?? fetch;
  const headers = options?.headers ?? googleHeaders;
  const endpoint = `${fcmBase}/projects/${encodeURIComponent(project)}/messages:send`;

  return async (device, payload) => {
    const data: Record<string, string> = {};
    if (payload.eventId) data.eventId = payload.eventId;
    if (payload.kind) data.kind = payload.kind;
    if (payload.agent) data.agent = payload.agent;
    if (payload.sessionId) data.sessionId = payload.sessionId;

    const message = {
      token: device.token,
      notification: { title: payload.title, body: payload.body },
      android: {
        priority: "HIGH",
        notification: { channel_id: "friday-heads-up", sound: "default" },
      },
      ...(Object.keys(data).length > 0 ? { data } : {}),
    };

    try {
      const response = await fetcher(endpoint, {
        method: "POST",
        headers: await headers(),
        signal: AbortSignal.timeout(10_000),
        body: JSON.stringify({ message }),
      });
      if (response.ok) return { ok: true, status: response.status };
      let parsed: unknown;
      try {
        parsed = await response.json();
      } catch {
        parsed = undefined;
      }
      const { invalidToken, reason } = parseFcmError(parsed);
      return {
        ok: false,
        status: response.status,
        ...(invalidToken ? { invalidToken: true } : {}),
        ...(reason ? { reason } : {}),
      };
    } catch (error) {
      const reason = error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError")
        ? "Timeout"
        : "RequestError";
      return { ok: false, status: 0, reason };
    }
  };
}

export async function sendPushToUser(
  store: DeviceStore,
  senders: PushSenders,
  userHash: string,
  payload: PushPayload,
): Promise<PushSummary> {
  if (!senders.ios && !senders.android) return { sent: 0, failed: 0, removed: 0, configured: false };
  const devices = await store.list(userHash);
  let sent = 0;
  let failed = 0;
  let removed = 0;
  let attempted = 0;
  const results = await Promise.all(devices.map(async (device) => {
    const sender = device.platform === "android" ? senders.android : senders.ios;
    if (!sender) return null;
    attempted++;
    return { device, result: await sender(device, payload) };
  }));
  for (const entry of results) {
    if (!entry) continue;
    const { device, result } = entry;
    if (result.ok) {
      sent++;
    } else {
      failed++;
      if (result.invalidToken) {
        await store.remove(userHash, device.token);
        removed++;
      }
    }
  }
  return { sent, failed, removed, configured: devices.length === 0 || attempted > 0 };
}
