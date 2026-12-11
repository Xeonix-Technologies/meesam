import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";

/** The page background a login chose on Settings (migration 0200; Founder, 11 Dec 2026): Meesam's default, or white. */
export type Appearance = "default" | "white";

export async function myAppearance(s: Session): Promise<Appearance> {
  try {
    const r = (await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`SELECT core.fn_appearance_mine() AS a`))) as unknown as Array<{ a: string | null }>;
    return r[0]?.a === "white" ? "white" : "default";
  } catch {
    return "default";
  }
}

export async function setAppearance(s: Session, a: Appearance): Promise<void> {
  await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`SELECT core.fn_appearance_set(${a})`));
}
