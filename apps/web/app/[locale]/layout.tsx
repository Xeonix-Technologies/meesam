import type { Metadata } from "next";
import type { ReactNode } from "react";
import { notFound } from "next/navigation";
import { isLocale, localeMeta, locales, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { myAppearance } from "@/lib/appearance";
import "../globals.css";

export function generateStaticParams() {
  return locales.map((locale) => ({ locale }));
}

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  if (!isLocale(locale)) return {};
  const t = translator(locale);
  return { title: `${t("brand")} — ${t("tagline")}`, description: t("tagline") };
}

export default async function LocaleLayout({ children, params }: { children: ReactNode; params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const meta = localeMeta[locale];
  // a signed-in login's own background is kept on every page it opens, the public ones too (Founder, 11 Dec 2026:
  // "I changed the background to white and when I went to the home page it was still the default")
  const session = await getSession().catch(() => null);
  const bg = session ? await myAppearance(session) : undefined;
  return (
    <html lang={meta.htmlLang} dir={meta.dir} data-bg={bg === "white" ? "white" : undefined}>
      <head>
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link rel="preconnect" href="https://fonts.gstatic.com" crossOrigin="anonymous" />
      </head>
      <body className="ms" dir={meta.dir}>
        {/* the test system says so on every page (Founder, 26 Dec 2026: "yes do so", after production was taken for staging); only where ENV_BAND=staging, never on production */}
        {process.env.ENV_BAND === "staging" ? <div className="env-band" role="note">{translator(locale)("envBand.staging")}</div> : null}
        {children}
      </body>
    </html>
  );
}
