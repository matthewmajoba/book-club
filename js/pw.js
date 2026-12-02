// Password boxes, shared by the welcome page (starting a club) and the club page (joining, signing in,
// picking a new password). Dots while you type, a Show button to check what you typed.

export const PW_MIN = 8;
export const PW_RULES = `At least ${PW_MIN} characters. Two or three silly words are easy to remember and hard to guess (like "soggy waffle tuesday").`;

// a few passwords people guess first; the database turns away a longer list
const COMMON = new Set(["password", "password1", "12345678", "123456789", "1234567890", "qwertyui", "qwertyuiop",
  "iloveyou", "bookclub", "abcdefgh", "11111111", "00000000", "letmein1", "sunshine", "princess", "football", "baseball", "welcome1"]);

// <span class="pw"><input type=password><button>Show</button></span>
export function pwField({ id, placeholder = "", autocomplete = "new-password" } = {}) {
  const inp = document.createElement("input");
  Object.assign(inp, { type: "password", placeholder, autocomplete, maxLength: 60, spellcheck: false });
  inp.setAttribute("autocapitalize", "off");
  if (id) inp.id = id;
  const show = document.createElement("button");
  Object.assign(show, { type: "button", className: "pw-show", textContent: "Show" });
  show.setAttribute("aria-pressed", "false");
  show.addEventListener("click", () => {
    const on = inp.type === "password";
    inp.type = on ? "text" : "password";
    show.textContent = on ? "Hide" : "Show";
    show.setAttribute("aria-pressed", String(on));
    inp.focus();
  });
  const wrap = document.createElement("span");
  wrap.className = "pw";
  wrap.append(inp, show);
  return { wrap, input: inp };
}

// what's wrong with a new password ("" if nothing); `name` is the person's name in the club
// (passwords ignore capitals and punctuation, same as the database: "Soggy Waffle!" = "soggy waffle")
export function checkNewPassword(pw, again, name = "") {
  const norm = pw.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim(), flat = norm.replace(/ /g, "");
  if (norm.length < PW_MIN) return `Your password needs at least ${PW_MIN} letters or numbers.`;
  if (COMMON.has(flat) || /^(.)\1+$/.test(flat)) return "That password is too easy to guess. Try two or three silly words.";
  if (name && flat === name.toLowerCase().replace(/[^a-z0-9]/g, "")) return "Your password can't just be your name.";
  if (pw.trim().toLowerCase() !== again.trim().toLowerCase()) return "The two passwords don't match.";
  return "";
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
