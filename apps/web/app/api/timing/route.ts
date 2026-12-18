import { sql } from "drizzle-orm";
import { withRole } from "@meesam/db";
import { db } from "@/lib/db";
import { getSession } from "@/lib/session";

export const dynamic = "force-dynamic";

/**
 * A page reports that it took longer than expected (migration 0224; Founder, 16 Dec 2026). Only a signed-in person's
 * page is listened to, a few times an hour each; the database keeps the report only when the time is over the
 * expected one and the address carries no number or identifier. The answer is always empty: the page learns nothing.
 */
export async function POST(req: Request) {
  const done = new Response(null, { status: 204 });
  try {
    const session = await getSession();
    if (!session) return done;
    const raw = await req.text();
    if (raw.length > 400) return done;
    const b = JSON.parse(raw) as { path?: unknown; ms?: unknown; nav?: unknown };
    if (typeof b.path !== "string" || typeof b.ms !== "number" || (b.nav !== "open" && b.nav !== "move")) return done;
    await withRole(db(), "meesam_app", async (tx) => {
      const ok = (await tx.execute(sql`SELECT platform.fn_rate_hit(${`timing:${session.userId}`}, 30, interval '1 hour') AS ok`)) as unknown as Array<{ ok: boolean }>;
      if (!ok[0]?.ok) return;
      await tx.execute(sql`SELECT platform.fn_page_slow_add(${b.path as string}, ${Math.round(b.ms as number)}::int, ${b.nav as string})`);
    });
  } catch (e) {
    console.error(JSON.stringify({ level: "warn", at: "timing", message: (e as Error).message }));
  }
  return done;
}
