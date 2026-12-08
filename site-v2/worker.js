const firebase = "https://friday-voice-tvomt.firebaseapp.com";
const gateway = "https://gateway.friday.vastveit.dev";
const desktopRelease = "desktop-0.1.2-683";
const desktopReleaseBase = `https://github.com/kristianvast/friday/releases/download/${desktopRelease}`;

const RELEASE_OS = new Set(["windows", "linux"]);
const MUTABLE_RELEASE_FILES = new Set([
  "latest.json",
  "latest.json.sig",
  "latest.txt",
  "FridaySetup.exe",
  "FridaySetup.exe.sha256",
  "FridaySetup.exe.sig",
]);

function parseReleasePath(pathname) {
  let decoded;
  try {
    decoded = decodeURIComponent(pathname.slice(1));
  } catch (error) {
    if (error instanceof URIError) return null;
    throw error;
  }
  const parts = decoded.split("/");
  if (parts.length !== 3 || parts[0] !== "releases") return null;
  const [, os, file] = parts;
  if (!RELEASE_OS.has(os)) return null;
  if (!file || file === "." || file === ".." || file.includes("\\") || /[\x00-\x1f]/.test(file)) {
    return null;
  }
  return { file, asset: `${os}--${file}`, mutable: MUTABLE_RELEASE_FILES.has(file) };
}

function releaseContentType(file) {
  if (file.endsWith(".json")) return "application/json; charset=utf-8";
  if (file.endsWith(".exe")) return "application/vnd.microsoft.portable-executable";
  if (file.endsWith(".tar.gz") || file.endsWith(".tgz")) return "application/gzip";
  if (file.endsWith(".sig")) return "application/octet-stream";
  if (file.endsWith(".sha256") || file.endsWith(".txt")) return "text/plain; charset=utf-8";
  return "application/octet-stream";
}

function releaseHeaders(upstreamHeaders, file, mutable) {
  const headers = new Headers();
  headers.set("content-type", releaseContentType(file));
  headers.set("cache-control", mutable ? "no-cache" : "public, max-age=31536000, immutable");
  headers.set("accept-ranges", "bytes");
  for (const name of ["content-length", "content-range", "etag", "last-modified"]) {
    const value = upstreamHeaders.get(name);
    if (value) headers.set(name, value);
  }
  return headers;
}

function forwardConditionHeaders(source, includeRange) {
  const headers = new Headers();
  const names = includeRange
    ? ["range", "if-range", "if-none-match", "if-modified-since"]
    : ["if-none-match", "if-modified-since"];
  for (const name of names) {
    const value = source.get(name);
    if (value) headers.set(name, value);
  }
  return headers;
}

async function handleRelease(request, env, ctx) {
  const url = new URL(request.url);
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { allow: "GET, HEAD" },
    });
  }
  const parsed = parseReleasePath(url.pathname);
  if (!parsed) return new Response("Not Found", { status: 404 });

  const cache = caches.default;
  const cacheUrl = url.origin + url.pathname;
  const cacheKey = new Request(cacheUrl, { method: "GET" });

  if (!parsed.mutable) {
    const matchReq = new Request(cacheUrl, {
      method: "GET",
      headers: forwardConditionHeaders(request.headers, request.method === "GET"),
    });
    const cached = await cache.match(matchReq);
    if (cached) {
      if (request.method === "HEAD") {
        cached.body?.cancel();
        return new Response(null, { status: cached.status, headers: cached.headers });
      }
      return cached;
    }
  }

  const base = (env.RELEASES_BASE || desktopReleaseBase).replace(/\/+$/, "");
  const upstreamUrl = `${base}/${encodeURIComponent(parsed.asset)}`;
  const upstreamHeaders = forwardConditionHeaders(request.headers, request.method === "GET");
  upstreamHeaders.set("user-agent", "friday-site-worker");

  const upstream = await fetch(upstreamUrl, {
    method: request.method,
    headers: upstreamHeaders,
    redirect: "follow",
  });

  if (upstream.status === 404) {
    upstream.body?.cancel();
    return new Response("Not Found", { status: 404 });
  }
  if (upstream.status === 416) {
    const headers = new Headers();
    const contentRange = upstream.headers.get("content-range");
    if (contentRange) headers.set("content-range", contentRange);
    upstream.body?.cancel();
    return new Response("Range Not Satisfiable", { status: 416, headers });
  }
  if (upstream.status === 304) {
    upstream.body?.cancel();
    return new Response(null, {
      status: 304,
      headers: releaseHeaders(upstream.headers, parsed.file, parsed.mutable),
    });
  }
  if (upstream.status !== 200 && upstream.status !== 206) {
    upstream.body?.cancel();
    return new Response("Bad Gateway", { status: 502 });
  }

  const headers = releaseHeaders(upstream.headers, parsed.file, parsed.mutable);
  if (request.method === "HEAD") {
    upstream.body?.cancel();
    return new Response(null, { status: upstream.status, headers });
  }

  const response = new Response(upstream.body, { status: upstream.status, headers });
  if (!parsed.mutable && upstream.status === 200) {
    ctx.waitUntil(cache.put(cacheKey, response.clone()));
  }
  return response;
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname.startsWith("/__/auth/")) {
      return fetch(new Request(firebase + url.pathname + url.search, request));
    }
    if (url.pathname === "/account" || url.pathname === "/account/") {
      return fetch(gateway + "/signin" + url.search);
    }
    if (url.pathname === "/install" || url.pathname === "/install/") {
      const asset = await env.ASSETS.fetch(new Request(new URL("/install", url), request));
      const headers = new Headers(asset.headers);
      headers.set("content-type", "text/plain; charset=utf-8");
      return new Response(asset.body, { status: asset.status, headers });
    }
    if (url.pathname.startsWith("/releases/")) {
      return handleRelease(request, env, ctx);
    }
    return env.ASSETS.fetch(request);
  },
};
