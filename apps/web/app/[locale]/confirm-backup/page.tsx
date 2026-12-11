import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { AuthShell } from "@/components/AuthShell";
import { confirmBackup } from "@/lib/backup";

export const dynamic = "force-dynamic";

/** The link from the "confirm your backup address" e-mail (migration 0196): single use, seven days. */
export default async function ConfirmBackup({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ token?: string }> }) {
  const { locale } = await params;
  const { token } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const ok = token ? await confirmBackup(token).catch(() => false) : false;
  const key = ok ? "ok" : "bad";
  return (
    <AuthShell locale={locale} path="/confirm-backup" title={t(`confirmBackup.${key}.title`)}>
      <p>{t(`confirmBackup.${key}.body`)}</p>
      <p><Link href={`/${locale}/login`} className="button">{t("nav.login")}</Link></p>
    </AuthShell>
  );
}
