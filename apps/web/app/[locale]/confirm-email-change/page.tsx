import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { AuthShell } from "@/components/AuthShell";
import { confirmEmailChange } from "@/lib/emailChange";

export const dynamic = "force-dynamic";

/** The link from the "confirm your new e-mail address" e-mail (migration 0240): single use, 24 hours. */
export default async function ConfirmEmailChange({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ token?: string }> }) {
  const { locale } = await params;
  const { token } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const ok = token ? await confirmEmailChange(token).catch(() => false) : false;
  const key = ok ? "ok" : "bad";
  return (
    <AuthShell locale={locale} path="/confirm-email-change" title={t(`confirmEmailChange.${key}.title`)}>
      <p>{t(`confirmEmailChange.${key}.body`)}</p>
      <p><Link href={`/${locale}/login`} className="button">{t("nav.login")}</Link></p>
    </AuthShell>
  );
}
