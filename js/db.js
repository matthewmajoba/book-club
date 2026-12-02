// The database connection + this browser's sign-in, shared by the welcome page and the club pages.
//
// Every browser that starts, joins or signs in to a club gets its own Supabase Auth user (an anonymous
// one for now; email sign-in can upgrade the same user later). Typing your name + secret code in a club
// links that user to your member there, and the database checks the link on every read and write.
// Just looking at the welcome page doesn't make a user.
import { createClient } from "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/+esm";
import { SUPABASE_URL, SUPABASE_ANON_KEY } from "./config.js";

export { SUPABASE_URL, SUPABASE_ANON_KEY };
export const sb = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storageKey: "bc_auth" },
});

export async function session() {
  const { data } = await sb.auth.getSession();
  return data.session || null;
}
export async function accessToken() {
  return (await session())?.access_token || null;
}

// make sure this browser has a user before it starts, joins or signs in to a club
export async function ensureUser() {
  const s = await session();
  if (s) return s;
  const { data, error } = await sb.auth.signInAnonymously();
  if (error) throw new Error(/rate|too many/i.test(error.message) ? "Too many sign-ins from here right now. Try again in a bit." : error.message);
  return data.session;
}

export async function rpc(fn, args) {
  const { data, error } = await sb.rpc(fn, args);
  if (error) throw error;
  return data;
}

const store = {
  get(k) { try { return localStorage.getItem(k); } catch { return null; } },
  del(k) { try { localStorage.removeItem(k); } catch { /* private mode */ } },
};

// A browser that was signed in to Book Club before there were many clubs has an old token.
// Move it over to the new sign-in (same member, no typing) and say which club it was.
export async function claimOldSession() {
  const old = store.get("bc_token");
  if (!old) return null;
  await ensureUser();
  const slug = await rpc("claim_old_session", { p_token: old });
  store.del("bc_token");
  store.del("bc_look");
  return slug;
}

export const errMsg = (e) => (e && (e.message || e.error)) || "Something went wrong.";
