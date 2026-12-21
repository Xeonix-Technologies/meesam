import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { AuthShell } from "@/components/AuthShell";
import { signupInvite, signupOpen } from "@/lib/signup";
import { SignupClosed } from "@/components/SignupClosed";

export const dynamic = "force-dynamic";

/** Create account → "Who are you?" (Owner 3.1 / Agency 3.1). */
export default async function WhoAreYou({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ email?: string; invite?: string }> }) {
  const { locale } = await params;
  const { email, invite } = await searchParams;
  // an agency's invitation carries the invited address, so the owner signs up with the address the request waits for
  // a System Administrator's invitation opens these pages for its address while sign-up is closed (migration 0245)
  const invited = !signupOpen() && isLocale(locale) ? await signupInvite(invite) : null;
  const q = invited ? `?invite=${encodeURIComponent(invite ?? "")}` : email ? `?email=${encodeURIComponent(email)}` : "";
  if (!isLocale(locale)) notFound();
  if (!signupOpen() && !invited) return <SignupClosed locale={locale} path="/create-account" />;
  const t = translator(locale);
  const kinds = email && !invited ? (["individual", "company"] as const) : (["individual", "company", "agency"] as const);
  return (
    <AuthShell locale={locale} path="/create-account" title={t("who.title")} wide>
      <p className="lead">{t(invited ? "who.leadStaffInvite" : email ? "who.leadInvited" : "who.lead")}</p>
      <div className="choices">
        {kinds.map((k) => (
          <Link key={k} href={`/${locale}/create-account/${k}${q}`} className="choice">
            <strong>{t(`who.${k}.title`)}</strong>
            <span>{t(`who.${k}.body`)}</span>
          </Link>
        ))}
      </div>
      <p className="muted">{t("who.haveAccount")} <Link href={`/${locale}/login`}>{t("nav.login")}</Link></p>
    </AuthShell>
  );
}
