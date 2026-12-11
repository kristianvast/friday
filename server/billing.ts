import { createHmac, timingSafeEqual } from "node:crypto";
import type { PaidPlanKey, PlanKey } from "./quota";

export const planPrices: Readonly<Record<PaidPlanKey, number>> = { plus: 20, ultra: 100 };
export const priceLookupKeys: Readonly<Record<PaidPlanKey, string>> = { plus: "friday_plus_monthly", ultra: "friday_ultra_monthly" };
const trialDays = 30;
const tolerance = 300;
const paying = new Set(["active", "trialing", "past_due"]);

export type Subscription = { readonly uid: string; readonly customer: string; readonly plan: PlanKey };
export type BillingEvent =
  | { readonly kind: "checkout"; readonly uid: string; readonly email: string; readonly customer: string }
  | { readonly kind: "subscription"; readonly id: string }
  | { readonly kind: "other" };

export interface Billing {
  checkout(input: { uid: string; email: string; plan: PaidPlanKey; customer?: string; returnURL: string }): Promise<string>;
  portal(customer: string, returnURL: string): Promise<string>;
  subscription(id: string): Promise<Subscription | null>;
  verify(body: string, signature: string | null): BillingEvent | null;
}

const isObject = (value: unknown): value is Record<string, any> => typeof value === "object" && value !== null;

export function stripeBilling(options: {
  readonly secretKey: string;
  readonly webhookSecret: string;
  readonly tax: boolean;
  readonly api?: string;
  readonly fetcher?: typeof fetch;
  readonly now?: () => number;
}): Billing {
  const api = options.api ?? "https://api.stripe.com";
  const fetcher = options.fetcher ?? fetch;
  const now = options.now ?? Date.now;
  const prices = new Map<PaidPlanKey, string>();
  const stripe = async (path: string, form?: Record<string, string>) => {
    const reply = await fetcher(`${api}/v1/${path}`, {
      method: form ? "POST" : "GET",
      headers: { authorization: `Bearer ${options.secretKey}`, ...(form ? { "content-type": "application/x-www-form-urlencoded" } : {}) },
      body: form ? new URLSearchParams(form) : undefined,
      signal: AbortSignal.timeout(10_000),
    });
    const body: unknown = await reply.json().catch(() => null);
    if (!reply.ok || !isObject(body)) throw new Error(`Stripe ${path.split("?")[0]} answered ${reply.status}`);
    return body;
  };
  const price = async (plan: PaidPlanKey) => {
    const known = prices.get(plan);
    if (known) return known;
    const list = await stripe(`prices?active=true&lookup_keys[]=${priceLookupKeys[plan]}`);
    const id = (Array.isArray(list.data) ? list.data : []).find((item) => item?.lookup_key === priceLookupKeys[plan])?.id;
    if (typeof id !== "string") throw new Error(`No active Stripe price with lookup key ${priceLookupKeys[plan]}`);
    prices.set(plan, id);
    return id;
  };
  const planOf = (lookupKey: unknown): PlanKey =>
    (Object.keys(priceLookupKeys) as PaidPlanKey[]).find((plan) => priceLookupKeys[plan] === lookupKey) ?? "free";

  return {
    async checkout({ uid, email, plan, customer, returnURL }) {
      const session = await stripe("checkout/sessions", {
        mode: "subscription",
        "line_items[0][price]": await price(plan),
        "line_items[0][quantity]": "1",
        client_reference_id: uid,
        "metadata[uid]": uid,
        "metadata[email]": email,
        "subscription_data[metadata][uid]": uid,
        allow_promotion_codes: "true",
        success_url: `${returnURL}?billing=done`,
        cancel_url: returnURL,
        ...(customer ? { customer } : { customer_email: email, "subscription_data[trial_period_days]": String(trialDays) }),
        ...(options.tax ? {
          "automatic_tax[enabled]": "true",
          ...(customer ? { "customer_update[address]": "auto", "customer_update[name]": "auto" } : {}),
        } : {}),
      });
      if (typeof session.url !== "string") throw new Error("Stripe checkout has no URL");
      return session.url;
    },
    async portal(customer, returnURL) {
      const session = await stripe("billing_portal/sessions", { customer, return_url: returnURL });
      if (typeof session.url !== "string") throw new Error("Stripe portal has no URL");
      return session.url;
    },
    async subscription(id) {
      const sub = await stripe(`subscriptions/${encodeURIComponent(id)}`);
      const uid = sub.metadata?.uid;
      if (typeof uid !== "string" || !uid || typeof sub.customer !== "string") return null;
      const plan = paying.has(sub.status) ? planOf(sub.items?.data?.[0]?.price?.lookup_key) : "free";
      return { uid, customer: sub.customer, plan };
    },
    verify(body, signature) {
      const parts = (signature ?? "").split(",").map((part) => part.split("=", 2) as [string, string?]);
      const time = Number(parts.find(([name]) => name === "t")?.[1]);
      if (!Number.isSafeInteger(time) || Math.abs(now() / 1000 - time) > tolerance) return null;
      const expected = createHmac("sha256", options.webhookSecret).update(`${time}.${body}`).digest();
      const signed = parts.some(([name, value]) => {
        if (name !== "v1" || !value || !/^[0-9a-f]{64}$/.test(value)) return false;
        return timingSafeEqual(Buffer.from(value, "hex"), expected);
      });
      if (!signed) return null;
      const event: unknown = JSON.parse(body);
      const object = isObject(event) && isObject(event.data) ? event.data.object : null;
      if (!isObject(event) || !isObject(object)) return { kind: "other" };
      if (event.type === "checkout.session.completed" && object.mode === "subscription") {
        const { uid, email } = object.metadata ?? {};
        if (typeof uid === "string" && typeof email === "string" && typeof object.customer === "string") {
          return { kind: "checkout", uid, email, customer: object.customer };
        }
      }
      if (typeof event.type === "string" && event.type.startsWith("customer.subscription.") && typeof object.id === "string") {
        return { kind: "subscription", id: object.id };
      }
      return { kind: "other" };
    },
  };
}
