import { notFound, redirect } from "next/navigation";
import { isLocale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { openExistingDraft } from "@/lib/intake";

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
  const { id, choice } = await openExistingDraft(session);
  redirect(`/${locale}/records/new/${id}/${choice ? 1 : 5}`);
}
