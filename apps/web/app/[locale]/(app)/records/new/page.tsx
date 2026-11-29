import { notFound, redirect } from "next/navigation";
import { isLocale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "@/lib/db";
import { createDraft, saveDraftStep } from "@/lib/records";

export const dynamic = "force-dynamic";

/**
 * "Add existing trademark": opens a draft and goes to its first step. "Who manages it" is asked only where there is
 * a choice: an owner with an appointed agency. An agency, and an owner with no agency, have one possible answer, so
 * the draft takes it and starts at the certificate (Founder, 29 Nov 2026: "do we need who manages it?").
 */
export default async function NewRecord({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  const id = await createDraft(session, "existing");
  const choice = session.accountKind !== "agency_office" && ((await withAccount(db(), { accountId: session.accountId, userId: session.userId }, (tx) =>
    tx.execute(sql`SELECT 1 AS x FROM core.appointment a WHERE a.owner_account_id = ${session.accountId}::uuid AND a.status = 'accepted' AND a.ended_at IS NULL LIMIT 1`))) as unknown as unknown[]).length > 0;
  if (!choice) {
    await saveDraftStep(session, id, 1, { manager: "self", _one_manager: true });
    redirect(`/${locale}/records/new/${id}/5`);
  }
  redirect(`/${locale}/records/new/${id}/1`);
}
