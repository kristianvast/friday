export type Fetcher = (url: string, init: RequestInit) => Promise<Response>;
export type Preview = {
  readonly url: string;
  readonly title?: string;
  readonly site?: string;
  readonly description?: string;
  readonly image?: string;
  readonly icon?: string;
};

const maxBytes = 512 * 1024;
const maxRedirects = 5;
const lifetime = 60 * 60_000;
const capacity = 2000;
const agent = "Mozilla/5.0 (compatible; FridayPreview/1.0; +https://friday.vastveit.dev)";
const privateName = /(^|\.)(localhost|local|internal|localdomain|home|lan)$/;

// AUDIT F6: allowedURL only checks hostnames syntactically, so a public name that resolves to a
// private address (wiki.corp.example.com -> 127.0.0.1) sails through into the internal network.
// publicFetch resolves before every hop and refuses anything non-public, fail-closed on lookup
// errors. It wraps the REAL fetch only, so the hermetic tests that inject `web` are unaffected.
const privateAddress = (address: string): boolean => {
  const host = address.toLowerCase();
  if (host.includes(":")) {
    if (host === "::" || host === "::1") return true;
    if (host.startsWith("::ffff:")) return privateAddress(host.slice(7)); // v4-mapped
    if (host.startsWith("fe8") || host.startsWith("fe9") || host.startsWith("fea") || host.startsWith("feb")) return true; // fe80::/10 link-local
    if (host.startsWith("fc") || host.startsWith("fd")) return true; // fc00::/7 ULA
    if (host.startsWith("ff")) return true; // ff00::/8 multicast
    if (host.startsWith("64:ff9b:")) return true; // NAT64
    return false;
  }
  const parts = host.split(".").map(Number);
  if (parts.length !== 4 || parts.some((n) => Number.isNaN(n) || n < 0 || n > 255)) return true;
  const [a, b] = parts;
  return a === 0 || a === 10 || a === 127
    || (a === 100 && b >= 64 && b <= 127) // CGNAT 100.64/10
    || (a === 169 && b === 254) // link-local
    || (a === 172 && b >= 16 && b <= 31)
    || (a === 192 && b === 168)
    || a >= 224; // multicast + reserved
};

const publicAddress = async (url: URL): Promise<boolean> => {
  try {
    const { lookup } = await import("node:dns/promises");
    const found = await lookup(url.hostname, { all: true, verbatim: true });
    return found.length > 0 && found.every((entry) => !privateAddress(entry.address));
  } catch {
    return false; // fail closed: unresolvable or lookup error
  }
};

export function allowedURL(raw: string): URL | null {
  if (raw.length > 2048 || !URL.canParse(raw)) return null;
  const url = new URL(raw);
  const host = url.hostname.toLowerCase().replace(/\.$/, "");
  if (url.protocol !== "https:" || url.port || url.username || url.password) return null;
  if (!host.includes(".") || host.startsWith("[") || /^[\d.]+$/.test(host) || privateName.test(host)) return null;
  url.hash = "";
  return url;
}

const named: Readonly<Record<string, string>> = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " };
const decode = (text: string) => text.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (whole, code: string) => {
  if (code[0] !== "#") return named[code.toLowerCase()] ?? whole;
  const point = code[1] === "x" || code[1] === "X" ? parseInt(code.slice(2), 16) : Number(code.slice(1));
  return point > 0 && point <= 0x10ffff ? String.fromCodePoint(point) : whole;
});
const clean = (value: string | undefined, max: number) => {
  const text = value === undefined ? "" : decode(value).replace(/\s+/g, " ").trim();
  return text ? text.slice(0, max) : undefined;
};
const absolute = (value: string | undefined, base: URL) => {
  const href = value === undefined ? "" : decode(value).trim();
  if (!href || href.length > 2048 || !URL.canParse(href, base)) return undefined;
  const url = new URL(href, base);
  return url.protocol === "https:" ? url.href : undefined;
};
const attributes = (tag: string) => {
  const found = new Map<string, string>();
  for (const [, name = "", double, single, bare] of tag.matchAll(/([^\s=<>"'/]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/g)) {
    const key = name.toLowerCase();
    if (!found.has(key)) found.set(key, double ?? single ?? bare ?? "");
  }
  return found;
};

export function parsePreview(html: string, base: URL): Omit<Preview, "url"> {
  const meta = new Map<string, string>();
  for (const [tag] of html.matchAll(/<meta\b[^>]*>/gi)) {
    const found = attributes(tag);
    const key = (found.get("property") ?? found.get("name") ?? "").toLowerCase();
    const content = found.get("content");
    if (key && content && !meta.has(key)) meta.set(key, content);
  }
  let icon: string | undefined;
  for (const [tag] of html.matchAll(/<link\b[^>]*>/gi)) {
    const found = attributes(tag);
    if ((found.get("rel") ?? "").toLowerCase().split(/\s+/).includes("icon")) {
      icon = absolute(found.get("href"), base);
      if (icon) break;
    }
  }
  return {
    title: clean(meta.get("og:title") ?? /<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(html)?.[1], 300),
    site: clean(meta.get("og:site_name"), 100) ?? base.hostname.replace(/^www\./, ""),
    description: clean(meta.get("og:description") ?? meta.get("description") ?? meta.get("twitter:description"), 500),
    image: absolute(meta.get("og:image") ?? meta.get("og:image:url") ?? meta.get("twitter:image") ?? meta.get("twitter:image:src"), base),
    icon: icon ?? new URL("/favicon.ico", base).href,
  };
}

async function head(response: Response) {
  if (!response.body) return "";
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (size < maxBytes) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    size += value.byteLength;
  }
  if (size >= maxBytes) await reader.cancel();
  const bytes = Buffer.concat(chunks).subarray(0, maxBytes);
  const charset = /charset=["']?([\w-]+)/i.exec(response.headers.get("content-type") ?? "")?.[1] ?? "utf-8";
  try {
    return new TextDecoder(charset).decode(bytes);
  } catch {
    return new TextDecoder().decode(bytes);
  }
}

async function resolve(fetcher: Fetcher, start: URL): Promise<Preview | null> {
  const signal = AbortSignal.timeout(5000);
  let url = start;
  for (let hop = 0; ; hop++) {
    let response: Response;
    try {
      response = await fetcher(url.href, { redirect: "manual", signal, headers: { accept: "text/html,application/xhtml+xml", "user-agent": agent } });
    } catch {
      return null;
    }
    const location = response.headers.get("location");
    if (response.status >= 300 && response.status < 400 && location !== null) {
      await response.body?.cancel();
      const next = URL.canParse(location, url) ? allowedURL(new URL(location, url).href) : null;
      if (!next || hop === maxRedirects) return null;
      url = next;
      continue;
    }
    const html = response.ok && /^\s*(text\/html|application\/xhtml\+xml)/i.test(response.headers.get("content-type") ?? "");
    if (!html) {
      await response.body?.cancel();
      return { url: url.href };
    }
    try {
      return { url: url.href, ...parsePreview(await head(response), url) };
    } catch {
      return { url: url.href };
    }
  }
}

// AUDIT F6: per-hop DNS guard applied to the real network fetcher. Each redirect hop re-enters
// through here, so a redirect into a private range is caught too. Residual TOCTOU: fetch re-resolves
// independently after this check, so a fast DNS-rebind between check and connect is not covered.
export function publicFetch(inner: Fetcher = fetch): Fetcher {
  return async (url, init) => {
    if (!(await publicAddress(new URL(url)))) {
      throw new Error(`preview: ${new URL(url).hostname} resolved to a non-public address`);
    }
    return inner(url, init);
  };
}

export function linkPreviews(fetcher: Fetcher) {
  const cache = new Map<string, { readonly preview: Preview; readonly expires: number }>();
  return {
    cached(key: string) {
      const entry = cache.get(key);
      if (entry && entry.expires > Date.now()) return entry.preview;
      cache.delete(key);
      return null;
    },
    async resolve(target: URL) {
      const preview = await resolve(fetcher, target);
      if (!preview) return null;
      if (cache.size >= capacity) cache.delete(cache.keys().next().value ?? "");
      cache.set(target.href, { preview, expires: Date.now() + lifetime });
      return preview;
    },
  };
}
