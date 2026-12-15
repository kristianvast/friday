export type Meter = "invite" | "email" | "emailCaller" | "preview" | "relay";
export type PlanKey = "free" | "plus" | "ultra";
export type Pot = "daily" | "coding";
export type PaidPlanKey = Exclude<PlanKey, "free">;

export const planKeys: readonly PlanKey[] = ["free", "plus", "ultra"];
export const planBudgetRatios: Readonly<Record<PlanKey, number>> = { free: 1, plus: 1, ultra: 5 };
export const codingBudgetRatios: Readonly<Record<PlanKey, number>> = { free: 1, plus: 5, ultra: 25 };
const legacyPlans: Readonly<Record<string, PlanKey>> = { mini: "plus", pro: "plus", max: "ultra" };

export function isPlanKey(value: unknown): value is PlanKey {
  return typeof value === "string" && (planKeys as readonly string[]).includes(value);
}

export function isPaidPlanKey(value: unknown): value is PaidPlanKey {
  return isPlanKey(value) && value !== "free";
}

export function planBudgets(
  freeBudget: number,
  ratios: Readonly<Record<PlanKey, number>> = planBudgetRatios,
): Readonly<Record<PlanKey, number>> {
  return { free: freeBudget * ratios.free, plus: freeBudget * ratios.plus, ultra: freeBudget * ratios.ultra };
}

export type Discovery = {
  readonly channel: string;
  readonly detail?: string;
  readonly at?: string;
};

export type AccountState = {
  readonly plan: PlanKey;
  readonly planInterest?: PaidPlanKey;
  readonly discovery?: Discovery;
  readonly customer?: string;
};

export interface Quota {
  take(uid: string, meter: Meter, limit: number): Promise<boolean>;
  spent(uid: string, pot?: Pot): Promise<number>;
  charge(uid: string, microdollars: number, pot?: Pot): Promise<void>;
  account(uid: string): Promise<AccountState>;
  setPlan(uid: string, plan: PlanKey, by?: string): Promise<void>;
  setCustomer(uid: string, customer: string): Promise<void>;
  recordPlanInterest(uid: string, plan: PaidPlanKey): Promise<void>;
  recordDiscovery(uid: string, discovery: { readonly channel: string; readonly detail?: string }): Promise<boolean>;
}

const utcDay = () => new Date().toISOString().slice(0, 10);
const utcWeek = () => {
  const now = new Date();
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - (now.getUTCDay() + 6) % 7)).toISOString().slice(0, 10);
};
export const nextWeek = () => new Date(Date.parse(utcWeek()) + 7 * 86_400_000).toISOString().slice(0, 10);
const expiry = (day: string) => new Date(Date.parse(day) + 2 * 86_400_000).toISOString();

type AccountRecord = {
  plan: PlanKey;
  planInterest?: PaidPlanKey;
  discovery?: Discovery;
  customer?: string;
};

export class MemoryQuota implements Quota {
  private day = "";
  private counts = new Map<string, number>();
  private accounts = new Map<string, AccountRecord>();
  private coding = new Map<string, number>();

  private today() {
    const day = utcDay();
    if (day !== this.day) {
      this.counts.clear();
      this.day = day;
    }
  }

  async take(uid: string, meter: Meter, limit: number) {
    this.today();
    const key = `${meter}:${uid}`;
    const used = this.counts.get(key) ?? 0;
    if (used >= limit) return false;
    this.counts.set(key, used + 1);
    return true;
  }

  async spent(uid: string, pot: Pot = "daily") {
    if (pot === "coding") return this.coding.get(`${utcWeek()}:${uid}`) ?? 0;
    this.today();
    return this.counts.get(`usage:${uid}`) ?? 0;
  }

  async charge(uid: string, microdollars: number, pot: Pot = "daily") {
    if (pot === "coding") {
      const key = `${utcWeek()}:${uid}`;
      this.coding.set(key, (this.coding.get(key) ?? 0) + microdollars);
      return;
    }
    this.today();
    this.counts.set(`usage:${uid}`, (this.counts.get(`usage:${uid}`) ?? 0) + microdollars);
  }

  async account(uid: string): Promise<AccountState> {
    const entry = this.accounts.get(uid);
    return {
      plan: entry?.plan ?? "free",
      ...(entry?.planInterest ? { planInterest: entry.planInterest } : {}),
      ...(entry?.discovery ? { discovery: entry.discovery } : {}),
      ...(entry?.customer ? { customer: entry.customer } : {}),
    };
  }

  async setPlan(uid: string, plan: PlanKey, _by?: string) {
    const entry = this.accounts.get(uid) ?? { plan: "free" };
    entry.plan = plan;
    this.accounts.set(uid, entry);
  }

  async setCustomer(uid: string, customer: string) {
    const entry = this.accounts.get(uid) ?? { plan: "free" };
    entry.customer = customer;
    this.accounts.set(uid, entry);
  }

  async recordPlanInterest(uid: string, plan: PaidPlanKey) {
    const entry = this.accounts.get(uid) ?? { plan: "free" };
    entry.planInterest = plan;
    this.accounts.set(uid, entry);
  }

  async recordDiscovery(uid: string, discovery: { readonly channel: string; readonly detail?: string }) {
    const entry = this.accounts.get(uid) ?? { plan: "free" };
    if (entry.discovery) return false;
    entry.discovery = {
      channel: discovery.channel,
      ...(discovery.detail ? { detail: discovery.detail } : {}),
      at: new Date().toISOString(),
    };
    this.accounts.set(uid, entry);
    return true;
  }
}

class QuotaUnavailable extends Error {}

const firestore = "https://firestore.googleapis.com/v1";
let token: { readonly value: string; readonly expiresAt: number } | undefined;

export async function googleHeaders() {
  if (!token || token.expiresAt < Date.now() + 60_000) {
    const response = await fetch(
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token",
      { headers: { "Metadata-Flavor": "Google" }, signal: AbortSignal.timeout(3000) },
    );
    if (!response.ok) throw new QuotaUnavailable("Metadata token unavailable");
    const body = await response.json();
    if (typeof body.access_token !== "string" || typeof body.expires_in !== "number") {
      throw new QuotaUnavailable("Invalid metadata response");
    }
    token = { value: body.access_token, expiresAt: Date.now() + body.expires_in * 1000 };
  }
  return { authorization: `Bearer ${token.value}`, "content-type": "application/json" };
}

const sha256 = (value: string) => new Bun.CryptoHasher("sha256").update(value).digest("hex");

export type Invite = { readonly email: string; readonly github?: string };

export type InviteStatus = { readonly approved: boolean; readonly joined: boolean; readonly invited?: boolean };

export interface Invites {
  add(invite: Invite): Promise<void>;
  lookup(email: string): Promise<InviteStatus | null>;
  approve(email: string, by: string): Promise<void>;
  joined(email: string): Promise<void>;
  sent(inviter: string): Promise<string[]>;
  grant(inviter: string, invitee: string, limit: number | null): Promise<boolean>;
}

export class MemoryInvites implements Invites {
  readonly entries = new Map<string, Invite>();
  readonly approvals = new Set<string>();
  readonly joins = new Set<string>();
  readonly sentBy = new Map<string, string[]>();
  readonly inviters = new Map<string, string>();

  async add(invite: Invite) {
    this.entries.set(invite.email, invite);
  }

  async lookup(email: string) {
    if (!this.approvals.has(email) && !this.entries.has(email)) return null;
    return { approved: this.approvals.has(email), joined: this.joins.has(email), invited: this.inviters.has(email) };
  }

  async approve(email: string, _by: string) {
    this.approvals.add(email);
  }

  async joined(email: string) {
    this.joins.add(email);
  }

  async sent(inviter: string) {
    return this.sentBy.get(inviter) ?? [];
  }

  async grant(inviter: string, invitee: string, limit: number | null) {
    const sent = this.sentBy.get(inviter) ?? [];
    if (!sent.includes(invitee)) {
      if (limit !== null && sent.length >= limit) return false;
      this.sentBy.set(inviter, [...sent, invitee]);
    }
    this.approvals.add(invitee);
    this.inviters.set(invitee, inviter);
    return true;
  }
}

type Fields = Record<string, { stringValue?: string; integerValue?: string; booleanValue?: boolean; timestampValue?: string;
  arrayValue?: { values?: { stringValue?: string }[] } }>;
type Doc = { fields?: Fields; updateTime?: string };
const contention = ["ABORTED", "ALREADY_EXISTS", "FAILED_PRECONDITION", "NOT_FOUND"];

async function readDoc(name: string, errorMessage: string, fetcher: typeof fetch = fetch, headers?: () => Promise<Record<string, string>>): Promise<Doc | null> {
  const read = await fetcher(`${firestore}/${name}`, { headers: await (headers ?? googleHeaders)(), signal: AbortSignal.timeout(5000) });
  if (read.status === 404) return null;
  if (!read.ok) throw new QuotaUnavailable(errorMessage);
  return await read.json() as Doc;
}

async function commitWrites(database: string, writes: unknown[], fetcher: typeof fetch = fetch, headers?: () => Promise<Record<string, string>>) {
  return fetcher(`${firestore}/${database}/documents:commit`, {
    method: "POST",
    headers: await (headers ?? googleHeaders)(),
    signal: AbortSignal.timeout(5000),
    body: JSON.stringify({ writes }),
  });
}

export class FirestoreInvites implements Invites {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  private name(collection: string, email: string) {
    return `${this.database}/documents/${collection}/${sha256(email)}`;
  }

  async lookup(email: string) {
    const doc = await readDoc(this.name("fridayInvites", email), "Invite read failed");
    if (doc?.fields?.email?.stringValue !== email) return null;
    return {
      approved: doc.fields.approved?.booleanValue === true,
      joined: !!doc.fields.joinedAt,
      invited: doc.fields.invitedBy?.stringValue?.includes("@") === true,
    };
  }

  async approve(email: string, by: string) {
    const write = await commitWrites(this.database, [{
      update: { name: this.name("fridayInvites", email), fields: {
        email: { stringValue: email },
        approved: { booleanValue: true },
        approvedAt: { timestampValue: new Date().toISOString() },
        invitedBy: { stringValue: by },
      } },
      updateMask: { fieldPaths: ["email", "approved", "approvedAt", "invitedBy"] },
    }]);
    if (!write.ok) throw new QuotaUnavailable("Invite approve failed");
  }

  async joined(email: string) {
    const write = await commitWrites(this.database, [{
      update: { name: this.name("fridayInvites", email), fields: { joinedAt: { timestampValue: new Date().toISOString() } } },
      updateMask: { fieldPaths: ["joinedAt"] },
      currentDocument: { exists: true },
    }]);
    if (!write.ok) throw new QuotaUnavailable("Join write failed");
  }

  async sent(inviter: string) {
    const doc = await readDoc(this.name("fridayInviters", inviter), "Invite read failed");
    return (doc?.fields?.sent?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []);
  }

  async grant(inviter: string, invitee: string, limit: number | null) {
    const name = this.name("fridayInviters", inviter);
    for (let attempt = 0; attempt < 6; attempt++) {
      const doc = await readDoc(name, "Invite read failed");
      const sent = (doc?.fields?.sent?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []);
      if (sent.includes(invitee)) return true;
      if (limit !== null && sent.length >= limit) return false;
      const write = await commitWrites(this.database, [
        {
          update: { name, fields: {
            email: { stringValue: inviter },
            sent: { arrayValue: { values: [...sent, invitee].map((email) => ({ stringValue: email })) } },
          } },
          currentDocument: doc?.updateTime ? { updateTime: doc.updateTime } : { exists: false },
        },
        {
          update: { name: this.name("fridayInvites", invitee), fields: {
            email: { stringValue: invitee },
            approved: { booleanValue: true },
            approvedAt: { timestampValue: new Date().toISOString() },
            invitedBy: { stringValue: inviter },
          } },
          updateMask: { fieldPaths: ["email", "approved", "approvedAt", "invitedBy"] },
        },
      ]);
      if (write.ok) return true;
      if (!contention.includes((await write.json()).error?.status)) throw new QuotaUnavailable("Invite grant failed");
      await Bun.sleep(10 * (attempt + 1) + Math.random() * 20);
    }
    throw new QuotaUnavailable("Invite contention");
  }

  async add(invite: Invite) {
    const write = await commitWrites(this.database, [{
      update: { name: this.name("fridayInvites", invite.email), fields: {
        email: { stringValue: invite.email },
        github: { stringValue: invite.github ?? "" },
        requestedAt: { timestampValue: new Date().toISOString() },
      } },
      updateMask: { fieldPaths: ["email", "github", "requestedAt"] },
    }]);
    if (!write.ok) throw new QuotaUnavailable("Invite write failed");
  }
}

export class FirestoreQuota implements Quota {
  private readonly database: string;
  private readonly cacheTtlMs: number;
  private readonly now: () => number;
  private readonly fetcher: typeof fetch;
  private readonly headers: () => Promise<Record<string, string>>;
  private readonly spentCache = new Map<string, { value: number; expiresAt: number }>();
  private readonly accountCache = new Map<string, { value: AccountState; expiresAt: number }>();

  constructor(
    project: string,
    options?: {
      readonly cacheTtlMs?: number;
      readonly now?: () => number;
      readonly fetcher?: typeof fetch;
      readonly headers?: () => Promise<Record<string, string>>;
    },
  ) {
    this.database = `projects/${project}/databases/(default)`;
    this.cacheTtlMs = options?.cacheTtlMs ?? 60_000;
    this.now = options?.now ?? Date.now;
    this.fetcher = options?.fetcher ?? fetch;
    this.headers = options?.headers ?? googleHeaders;
  }

  private remember<T>(cache: Map<string, { value: T; expiresAt: number }>, key: string, value: T) {
    if (this.cacheTtlMs <= 0) return;
    if (cache.size >= 5000) cache.clear();
    cache.set(key, { value, expiresAt: this.now() + this.cacheTtlMs });
  }

  async take(uid: string, meter: Meter, limit: number) {
    if (limit === 0) return false;
    const day = utcDay();
    const name = `${this.database}/documents/fridayQuota/${sha256(uid)}-${day}-${meter}`;
    for (let attempt = 0; attempt < 6; attempt++) {
      const doc = await readDoc(name, "Counter read failed");
      const used = doc ? Number(doc.fields?.count?.integerValue) : 0;
      if (!Number.isSafeInteger(used) || used < 0 || (doc && typeof doc.updateTime !== "string")) {
        throw new QuotaUnavailable("Invalid counter document");
      }
      if (used >= limit) return false;
      const write = await commitWrites(this.database, [{
        update: { name, fields: {
          count: { integerValue: String(used + 1) },
          deleteAfter: { timestampValue: expiry(day) },
        } },
        currentDocument: doc ? { updateTime: doc.updateTime } : { exists: false },
      }]);
      if (write.ok) return true;
      if (!contention.includes((await write.json()).error?.status)) {
        throw new QuotaUnavailable("Counter write failed");
      }
      await Bun.sleep(10 * (attempt + 1) + Math.random() * 20);
    }
    throw new QuotaUnavailable("Counter contention");
  }

  private usage(uid: string, pot: Pot) {
    const coding = pot === "coding";
    const period = coding ? utcWeek() : utcDay();
    return {
      name: `${this.database}/documents/fridayQuota/${sha256(uid)}-${period}-${coding ? "coding" : "usage"}`,
      deleteAfter: expiry(coding ? nextWeek() : period),
    };
  }

  async spent(uid: string, pot: Pot = "daily") {
    const key = this.usage(uid, pot).name;
    const cached = this.spentCache.get(key);
    if (cached && cached.expiresAt > this.now()) return cached.value;
    const doc = await readDoc(key, "Usage read failed", this.fetcher, this.headers);
    const spent = doc ? Number(doc.fields?.spent?.integerValue ?? 0) : 0;
    if (!Number.isSafeInteger(spent) || spent < 0) throw new QuotaUnavailable("Invalid usage document");
    this.remember(this.spentCache, key, spent);
    return spent;
  }

  async charge(uid: string, microdollars: number, pot: Pot = "daily") {
    const { name, deleteAfter } = this.usage(uid, pot);
    const write = await commitWrites(this.database, [{
      update: { name, fields: { deleteAfter: { timestampValue: deleteAfter } } },
      updateMask: { fieldPaths: ["deleteAfter"] },
      updateTransforms: [{ fieldPath: "spent", increment: { integerValue: String(microdollars) } }],
    }], this.fetcher, this.headers);
    if (!write.ok) throw new QuotaUnavailable("Usage write failed");
    const cached = this.spentCache.get(name);
    if (cached && cached.expiresAt > this.now()) cached.value += microdollars;
  }

  private accountDoc(uid: string) {
    return `${this.database}/documents/fridayQuota/${sha256(uid)}-account`;
  }

  async account(uid: string): Promise<AccountState> {
    const cached = this.accountCache.get(uid);
    if (cached && cached.expiresAt > this.now()) return cached.value;
    const doc = await readDoc(this.accountDoc(uid), "Account read failed", this.fetcher, this.headers);
    const state: AccountState = (() => {
      if (!doc) return { plan: "free" };
      const rawPlan = doc.fields?.plan?.stringValue ?? "";
      const plan: PlanKey = isPlanKey(rawPlan) ? rawPlan : legacyPlans[rawPlan] ?? "free";
      const customer = doc.fields?.stripeCustomer?.stringValue;
      const rawInterest = doc.fields?.planInterest?.stringValue;
      const planInterest = isPaidPlanKey(rawInterest) ? rawInterest : undefined;
      const channel = doc.fields?.discoveryChannel?.stringValue;
      const detail = doc.fields?.discoveryDetail?.stringValue;
      const at = doc.fields?.discoveryAt?.timestampValue;
      const discovery = channel ? { channel, ...(detail ? { detail } : {}), ...(at ? { at } : {}) } : undefined;
      return {
        plan,
        ...(planInterest ? { planInterest } : {}),
        ...(discovery ? { discovery } : {}),
        ...(customer ? { customer } : {}),
      };
    })();
    this.remember(this.accountCache, uid, state);
    return state;
  }

  async setPlan(uid: string, plan: PlanKey, by?: string) {
    const fields: Fields = {
      plan: { stringValue: plan },
      planUpdatedAt: { timestampValue: new Date().toISOString() },
      ...(by ? { planUpdatedBy: { stringValue: by } } : {}),
    };
    const write = await commitWrites(this.database, [{
      update: { name: this.accountDoc(uid), fields },
      updateMask: { fieldPaths: Object.keys(fields) },
    }], this.fetcher, this.headers);
    if (!write.ok) throw new QuotaUnavailable("Plan write failed");
    this.accountCache.delete(uid);
  }

  async setCustomer(uid: string, customer: string) {
    const write = await commitWrites(this.database, [{
      update: { name: this.accountDoc(uid), fields: { stripeCustomer: { stringValue: customer } } },
      updateMask: { fieldPaths: ["stripeCustomer"] },
    }], this.fetcher, this.headers);
    if (!write.ok) throw new QuotaUnavailable("Customer write failed");
    this.accountCache.delete(uid);
  }

  async recordPlanInterest(uid: string, plan: PaidPlanKey) {
    const fields: Fields = {
      planInterest: { stringValue: plan },
      planInterestAt: { timestampValue: new Date().toISOString() },
    };
    const write = await commitWrites(this.database, [{
      update: { name: this.accountDoc(uid), fields },
      updateMask: { fieldPaths: Object.keys(fields) },
    }], this.fetcher, this.headers);
    if (!write.ok) throw new QuotaUnavailable("Plan interest write failed");
    this.accountCache.delete(uid);
  }

  async recordDiscovery(uid: string, discovery: { readonly channel: string; readonly detail?: string }) {
    const name = this.accountDoc(uid);
    for (let attempt = 0; attempt < 6; attempt++) {
      const doc = await readDoc(name, "Account read failed", this.fetcher, this.headers);
      if (doc?.fields?.discoveryChannel?.stringValue) return false;
      const fields: Fields = {
        discoveryChannel: { stringValue: discovery.channel },
        discoveryAt: { timestampValue: new Date().toISOString() },
        ...(discovery.detail ? { discoveryDetail: { stringValue: discovery.detail } } : {}),
      };
      const write = await commitWrites(this.database, [{
        update: { name, fields },
        updateMask: { fieldPaths: Object.keys(fields) },
        currentDocument: doc?.updateTime ? { updateTime: doc.updateTime } : { exists: false },
      }], this.fetcher, this.headers);
      if (write.ok) {
        this.accountCache.delete(uid);
        return true;
      }
      if (!contention.includes((await write.json()).error?.status)) throw new QuotaUnavailable("Discovery write failed");
      await Bun.sleep(10 * (attempt + 1) + Math.random() * 20);
    }
    throw new QuotaUnavailable("Discovery contention");
  }
}
