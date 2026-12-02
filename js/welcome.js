// The welcome page (index.html): start a new club, or get back to the clubs this browser is in.
// User-written text only ever goes in with textContent, never as HTML.
import { sb, rpc, ensureUser, session, claimOldSession, errMsg } from "./db.js";
import { applyLook, lookOf } from "./look.js";
import { pwField, checkNewPassword, offerToSave, PW_RULES } from "./pw.js";

applyLook(lookOf(null));
const $ = (id) => document.getElementById(id);
function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null) continue;
    if (k === "class") e.className = v; else if (k === "vars") for (const [n, x] of Object.entries(v)) e.style.setProperty(n, x); else e.setAttribute(k, v);
  }
  for (const c of kids.flat()) if (c != null) e.append(c instanceof Node ? c : String(c));
  return e;
}

// ---------- the club's address, made from its name until you type your own ----------
$("addr-host").textContent = `${location.host}/`;
const nameIn = $("club-name"), slugIn = $("slug"), note = $("addr-note");
const slugify = (s) => s.toLowerCase().normalize("NFKD").replace(/[̀-ͯ]/g, "").replace(/&/g, " and ")
  .replace(/['’]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-+/, "").slice(0, 40).replace(/-+$/, "");
let slugTyped = false, checkT = 0, seq = 0;
function checkSlug() {
  clearTimeout(checkT);
  const s = slugIn.value, my = ++seq;
  note.className = "addr-note"; note.textContent = "";
  if (!s) return;
  if (!/^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$/.test(s)) { note.textContent = "3 to 40 letters, numbers and dashes."; return; }
  checkT = setTimeout(async () => {
    try {
      const free = await rpc("slug_free", { p_slug: s });
      if (my !== seq) return;
      note.className = "addr-note " + (free ? "free" : "taken");
      note.textContent = free ? `✓ ${location.host}/${s} is free. It's yours if you want it.` : "Another club has that address. Try a different one.";
    } catch { /* checked again when you press Start */ }
  }, 350);
}
nameIn.addEventListener("input", () => { if (!slugTyped) { slugIn.value = slugify(nameIn.value); checkSlug(); } });
slugIn.addEventListener("input", () => {
  const pos = slugIn.selectionStart;
  slugIn.value = slugIn.value.toLowerCase().replace(/\s+/g, "-").replace(/[^a-z0-9-]/g, "");
  slugIn.setSelectionRange(pos, pos);
  slugTyped = slugIn.value !== "";
  checkSlug();
});

// ---------- the password boxes (dots while you type, a Show button) ----------
const pw1 = pwField({ id: "code", placeholder: "e.g. soggy waffle tuesday" }), pw2 = pwField({ id: "code2", placeholder: "type it again" });
pw1.input.name = "new-password"; pw2.input.name = "new-password-again";
$("pw1").replaceWith(pw1.wrap); $("pw2").replaceWith(pw2.wrap);
$("pw-rules").textContent = PW_RULES;

// ---------- start the club ----------
$("start").addEventListener("submit", async (e) => {
  e.preventDefault();
  const err = $("err"), go = $("go");
  const code = $("code").value, code2 = $("code2").value;
  err.textContent = "";
  if (!nameIn.value.trim()) { err.textContent = "Give your club a name."; return nameIn.focus(); }
  if (!slugIn.value) { err.textContent = "Pick an address for your club."; return slugIn.focus(); }
  if (!$("your-name").value.trim()) { err.textContent = "Type your name."; return $("your-name").focus(); }
  const bad = checkNewPassword(code, code2, $("your-name").value);
  if (bad) { err.textContent = bad; return (/match/.test(bad) ? $("code2") : $("code")).focus(); }
  go.disabled = true; go.textContent = "Setting up the shelf...";
  try {
    await ensureUser();
    const r = await rpc("create_club", { p_club_name: nameIn.value, p_slug: slugIn.value, p_your_name: $("your-name").value, p_code: code });
    await offerToSave(r.member.name, code, `${r.member.name} · ${nameIn.value.trim()}`);
    location.href = `/${r.slug}`;
  } catch (x) {
    err.textContent = errMsg(x);
    go.disabled = false; go.textContent = "Start my book club";
  }
});

// ---------- the clubs this browser is signed in to ----------
(async function mine() {
  try {
    const slug = await claimOldSession(); // signed in before there were many clubs: straight to that club
    if (slug) { location.replace(`/${slug}`); return; }
  } catch { /* try again next visit */ }
  if (!(await session())) return;
  try {
    const clubs = await rpc("my_clubs");
    if (!clubs?.length) return;
    $("mine").replaceChildren(...clubs.map((c) => h("a", { href: `/${c.slug}` }, h("b", null, c.club_name),
      h("small", null, `signed in as ${c.name} · ${location.host}/${c.slug}`))));
    $("mine-win").hidden = false;
  } catch { /* the form still works */ }
})();

// ---------- the facts ticker ----------
(async function facts() {
  const el = $("facts");
  const { data } = await sb.from("facts").select("body");
  const pool = (data || []).map((f) => f.body);
  for (let i = pool.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [pool[i], pool[j]] = [pool[j], pool[i]]; }
  const list = pool.length ? pool.slice(0, 30) : ["Welcome to Book Club!"];
  el.replaceChildren(...list.flatMap((f, i) => (i ? [h("em", null, "❦"), f] : [f])));
  requestAnimationFrame(() => { el.style.animationDuration = Math.max(60, el.scrollWidth / 38) + "s"; });
})();
