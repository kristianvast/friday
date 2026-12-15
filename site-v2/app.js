import "./face.js";

const html = document.documentElement;
const root = html.dataset.root;
const pageName = document.body.dataset.page;
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (selector, scope = document) => scope.querySelector(selector);
const $$ = (selector, scope = document) => [...scope.querySelectorAll(selector)];
const el = (markup) => {
  const template = document.createElement("template");
  template.innerHTML = markup.trim();
  return template.content.firstElementChild;
};

const href = (path) => `${root}/${path}`;
const REPO = "https://github.com/kristianvast/friday";
const NAV = [["home", "", "Home"], ["about", "about/", "About"], ["contact", "contact/", "Contact"], ["guide", "guide/", "Guide"], ["tools", "tools/", "Tools"], ["credits", "credits/", "Credits"], ["account", "account", "Account"]];
const INSTALL = "curl -fsSL https://friday.vastveit.dev/install | sh";
const SYSTEMS = {
  mac: ["Mac", href("download/Friday.dmg"), "macOS 14 or later. Drag Friday to Applications."],
  windows: ["Windows", href("releases/windows/FridaySetup.exe"), "Windows 10 or 11 (x64). Installs for you, no admin needed."],
  linux: ["Linux", href("contact/"), "Paste in a terminal. Wayland: Hyprland or KDE Plasma."],
  iphone: ["iPhone", "https://testflight.apple.com/join/wg38agYN", "Free beta on TestFlight."],
};
const ua = navigator.userAgent;
const system = /iPhone|iPad|iPod|Android/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? "iphone" : /Windows/.test(ua) ? "windows" : /Linux|X11|CrOS/.test(ua) ? "linux" : "mac";
const LINKS = [[`Download for ${SYSTEMS[system][0]}`, SYSTEMS[system][1]], ["Source", REPO], ["Issues", `${REPO}/issues`]];

const footer = () => el(`
  <footer class="footer">
    <a href="${href("privacy/")}">Privacy policy</a>
    <p>Friday is open source</p>
    <p>©2026</p>
  </footer>`);

const header = el(`
  <header class="header">
    <a class="logo" href="${href("")}">Friday</a>
    <div class="header-right">
      <a class="talk" href="${href("contact/")}">Get Friday<i></i></a>
      <button class="menu-toggle" type="button" aria-expanded="false" aria-controls="menu">
        <span>Menu</span>
        <svg viewBox="0 0 12 12" fill="none" stroke="currentColor" aria-hidden="true"><path d="M1 2.5h10M1 6h10M1 9.5h10"/></svg>
      </button>
    </div>
  </header>`);

const menu = el(`
  <nav class="menu" id="menu" aria-label="Primary" inert>
    <div class="menu-panel">
      <ul class="menu-list">${NAV.map(([name, path, label], i) => `<li><a href="${href(path)}"${name === pageName ? ' aria-current="page"' : ""}>${label}<span>0${i + 1}</span></a></li>`).join("")}</ul>
      <ul class="menu-links">${LINKS.map(([label, url]) => `<li><a href="${url}">${label}</a></li>`).join("")}</ul>
    </div>
  </nav>`);
menu.append(footer());
document.body.prepend(header, menu);
$(".page-scroll")?.append(footer());

const getSlot = $(".get-downloads")?.parentElement;
if (getSlot) showSystem(getSlot, system);

const buildPrompt = $("#build-prompt")?.textContent.trim();
if (buildPrompt) {
  const open = $("#build-open");
  open.href = `friday-chat://new?prompt=${encodeURIComponent(buildPrompt)}`;
  $("#build-copy").addEventListener("click", ({ target }) => navigator.clipboard.writeText(buildPrompt).then(() => { target.textContent = "Copied"; }));
  if (new URLSearchParams(location.search).has("open")) location.href = open.href;
}

function showSystem(slot, os, focus) {
  const [name, url, note] = SYSTEMS[os];
  const main = os === "linux" ? `<code class="get-cmd">${INSTALL}</code><button class="get-copy" type="button">Copy</button>`
    : `<a href="${url}"${os === "iphone" ? "" : " download"}>${os === "iphone" ? "Get the iPhone beta" : `Download for ${name}`}</a>`;
  const others = Object.keys(SYSTEMS).filter((key) => key !== os).map((key) => `<button type="button" data-os="${key}">${SYSTEMS[key][0]}</button>`).join(" · ");
  slot.replaceChildren(slot.firstElementChild, el(`<div class="get-downloads">${main}</div>`), el(`<span>${note}</span>`), el(`<span class="get-others">Also for ${others}</span>`));
  $(".get-copy", slot)?.addEventListener("click", ({ target }) => navigator.clipboard.writeText(INSTALL).then(() => { target.textContent = "Copied"; }));
  $$(".get-others button", slot).forEach((button) => button.addEventListener("click", () => showSystem(slot, button.dataset.os, true)));
  if (focus) $(".get-downloads > a, .get-copy", slot).focus();
}

const toggle = $(".menu-toggle", header);
const content = $("main");
let scene;
const setMenu = (open) => {
  html.toggleAttribute("data-menu-open", open);
  toggle.setAttribute("aria-expanded", String(open));
  toggle.firstElementChild.textContent = open ? "Close" : "Menu";
  menu.inert = !open;
  content.inert = open;
  scene?.setDim(open);
  if (open) $("a", menu).focus();
  else toggle.focus();
};
toggle.addEventListener("click", () => setMenu(!html.hasAttribute("data-menu-open")));

const preloader = $(".preloader");
const skipLoader = pageName !== "home" && sessionStorage.getItem("friday-seen");
const loaderStart = performance.now();
const loaded = new Promise((done) => setTimeout(done, skipLoader || reduced ? 0 : 1150));
const tick = () => {
  if (preloader.dataset.done !== undefined) return;
  preloader.style.setProperty("--load", Math.min(1, (performance.now() - loaderStart) / 1100).toFixed(3));
  requestAnimationFrame(tick);
};
const reveal = () => {
  preloader.dataset.done = "";
  html.dataset.ready = "";
};
if (skipLoader) preloader.dataset.done = "";
else tick();
sessionStorage.setItem("friday-seen", "1");

const canvas = $("#app canvas");
const home = pageName === "home" ? buildHome() : null;

try {
  const { mountScene } = await import("./scene.js");
  scene = mountScene(canvas, { mode: home ? "home" : "page", screens: home ? home.screens : [], reducedMotion: reduced });
  addEventListener("resize", () => scene.resize());
  if (!reduced) addEventListener("pointermove", (event) => {
    const x = event.clientX / innerWidth * 2 - 1, y = event.clientY / innerHeight * 2 - 1;
    scene.setPointer(x, y);
    html.style.setProperty("--px", x.toFixed(3));
    html.style.setProperty("--py", y.toFixed(3));
  });
  await scene.ready;
} catch (error) {
  console.error("Friday's 3D scene could not start:", error);
  scene = undefined;
}
await loaded;
reveal();
scene?.enter();
home?.start();
window.FridayFace?.init();
hello();

addEventListener("keydown", (event) => {
  if (event.key !== "Escape" || document.querySelector("dialog[open]")) return;
  if (html.hasAttribute("data-menu-open")) setMenu(false);
  else home?.close();
});

function hello() {
  const eye = "font: 700 14px/1.1 monospace; color: #adfaa7; text-shadow: 0 0 6px #adfaa7;";
  const text = "font: 13px/1.6 monospace; color: #e6e6e6;";
  const lines = [
    ["  ▄██▄    ▄██▄", eye],
    ["  ████    ████", eye],
    ["  ▀██▀    ▀██▀", eye],
    [" ", text],
    ["Hi. You opened the console.", text],
    ["If you're reading this, we should talk.", text],
    ["Get in touch: kristianvastveit@gmail.com", `${text} color: #adfaa7; font-weight: 700;`],
  ];
  lines.forEach(([line, style], index) => setTimeout(() => console.log(`%c${line}`, style), reduced ? 0 : 400 + index * 260));
}

function buildHome() {
  const items = $$("#work article").map((article) => ({
    id: article.dataset.id,
    title: $("h3", article).textContent,
    info: $("p", article).textContent,
    uses: article.dataset.uses.split(", "),
    images: [1, 2, 3, 4].map((n) => `${root}/media/work/${article.dataset.id}-${n}.jpg`),
    video: `${root}/media/work/${article.dataset.id}.mp4`,
    sound: article.dataset.sound ? `${root}/${article.dataset.sound}` : "",
  }));
  const blocks = $$("#about [data-block]");

  const intro = el(`
    <div class="ov intro" aria-hidden="true">
      <div class="intro-name"><strong>Friday</strong><p><span>// Open source</span><span>©2026</span></p></div>
      <p class="intro-tag">${$("#tagline").textContent}<small>${$("#subline").textContent}</small></p>
      <div class="scroll-cue"><span>Scroll</span><i></i><small>0${items.length} features below</small></div>
    </div>`);
  const work = el(`
    <nav class="ov work" aria-labelledby="work-nav">
      <h2 id="work-nav">${$("#work h2").textContent}</h2>
      <ul>${items.map((item, i) => `<li><button type="button" aria-label="Open ${item.title}">[0${i + 1}] ${item.title}</button></li>`).join("")}</ul>
    </nav>`);
  const stories = blocks.map((block, i) => el(`
    <div class="ov story" data-block="${i}" inert>
      <span class="story-rail"></span>
      <div>${block.innerHTML}<a class="arrow" href="${href("about/")}">Learn more</a></div>
    </div>`));
  const last = el(`
    <div class="ov last" inert>
      <button type="button">Scroll back</button>
      <a class="last-cta" href="${href("account")}">
        <i></i><i></i><i></i><i></i>
        <svg viewBox="0 0 29 29" fill="none" stroke="currentColor"><circle cx="14.5" cy="14.5" r="13.5" stroke-dasharray="2 2"/><ellipse cx="10.5" cy="13.5" rx="2" ry="3" fill="currentColor" stroke="none"/><ellipse cx="18.5" cy="13.5" rx="2" ry="3" fill="currentColor" stroke="none"/></svg>
        <strong>${$("#contact p").textContent}</strong>
        <span>Sign up to join the waitlist</span>
      </a>
      <ul class="links">${LINKS.filter(([label]) => label === "Source" || label === "Issues").map(([label, url]) => `<li><a class="arrow" href="${url}">${label}</a></li>`).join("")}</ul>
    </div>`);
  last.append(footer());
  const project = el(`
    <section class="ov project" aria-label="Feature" inert>
      <button class="project-close" type="button">Close</button>
      <div class="project-body">
        <div><small>Feature</small><h3></h3></div>
        <div><small>Info</small><p></p></div>
        <div><small>Uses</small><ul></ul></div>
        <div class="thumbs"></div>
        <button class="project-sound" type="button" hidden>Sound on</button>
      </div>
    </section>`);
  const scenes = [intro, work, ...stories, last];
  document.body.append(...scenes, project);

  const PATH = [[0, 0], [0.2, 0.25], [0.45, 0.25], [1, 1]];
  const toScene = (v) => {
    const i = PATH.findIndex(([at]) => v <= at);
    if (i <= 0) return PATH[0][1];
    const [a, pa] = PATH[i - 1], [b, pb] = PATH[i];
    return pa + (pb - pa) * ((v - a) / (b - a));
  };
  const sceneName = (v) => v < 0.16 ? "intro" : v > 0.19 && v < 0.46 ? "work" : v > 0.58 && v < 0.7 ? "about" : v > 0.78 && v < 0.9 ? "who" : v > 0.96 ? "last" : "between";
  const activeAt = (v) => Math.max(0, Math.min(items.length - 1, Math.floor((v - 0.2) / 0.25 * items.length)));
  const centre = (i) => 0.2 + (i + 0.5) * 0.25 / items.length;
  const KEY_STOPS = [0, ...items.map((_, i) => centre(i)), 0.633, 0.817, 1];
  const carouselAt = (v) => Math.max(0, Math.min(items.length - 1, (v - 0.2) / 0.25 * items.length - 0.5));

  let target = 0, current = 0, active = -1, open = null, running = false;
  const buttons = $$("button", work);
  const player = el(`<dialog class="film-player" aria-label="Friday in a minute"><video controls playsinline></video><button type="button" class="film-close">Close</button></dialog>`);
  const playerVideo = $("video", player);
  document.body.append(player);
  const closePlayer = () => { player.close(); playerVideo.pause(); playerVideo.removeAttribute("src"); playerVideo.load(); };
  $(".film-close", player).addEventListener("click", closePlayer);
  player.addEventListener("click", (event) => { if (event.target === player) closePlayer(); });
  player.addEventListener("cancel", (event) => { event.preventDefault(); closePlayer(); });

  const syncInert = (name) => {
    const locked = open !== null;
    work.inert = locked || name !== "work";
    stories[0].inert = locked || name !== "about";
    stories[1].inert = locked || name !== "who";
    last.inert = locked || name !== "last";
  };

  const paint = () => {
    const name = sceneName(current);
    if (document.body.dataset.scene !== name) {
      document.body.dataset.scene = name;
      syncInert(name);
    }
    const next = activeAt(current);
    if (next !== active) {
      active = next;
      buttons.forEach((button, i) => button.setAttribute("aria-current", String(i === active)));
    }
    scene?.setActiveScreen(carouselAt(current));
    scene?.setProgress(toScene(current));
    const lift = Math.min(current / 0.14, 1);
    intro.style.setProperty("--lift", (lift * innerHeight * 0.45).toFixed(1));
    intro.style.setProperty("--fade", (1 - lift).toFixed(3));
  };
  const frame = () => {
    const delta = target - current;
    if (Math.abs(delta) < 0.0004) { current = target; paint(); running = false; return; }
    current += reduced ? delta : delta * 0.085;
    paint();
    requestAnimationFrame(frame);
  };
  const go = (v) => {
    target = Math.max(0, Math.min(1, v));
    if (!running) { running = true; requestAnimationFrame(frame); }
  };
  const blocked = () => open !== null || html.hasAttribute("data-menu-open");
  let settle = null, gesture = null;
  const lastIdx = items.length - 1;
  const inWork = (v) => v >= 0.2 && v <= 0.45;
  const slotAt = (v) => (v - 0.2) / 0.25 * items.length - 0.5;
  const move = (delta) => {
    gesture ??= { anchor: inWork(target) ? Math.round(carouselAt(target)) : null };
    go(target + delta);
  };
  const settleSoon = () => {
    clearTimeout(settle);
    settle = setTimeout(() => {
      const { anchor } = gesture ?? { anchor: null };
      settle = null;
      gesture = null;
      if (blocked() || !inWork(target)) return;
      const slot = slotAt(target), moved = anchor === null ? 0 : slot - anchor;
      const next = anchor === null || Math.abs(moved) >= 1 ? Math.round(slot) : Math.abs(moved) < 0.08 ? anchor : anchor + Math.sign(moved);
      go(centre(Math.max(0, Math.min(lastIdx, next))));
    }, 160);
  };

  const show = (i) => {
    const item = items[i];
    open = i;
    $("h3", project).textContent = item.title;
    $("p", project).textContent = item.info;
    $("ul", project).innerHTML = item.uses.map((use) => `<li>${use}</li>`).join("");
    const soundButton = $(".project-sound", project);
    soundButton.hidden = !item.sound;
    soundButton.dataset.src = item.sound;
    $(".thumbs", project).innerHTML = item.images.map((src, n) => `<button type="button" aria-label="Image ${n + 1} of ${item.images.length}" aria-current="${n === 0}"><img src="${src}" alt=""></button>`).join("");
    html.dataset.open = "";
    scenes.forEach((overlay) => { overlay.inert = true; });
    project.inert = false;
    go(centre(i));
    scene?.setOpenScreen(i);
    $(".project-close", project).focus();
  };
  const close = () => {
    if (open === null) return;
    const from = buttons[open];
    open = null;
    delete html.dataset.open;
    syncInert(sceneName(current));
    project.inert = true;
    scene?.setOpenScreen(null);
    from.focus();
  };

  buttons.forEach((button, i) => button.addEventListener("click", () => show(i)));
  $(".project-close", project).addEventListener("click", close);
  const playFilm = () => {
    const src = $(".project-sound", project).dataset.src;
    if (!src || player.open) return;
    playerVideo.src = src;
    player.showModal();
    playerVideo.play().catch(() => {});
  };
  $(".project-sound", project).addEventListener("click", playFilm);
  addEventListener("click", (event) => {
    if (open === null || !items[open].sound || event.target.closest("button, a, dialog")) return;
    playFilm();
  });
  $(".thumbs", project).addEventListener("click", (event) => {
    const thumb = event.target.closest("button");
    if (!thumb) return;
    const all = $$("button", thumb.parentElement);
    all.forEach((other) => other.setAttribute("aria-current", String(other === thumb)));
    scene?.setOpenImage(all.indexOf(thumb));
  });
  $("button", last).addEventListener("click", () => go(0));

  addEventListener("wheel", (event) => {
    event.preventDefault();
    if (blocked()) return;
    move(event.deltaY / (innerHeight * 17));
    settleSoon();
  }, { passive: false });

  let touchY = null;
  addEventListener("touchstart", (event) => {
    touchY = event.touches[0].clientY;
    clearTimeout(settle);
    settle = null;
    gesture = null;
  }, { passive: true });
  addEventListener("touchmove", (event) => {
    if (touchY === null || blocked()) return;
    const y = event.touches[0].clientY;
    move((touchY - y) / (innerHeight * 4.9));
    touchY = y;
  }, { passive: true });
  addEventListener("touchend", settleSoon, { passive: true });

  addEventListener("keydown", (event) => {
    if (blocked() || event.target.closest("input, textarea, select") || (event.key === " " && event.target.closest("a, button"))) return;
    const forward = ["ArrowDown", "PageDown", " "].includes(event.key), back = ["ArrowUp", "PageUp"].includes(event.key);
    if (forward) go(KEY_STOPS.find((stop) => stop > target + 0.005) ?? 1);
    else if (back) go(KEY_STOPS.findLast((stop) => stop < target - 0.005) ?? 0);
    else if (event.key === "Home") go(0);
    else if (event.key === "End") go(1);
    else return;
    event.preventDefault();
  });

  return {
    screens: items.map(({ id, images, video }) => ({ id, images, video })),
    start: paint,
    close,
  };
}
