import { sql } from "drizzle-orm";
import { withRole } from "@meesam/db";
import { db } from "./db";
import { sha256 } from "./session";

/**
 * Whether new accounts can be created in this environment (Founder ruling 23 Nov 2026: production keeps sign-up
 * closed until launch). A configuration value, SIGNUP: "open" opens it; unset or anything else keeps it closed, so a
 * new environment never opens by oversight. Signing in, invitations to an existing account and staff logins are not
 * affected.
 */
export const signupOpen = (): boolean => (process.env.SIGNUP ?? "").trim().toLowerCase() === "open";

/**
 * An invitation to open an account while sign-up is closed (migration 0245; Founder, 21 Dec 2026): the address a System
 * Administrator invited, when the link is still good; nothing when it is used, withdrawn, too old or not a link at all.
 */
export async function signupInvite(token: string | undefined | null): Promise<string | null> {
  const tok = (token ?? "").trim();
  if (!/^[A-Za-z0-9_-]{20,100}$/.test(tok)) return null;
  try {
    const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT platform.fn_signup_invite_peek(${sha256(tok)}) AS e`))) as unknown as Array<{ e: string | null }>;
    return r[0]?.e ?? null;
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "signup.invite", message: (e as Error).message }));
    return null;
  }
}

/** The account was created with the invited address: the link is spent. A failure is logged and loses nothing. */
export async function useSignupInvite(token: string, email: string): Promise<void> {
  try { await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT platform.fn_signup_invite_use(${sha256(token)}, ${email})`)); }
  catch (e) { console.error(JSON.stringify({ level: "error", at: "signup.invite.use", message: (e as Error).message })); }
}
