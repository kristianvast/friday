import { $ } from "bun";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { artKey, artwork } from "../server/mail-art";

const site = new URL("../site-v2/", import.meta.url).pathname;
const out = `${site}media/mail`;
const server = Bun.serve({
  port: 0,
  async fetch(request) {
    const path = new URL(request.url).pathname;
    if (path === "/__mail") {
      return new Response(`<!doctype html><html><head><style>@font-face{font-family:Doto;src:url(/fonts/Doto-latin.woff2) format("woff2");font-weight:100 900}</style><script src="/face.js"></script></head><body></body></html>`, { headers: { "content-type": "text/html" } });
    }
    const file = Bun.file(site + (path.endsWith("/") ? `${path}index.html` : path));
    return await file.exists() ? new Response(file) : new Response("", { status: 404 });
  },
});
const base = `http://localhost:${server.port}`;
const items = artwork.map((item) => ({ ...item, key: artKey(item.kind, item.text) }));

const render = `(async () => {
  for (const weight of [700, 800, 900]) await document.fonts.load(weight + " 20px Doto");
  const S = 2;
  const specs = { logo: [16, 900, 0.02], nav: [13, 700, 0], title: [38, 900, -0.07], heading: [22, 900, 0], number: [40, 900, -0.07], button: [14, 900, 0], link: [13, 700, 0] };
  const glows = new Set(["logo", "title", "heading", "number"]);
  const art = {};
  for (const { kind, text, key } of ${JSON.stringify(items)}) {
    const [size, weight, spacing] = specs[kind];
    const chars = [...(kind === "link" ? "> " : "") + text.toUpperCase()];
    for (const mode of ["light", "dark"]) {
      const canvas = document.createElement("canvas");
      const ctx = canvas.getContext("2d");
      const font = weight + " " + size * S + "px Doto";
      ctx.font = font;
      const gap = spacing * size * S;
      const widths = chars.map((ch) => ctx.measureText(ch).width);
      const textWidth = widths.reduce((sum, w) => sum + w, 0) + gap * (chars.length - 1);
      const [padX, padY] = kind === "button" ? [12 * S, 9 * S] : [7 * S, 6 * S];
      canvas.width = Math.ceil(textWidth + padX * 2);
      canvas.height = Math.ceil(size * S * 1.05 + padY * 2);
      const ink = mode === "light" ? "#050505" : "#ffffff";
      const paper = mode === "light" ? "#ffffff" : "#050505";
      if (kind === "button") {
        ctx.fillStyle = ink;
        ctx.beginPath(); ctx.roundRect(0, 0, canvas.width, canvas.height, 5 * S); ctx.fill();
      }
      const line = (shadow) => {
        ctx.font = font; ctx.textBaseline = "middle";
        ctx.shadowColor = shadow ? shadow[0] : "transparent"; ctx.shadowBlur = shadow ? shadow[1] : 0;
        let x = padX;
        chars.forEach((ch, i) => {
          ctx.fillStyle = kind === "button" ? paper : kind === "link" && i === 0 ? (mode === "light" ? "rgba(5,5,5,.5)" : "rgba(255,255,255,.5)") : ink;
          ctx.fillText(ch, x, canvas.height / 2 + size * S * 0.04);
          x += widths[i] + gap;
        });
      };
      if (kind !== "button") {
        if (mode === "light") { line(["#ffffff", 4 * S]); line(["#ffffff", 4 * S]); }
        else if (glows.has(kind)) line(["rgba(230,230,230,.7)", 6 * S]);
      }
      line(null);
      art[key + "-" + mode] = { url: canvas.toDataURL("image/png"), w: canvas.width / S, h: canvas.height / S };
    }
  }

  const eyes = [];
  const brain = new FridayFace.Brain();
  for (let i = 1; i <= 40; i++) brain.pose(1000 + i / 20, "awake", { x: 0, y: 0 }, "happy");
  brain.blinkStart = -10; brain.nextBlink = 1003.6; brain.trick = null; brain.nextTrick = 1e9;
  for (let i = 0; i < 48; i++) {
    const canvas = document.createElement("canvas");
    canvas.width = 224; canvas.height = 128;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#050505"; ctx.fillRect(0, 0, 224, 128);
    const t = 1002.05 + i / 16, turn = i / 48 * Math.PI * 2;
    const pose = brain.pose(t, "awake", { x: Math.sin(turn) * 0.75, y: Math.cos(turn) * 0.3 - 0.05 }, "happy");
    FridayFace.draw(ctx, pose, t, 224, 128, { avatar: "classic", color: "white", mood: "happy", light: false });
    eyes.push(canvas.toDataURL("image/png"));
  }

  const dot = [true, false].map((on) => {
    const canvas = document.createElement("canvas");
    canvas.width = 8; canvas.height = 8;
    const ctx = canvas.getContext("2d");
    if (on) { ctx.fillStyle = "#adfaa7"; ctx.fillRect(0, 0, 8, 8); }
    return canvas.toDataURL("image/png");
  });

  const grid = {};
  for (const [mode, paper, dot] of [["light", "#ffffff", "#e4e4e4"], ["dark", "#050505", "#1d1d1d"]]) {
    const canvas = document.createElement("canvas");
    canvas.width = 10; canvas.height = 10;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = paper; ctx.fillRect(0, 0, 10, 10);
    ctx.fillStyle = dot; ctx.fillRect(0, 0, 2, 2);
    grid[mode] = canvas.toDataURL("image/png");
  }
  return JSON.stringify({ art, eyes, dot, grid });
})()`;

const bytes = (url: string) => Buffer.from(url.slice(url.indexOf(",") + 1), "base64");
await $`mkdir -p ${out}`;
const frames = await mkdtemp(`${tmpdir()}/friday-mail-`);
const manifest: Record<string, { w: number; h: number }> = {};
{
  await using view = new Bun.WebView({ width: 800, height: 600 });
  await view.navigate(`${base}/__mail`);
  const result = JSON.parse(await view.evaluate(render) as string) as {
    art: Record<string, { url: string; w: number; h: number }>; eyes: string[]; dot: string[]; grid: Record<string, string>;
  };
  for (const [name, { url, w, h }] of Object.entries(result.art)) {
    await Bun.write(`${out}/${name}.png`, bytes(url));
    manifest[name] = { w, h };
  }
  for (const [mode, url] of Object.entries(result.grid)) await Bun.write(`${out}/grid-${mode}.png`, bytes(url));
  await Promise.all(result.eyes.map((url, i) => Bun.write(`${frames}/eye${String(i).padStart(3, "0")}.png`, bytes(url))));
  await Promise.all(result.dot.map((url, i) => Bun.write(`${frames}/dot${i}.png`, bytes(url))));
}
const eyesFilter = "split[a][b];[a]palettegen=max_colors=32[p];[b][p]paletteuse=dither=none";
const dotFilter = "split[a][b];[a]palettegen=reserve_transparent=1[p];[b][p]paletteuse=alpha_threshold=128";
await $`ffmpeg -loglevel error -y -framerate 16 -i ${`${frames}/eye%03d.png`} -vf ${eyesFilter} -loop 0 ${out}/eyes.gif`;
await $`ffmpeg -loglevel error -y -framerate 1.4 -i ${`${frames}/dot%d.png`} -vf ${dotFilter} -loop 0 ${out}/dot.gif`;
manifest.eyes = { w: 112, h: 64 };
manifest.dot = { w: 4, h: 4 };

{
  await using view = new Bun.WebView({ width: 1200, height: 700 });
  await view.navigate(`${base}/contact/`);
  for (let i = 0; i < 80 && !await view.evaluate(`document.documentElement.hasAttribute("data-ready")`); i++) await Bun.sleep(250);
  await view.evaluate(`(() => { document.querySelectorAll("main, .header, .footer, .menu, .preloader, .page-scroll").forEach((el) => el.style.visibility = "hidden"); document.querySelector("#app canvas").style.opacity = "1"; return true; })()`);
  await Bun.sleep(1500);
  await Bun.write(`${frames}/neon.png`, await view.screenshot());
}
const neonFilter = "crop=1680:1240:100:30,curves=all='0/0 0.3/0.78 1/1',eq=saturation=1.6,scale=1120:826";
await $`ffmpeg -loglevel error -y -i ${frames}/neon.png -vf ${neonFilter} -q:v 3 ${out}/neon.jpg`;
manifest.neon = { w: 560, h: 413 };

await Bun.write(`${out}/manifest.json`, `${JSON.stringify(manifest, null, 2)}\n`);
await $`rm -rf ${frames}`;
server.stop(true);
console.log(`Wrote ${Object.keys(manifest).length} mail assets to ${out}`);
