// Password boxes, shared by the welcome page (starting a club) and the club page (joining, signing in,
// picking a new password). Dots while you type, a Show button to check what you typed, and for a new
// password a checklist that ticks off each rule as you type plus a strength bar.
//
// The rules (the database checks the same ones in private.set_code):
//   at least 10 characters, a capital letter, a lowercase letter, a number,
//   not a password people guess first (password, Summer2024, Bookclub1, ...), and not including your name.
// Passwords are exact: capitals count. Spaces at the very start or end are ignored.

export const PW_MIN = 10, PW_MAX = 64;

// words that make a password easy to guess, even with numbers stuck on (Password1, Summer2024!, B00kclub)
const WEAK_WORDS = new Set(("password passw pass qwerty qwertyuiop asdf asdfgh asdfghjkl zxcv zxcvbn abc abcd abcde abcdef " +
  "abcdefg abcdefgh iloveyou love letmein welcome admin monkey dragon master hello login guest test secret changeme " +
  "sunshine princess football baseball soccer summer winter spring autumn fall book books bookclub reading reader " +
  "library god jesus").split(" "));
const flatOf = (p) => p.toLowerCase().replace(/[^a-z0-9]/g, "");
const leet = (s) => s.replace(/[013457]/g, (d) => ({ 0: "o", 1: "i", 3: "e", 4: "a", 5: "s", 7: "t" })[d]);

// is it on the easy-to-guess list?
export function tooEasy(pw) {
  const flat = flatOf(pw.trim());
  if (!flat) return false;
  const letters = flat.replace(/[0-9]/g, "");
  const core = flat.replace(/[0-9]+$/, "").replace(/^[0-9]+/, "");
  if (/^(.)\1+$/.test(flat) || /^[0-9]+$/.test(flat)) return true;
  return WEAK_WORDS.has(letters) || WEAK_WORDS.has(leet(core));
}
// does it have the person's name in it (Margaret1955, MyNameIsMargaret!)?
export function hasName(pw, name = "") {
  const nm = flatOf(name);
  return nm.length >= 3 && flatOf(pw).includes(nm);
}

export const RULES = [
  { text: `At least ${PW_MIN} characters`, ok: (p) => p.trim().length >= PW_MIN },
  { text: "A capital letter (A to Z)", ok: (p) => /[A-Z]/.test(p) },
  { text: "A lowercase letter (a to z)", ok: (p) => /[a-z]/.test(p) },
  { text: "A number (0 to 9)", ok: (p) => /[0-9]/.test(p) },
  { text: "Not an easy-to-guess password", ok: (p) => p.trim().length > 0 && !tooEasy(p) },
  { text: "Doesn't include your name", ok: (p, name) => p.trim().length > 0 && !hasName(p, name) },
];

// what's wrong with a new password ("" if nothing)
export function checkNewPassword(pw, again, name = "") {
  const p = pw.trim();
  if (p.length < PW_MIN) return `Your password needs at least ${PW_MIN} characters.`;
  if (p.length > PW_MAX) return `Keep your password under ${PW_MAX} characters.`;
  if (!/[A-Z]/.test(p)) return "Add a capital letter to your password.";
  if (!/[a-z]/.test(p)) return "Add a lowercase letter to your password.";
  if (!/[0-9]/.test(p)) return "Add a number to your password.";
  if (hasName(p, name)) return "Your password can't include your name. Try three words and a number, like Purple-Teapot-Garden-7.";
  if (tooEasy(p)) return "That password is too easy to guess. Try three words and a number, like Purple-Teapot-Garden-7.";
  if (p !== again.trim()) return "The two passwords don't match. Capital letters count.";
  return "";
}

// 0 = not yet, 1 = good (all the rules), 2 = strong, 3 = very strong
export function strength(pw, name = "") {
  const p = pw.trim();
  if (!RULES.every((r) => r.ok(p, name))) return 0;
  const symbol = /[^A-Za-z0-9]/.test(p);
  if (p.length >= 16 && symbol) return 3;
  if (p.length >= 14 || symbol) return 2;
  return 1;
}

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

// <span class="pw"><input type=password><button>Show</button></span>
export function pwField({ id, placeholder = "", autocomplete = "new-password", name } = {}) {
  const inp = document.createElement("input");
  Object.assign(inp, { type: "password", placeholder, autocomplete, maxLength: PW_MAX, spellcheck: false });
  inp.setAttribute("autocapitalize", "off");
  inp.setAttribute("autocorrect", "off");
  if (id) inp.id = id;
  if (name) inp.name = name;
  const show = el("button", "pw-show", "Show");
  show.type = "button";
  show.setAttribute("aria-pressed", "false");
  show.addEventListener("click", () => {
    const on = inp.type === "password";
    inp.type = on ? "text" : "password";
    show.textContent = on ? "Hide" : "Show";
    show.setAttribute("aria-pressed", String(on));
    inp.focus();
  });
  const wrap = el("span", "pw");
  wrap.append(inp, show);
  return { wrap, input: inp };
}

// the whole "make a password" box: rules checklist, strength bar, password twice, "they match"
export function newPasswordBox({ nameOf = () => "", ids = [] } = {}) {
  const p1 = pwField({ id: ids[0], name: "new-password", placeholder: "e.g. Purple-Teapot-Garden-7" });
  const p2 = pwField({ id: ids[1], name: "new-password-again", placeholder: "type it again" });
  const list = el("ul", "pw-rules");
  const items = RULES.map((r) => { const li = el("li", null, r.text); list.append(li); return li; });
  const bar = el("div", "pw-meter");
  for (let i = 0; i < 3; i++) bar.append(el("i"));
  const word = el("span", "pw-word");
  const meter = el("div", "pw-strength");
  meter.append(el("span", "pw-label", "Strength:"), bar, word);
  const match = el("span", "pw-match");
  match.setAttribute("aria-live", "polite");
  const WORDS = ["Too weak", "Good", "Strong", "Very strong"];
  const update = () => {
    const p = p1.input.value, name = nameOf();
    RULES.forEach((r, i) => items[i].classList.toggle("ok", r.ok(p, name)));
    const s = p ? strength(p, name) : -1;
    meter.dataset.s = String(s);
    word.textContent = s < 0 ? "" : WORDS[s];
    const a = p.trim(), b = p2.input.value.trim();
    match.className = "pw-match" + (b ? (a === b ? " ok" : " no") : "");
    match.textContent = !b ? "" : a === b ? "✓ They match" : "Doesn't match yet (capital letters count)";
  };
  p1.input.addEventListener("input", update);
  p2.input.addEventListener("input", update);
  update();

  const box = el("div", "pwbox");
  const lab = (text, field) => { const l = el("label", "fld", text); l.append(field); return l; };
  box.append(el("b", "pwh", "🔒 Make a password"),
    el("small", null, "Your password needs:"), list,
    lab("Password", p1.wrap), meter,
    lab("Type it again", p2.wrap), match,
    el("small", "pw-tip", "Easy to remember, hard to guess: three words and a number, like Purple-Teapot-Garden-7. Use a password you don't use anywhere else."));
  return {
    el: box, input: p1.input, update,
    value: () => p1.input.value.trim(),
    check: () => checkNewPassword(p1.input.value, p2.input.value, nameOf()),
  };
}

// After a sign-in or a brand-new password, ask the browser to remember it. Chrome and Edge show their
// "Save password?" bubble from this; Safari, iPhones and Firefox go by the <form> that was just
// submitted (a username box + a password box), which every sign-in and sign-up form here is.
export async function offerToSave(id, password, label = id) {
  try {
    if (window.PasswordCredential && navigator.credentials?.store) {
      await navigator.credentials.store(new window.PasswordCredential({ id, password, name: label }));
    }
  } catch { /* not supported or turned off: the browser's own form check still runs */ }
}
