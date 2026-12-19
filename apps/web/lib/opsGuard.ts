import { notFound } from "next/navigation";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";

/**
 * The console's pages a publication reviewer is not offered (Founder ruling 19 Dec 2026: a reviewer's side list holds
 * Verify marks, UAE pairs, Reading and the person's own login, nothing else). The watch operations lead only; anyone
 * else gets "not found", as for a page that does not exist.
 */
export async function leadOnly(): Promise<void> {
  const session = await getSession();
  if (!session || !(await staffRoles(session)).includes("watch_lead")) notFound();
}
