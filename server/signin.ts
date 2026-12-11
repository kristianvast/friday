export type FirebaseConfig = {
  readonly apiKey: string;
  readonly authDomain: string;
  readonly projectId: string;
};

export const download = "https://friday.vastveit.dev/download/Friday.dmg";
export const font = `data:font/woff2;base64,${Buffer.from(await Bun.file(new URL("./Doto-latin.woff2", import.meta.url)).arrayBuffer()).toString("base64")}`;
export const eyes = `<svg viewBox="0 0 29 29" fill="none" stroke="currentColor" aria-hidden="true"><circle cx="14.5" cy="14.5" r="13.5" stroke-dasharray="2 2"/><ellipse cx="10.5" cy="13.5" rx="2" ry="3" fill="currentColor" stroke="none"/><ellipse cx="18.5" cy="13.5" rx="2" ry="3" fill="currentColor" stroke="none"/></svg>`;

export function signInPage(config: FirebaseConfig, api: string) {
  const nonce = crypto.randomUUID();
  const settings = JSON.stringify(config).replaceAll("<", "\\u003c");
  return new Response(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sign in to Friday</title>
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect width='32' height='32' rx='9' fill='%23000'/%3E%3Cellipse cx='11.5' cy='16' rx='3.6' ry='5' fill='%23fff'/%3E%3Cellipse cx='20.5' cy='16' rx='3.6' ry='5' fill='%23fff'/%3E%3Ccircle cx='12.5' cy='16' r='1.6'/%3E%3Ccircle cx='21.5' cy='16' r='1.6'/%3E%3C/svg%3E">
<style nonce="${nonce}">
@font-face { font-family: "Doto"; src: url("${font}") format("woff2"); font-weight: 100 900; font-display: swap; }
:root { --bg: #050505; --ink: #fff; --dim: rgb(255 255 255 / .6); --line: rgb(255 255 255 / .5); --ok: #adfaa7; --bad: #ff9a8a; --glow: 0 0 .375rem rgb(230 230 230 / .7); color-scheme: dark; }
*, *::before, *::after { box-sizing: border-box; }
html { font-size: clamp(15px, 1.2037vw, 24px); background: var(--bg); -webkit-text-size-adjust: 100%; }
body { margin: 0; min-height: 100dvh; display: grid; place-items: center; padding: 2rem 1.2rem; background: var(--bg); color: var(--ink); font: 400 1rem/1.5 "Doto", ui-monospace, SFMono-Regular, Menlo, monospace; text-transform: uppercase; -webkit-font-smoothing: antialiased; caret-color: var(--ok); }
::selection { background: var(--ink); color: #000; }
h1, p { margin: 0; }
a { color: inherit; text-decoration: none; }
button { font: inherit; color: inherit; text-transform: inherit; background: none; border: 0; padding: 0; cursor: pointer; }
:focus-visible { outline: 1px solid var(--ink); outline-offset: .25rem; }
[hidden] { display: none !important; }
main { width: min(29.4rem, 100%); display: grid; justify-items: center; gap: 2.2rem; }
.mark { width: 2.4rem; color: #e6e6e6; filter: drop-shadow(0 0 .3rem rgb(230 230 230 / .6)); }
h1 { font-size: 2.15rem; font-weight: 900; line-height: 1.1; text-align: center; text-shadow: var(--glow); }
.card { position: relative; width: 100%; display: grid; gap: 1.6rem; padding: 3rem 2.8rem 2.6rem; border: 1px solid var(--line); border-radius: 3.2rem / 2.6rem; }
.note { font-size: .75rem; font-weight: 700; line-height: 1.2; color: var(--dim); text-align: center; }
.note[data-kind="ok"] { color: var(--ok); }
.note[data-kind="bad"] { color: var(--bad); }
.primary { display: flex; justify-content: center; align-items: center; gap: .6rem; width: 100%; min-height: 2.2rem; padding: .5rem .8rem; background: var(--ink); color: #000; border-radius: .3rem; font-size: .875rem; font-weight: 900; line-height: 1; }
.primary::before { content: ">"; }
.primary::after { content: "<"; }
.primary:active { background: #cfcfcf; }
.primary:disabled { background: #8a8a8a; cursor: default; }
.ghost { justify-self: center; display: flex; gap: .4rem; align-items: center; min-height: 2.2rem; font-size: .875rem; font-weight: 700; }
.ghost::before { content: ">"; color: rgb(255 255 255 / .5); }
.ghost:disabled { opacity: .5; cursor: default; }
form:not([hidden]), #signed:not([hidden]), #invites:not([hidden]), #plan:not([hidden]) { display: grid; gap: 1rem; }
#sent { margin: 0; padding: 0; list-style: none; display: grid; gap: .5rem; font-size: .75rem; font-weight: 700; }
#sent li { display: flex; justify-content: space-between; gap: 1rem; text-transform: none; }
#sent li span:last-child { color: var(--dim); text-transform: uppercase; }
#sent li[data-joined] span:last-child { color: var(--ok); }
.or { display: flex; align-items: center; gap: .9rem; font-size: .75rem; font-weight: 900; color: var(--dim); }
.or::before, .or::after { content: ""; flex: 1; border-top: 1px dashed var(--line); }
label { display: grid; gap: .45rem; font-size: .75rem; font-weight: 700; line-height: 1.1; color: var(--dim); }
input { width: 100%; min-height: 2rem; padding: .2rem 0; font: inherit; font-weight: 400; color: var(--ink); background: none; border: 0; border-bottom: 1px solid var(--line); border-radius: 0; text-transform: none; }
input::placeholder { color: rgb(255 255 255 / .45); }
input:focus-visible { outline: none; border-bottom-color: var(--ink); box-shadow: 0 1px 0 var(--ink); }
.back { font-size: .75rem; font-weight: 700; color: var(--dim); }
.back::before { content: "< "; }
@media (hover: hover) { .primary:not(:disabled):hover { box-shadow: var(--glow); } .ghost:not(:disabled):hover, .back:hover { text-shadow: var(--glow); color: var(--ink); } }
@media (max-width: 40rem) { .card { padding: 2.6rem 1.4rem 2.4rem; border-radius: 2.4rem; } .primary, .ghost { min-height: 2.95rem; } input { min-height: 2.95rem; font-size: 1.07rem; } .note, label { font-size: .87rem; } }
</style>
</head>
<body>
<main>
<span class="mark">${eyes}</span>
<h1 id="heading">Sign in to Friday</h1>
<section class="card">
<p id="status" class="note" role="status">Waking up…</p>
<button type="button" id="google" class="primary" disabled>Continue with Google</button>
<a class="ghost" id="download-guest" href="${download}" download hidden>Download for Mac without signing in</a>
<form id="form">
<p class="or">or</p>
<label for="email">Email address<input id="email" type="email" autocomplete="email" inputmode="email" placeholder="you@example.com" required></label>
<button id="email-submit" class="ghost" disabled>Email me a sign-in link</button>
</form>
<div id="signed" hidden>
<p id="access" class="note"></p>
<button type="button" id="open" class="primary" hidden>Open Friday</button>
<a class="primary" id="download" href="${download}" hidden>Download for Mac</a>
<section id="plan" hidden>
<p class="or">Plan</p>
<p id="plan-now" class="note"></p>
<p id="plan-offer" class="note" hidden>Plus gives five times the coding of Free. Ultra gives five times Plus.</p>
<button type="button" id="plus" class="primary" hidden></button>
<button type="button" id="ultra" class="ghost" hidden></button>
<button type="button" id="manage" class="ghost" hidden>Manage billing</button>
<p id="plan-status" class="note" role="status"></p>
</section>
<section id="invites" hidden>
<p class="or">Invites</p>
<p id="left" class="note"></p>
<ul id="sent"></ul>
<form id="invite">
<label for="invitee">Invite a friend<input id="invitee" type="email" autocomplete="off" inputmode="email" placeholder="friend@example.com" required></label>
<button id="invite-submit" class="ghost">Send invite</button>
</form>
<p id="invite-status" class="note" role="status"></p>
</section>
<button type="button" id="signout" class="ghost">Sign out</button>
</div>
</section>
<a class="back" href="https://friday.vastveit.dev/">friday.vastveit.dev</a>
</main>
<script nonce="${nonce}" type="module">
const config = ${settings};
const api = ${JSON.stringify(api)};
const $ = (selector) => document.querySelector(selector);
const [status, google, guestDownload, form, email, submit, signed, access, open, getApp, out, heading, invites, left, sentList, inviteForm, invitee, inviteSubmit, inviteStatus,
  plan, planNow, planOffer, plusButton, ultraButton, manage, planStatus] =
  ["#status", "#google", "#download-guest", "#form", "#email", "#email-submit", "#signed", "#access", "#open", "#download", "#signout",
   "#heading", "#invites", "#left", "#sent", "#invite", "#invitee", "#invite-submit", "#invite-status",
   "#plan", "#plan-now", "#plan-offer", "#plus", "#ultra", "#manage", "#plan-status"].map($);
const query = new URLSearchParams(location.search);
const state = query.get("state") ?? "";
const fromApp = /^[a-f0-9]{64}$/.test(state);
const emailSlot = "friday.email";
const here = location.pathname + (fromApp ? "?" + new URLSearchParams({ state }) : "");
const begin = async () => {
  if (!config.apiKey || !config.authDomain || !config.projectId) {
    status.textContent = "Friday sign-in is not configured.";
    return;
  }
  if (state && !fromApp) {
    status.textContent = "Start sign-in from the Friday app.";
    return;
  }
  const { initializeApp } = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js");
  const sdk = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js");
  const auth = sdk.getAuth(initializeApp(config));
  await sdk.setPersistence(auth, sdk.browserLocalPersistence);
  await auth.authStateReady();
  const complete = sdk.isSignInWithEmailLink(auth, location.href);
  const showSigned = () => {
    google.hidden = guestDownload.hidden = form.hidden = true;
    signed.hidden = false;
  };
  const handoff = (user) => {
    const callback = new URL("friday://auth");
    callback.searchParams.set("refresh_token", user.refreshToken);
    callback.searchParams.set("email", user.email ?? "");
    callback.searchParams.set("state", state);
    status.textContent = "Signed in. If Friday didn’t open, use the button below.";
    open.textContent = "Open Friday";
    open.onclick = () => location.assign(callback.href);
    location.assign(callback.href);
  };
  const call = async (user, path, body, method = "POST") => {
    const reply = await fetch(api + path, {
      method,
      headers: { authorization: "Bearer " + await user.getIdToken(), ...(body ? { "content-type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(15000),
    });
    const data = await reply.json().catch(() => ({}));
    if (!reply.ok) throw new Error(data.error?.message ?? "");
    return data;
  };
  const showInvites = (list) => {
    left.textContent = list.left === null ? "Unlimited invites" : list.left === 1 ? "1 invite left" : list.left + " invites left";
    sentList.replaceChildren(...list.sent.map((entry) => {
      const row = document.createElement("li");
      const name = document.createElement("span");
      const state = document.createElement("span");
      name.textContent = entry.email;
      state.textContent = entry.joined ? "Joined" : "Invited";
      if (entry.joined) row.dataset.joined = "";
      row.append(name, state);
      return row;
    }));
    inviteForm.hidden = list.left === 0;
    invites.hidden = false;
  };
  const loadInvites = async (user) => {
    try {
      showInvites(await call(user, "/v1/invites"));
    } catch {
      invites.hidden = false;
      inviteForm.hidden = true;
      inviteStatus.dataset.kind = "bad";
      inviteStatus.textContent = "Couldn’t load your invites. Reload to try again.";
    }
    inviteForm.onsubmit = async (event) => {
      event.preventDefault();
      inviteSubmit.disabled = true;
      delete inviteStatus.dataset.kind;
      try {
        const address = invitee.value.trim();
        showInvites(await call(user, "/v1/invites/send", { email: address }));
        invitee.value = "";
        inviteStatus.dataset.kind = "ok";
        inviteStatus.textContent = "Invite sent to " + address + ".";
      } catch (error) {
        inviteStatus.dataset.kind = "bad";
        inviteStatus.textContent = error.message || "Couldn’t send the invite. Try again.";
      } finally { inviteSubmit.disabled = false; }
    };
  };
  const usd = (micro) => "$" + (micro / 1e6).toFixed(2);
  const loadPlan = async (user) => {
    plan.hidden = false;
    if (query.get("billing") === "done") {
      planStatus.dataset.kind = "ok";
      planStatus.textContent = "Thanks! Your plan updates in a few seconds.";
    }
    try {
      const info = await call(user, "/v1/plan", undefined, "GET");
      planNow.textContent = { free: "Free", plus: "Plus", ultra: "Ultra" }[info.plan] + " · " + usd(info.used) + " of " + usd(info.budget) +
        " today · " + usd(info.coding.used) + " of " + usd(info.coding.budget) + " coding this week";
      if (!info.purchasable) return;
      const paid = info.plan !== "free";
      const trial = info.trial ? ", first month free" : "";
      plusButton.textContent = "Plus $" + info.prices.plus + "/mo" + trial;
      ultraButton.textContent = "Ultra $" + info.prices.ultra + "/mo" + trial;
      plusButton.hidden = ultraButton.hidden = planOffer.hidden = paid;
      manage.hidden = !paid;
      const go = (key) => async () => {
        plusButton.disabled = ultraButton.disabled = manage.disabled = true;
        try {
          location.assign((await call(user, "/v1/plan", { plan: key })).url);
        } catch (error) {
          planStatus.dataset.kind = "bad";
          planStatus.textContent = error.message || "Couldn’t open billing. Try again.";
          plusButton.disabled = ultraButton.disabled = manage.disabled = false;
        }
      };
      plusButton.onclick = go("plus");
      ultraButton.onclick = go("ultra");
      manage.onclick = go(info.plan);
    } catch {
      planStatus.dataset.kind = "bad";
      planStatus.textContent = "Couldn’t load your plan. Reload to try again.";
    }
  };
  const welcome = async (user) => {
    heading.textContent = document.title = "Your Friday account";
    status.textContent = "Signed in as " + (user.email ?? "you") + ".";
    getApp.hidden = false;
    access.textContent = "Checking Friday Cloud access…";
    delete access.dataset.kind;
    let approved = false;
    try {
      approved = (await call(user, "/v1/access")).access === "approved";
      access.dataset.kind = approved ? "ok" : "";
      access.textContent = approved
        ? "You have Friday Cloud. Install Friday, open it and choose Sign in."
        : "You’re on the Friday Cloud list. We’ll email you when you’re in. Until then Friday runs on your own Google Cloud project.";
    } catch {
      access.dataset.kind = "bad";
      access.textContent = "Couldn’t check Friday Cloud access. Reload to try again.";
    }
    await loadPlan(user);
    if (approved) await loadInvites(user);
  };
  const finish = async (user) => {
    showSigned();
    if (fromApp) handoff(user);
    else await welcome(user);
  };
  const busy = (value) => {
    google.disabled = value;
    submit.disabled = value;
  };
  out.onclick = async () => {
    await sdk.signOut(auth);
    location.replace(here);
  };
  if (auth.currentUser && !complete) {
    showSigned();
    if (fromApp) {
      status.textContent = "Signed in as " + (auth.currentUser.email ?? "you") + ".";
      open.textContent = "Continue as " + (auth.currentUser.email ?? "this account");
      open.hidden = false;
      open.onclick = () => handoff(auth.currentUser);
    } else {
      await welcome(auth.currentUser);
    }
    return;
  }
  open.hidden = !fromApp;
  google.hidden = complete;
  guestDownload.hidden = fromApp || complete;
  google.onclick = async () => {
    busy(true);
    try {
      await finish((await sdk.signInWithPopup(auth, new sdk.GoogleAuthProvider())).user);
    } catch {
      status.textContent = "Google sign-in didn’t finish. Try again.";
    } finally { busy(false); }
  };
  const completeLink = async () => {
    busy(true);
    try {
      const credential = await sdk.signInWithEmailLink(auth, email.value, location.href);
      try { localStorage.removeItem(emailSlot); } catch {}
      history.replaceState(null, "", here);
      await finish(credential.user);
    } catch {
      status.textContent = "Couldn’t use that link. It may be used or expired; ask for a new one.";
    } finally { busy(false); }
  };
  form.onsubmit = async (event) => {
    event.preventDefault();
    if (complete) return completeLink();
    busy(true);
    try {
      const reply = await fetch(api + "/v1/email-link", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(fromApp ? { email: email.value, state } : { email: email.value }),
        signal: AbortSignal.timeout(20000),
      });
      const body = await reply.json().catch(() => ({}));
      if (!reply.ok) throw new Error(body.error?.message ?? "");
      try { localStorage.setItem(emailSlot, email.value.trim().toLowerCase()); } catch {}
      status.textContent = "Check your inbox for the sign-in link.";
    } catch (error) {
      status.textContent = error.message || "Couldn’t send the sign-in link. Try again.";
    } finally { busy(false); }
  };
  if (complete) {
    let saved = "";
    try { saved = localStorage.getItem(emailSlot) ?? ""; } catch {}
    email.value = saved;
    form.querySelector(".or").hidden = true;
    submit.textContent = "Finish signing in";
    status.textContent = saved ? "Signing you in…" : "Confirm the email address you asked for the link with.";
    if (saved) return completeLink();
  } else {
    status.textContent = fromApp ? "Sign in to connect Friday on this Mac." : "Sign in to manage Friday Cloud access and invites.";
  }
  busy(false);
};
begin().catch(() => { status.textContent = "Couldn’t load Friday sign-in. Reload to try again."; });
</script>
</body>
</html>`, {
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "cross-origin-opener-policy": "same-origin-allow-popups",
      "x-content-type-options": "nosniff",
      "content-security-policy": `base-uri 'none'; frame-ancestors 'none'; object-src 'none'; form-action 'none'; script-src 'nonce-${nonce}' https://www.gstatic.com https://apis.google.com https://www.google.com https://www.recaptcha.net; style-src 'nonce-${nonce}'`,
    },
  });
}
