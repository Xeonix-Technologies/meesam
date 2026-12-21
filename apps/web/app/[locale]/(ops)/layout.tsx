import { PageTiming } from "@/components/PageTiming";
import { pageExpectedMs } from "@/lib/staff";
import Link from "next/link";
import { LangSwitch } from "@/components/LangSwitch";
import { notFound, redirect } from "next/navigation";
import type { ReactNode } from "react";
import { isLocale, translator, type Locale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { NavLink } from "@/components/NavLink";
import { BackButton } from "@/components/BackButton";
import { Logo } from "@/components/Logo";

export const dynamic = "force-dynamic";

/**
 * Watch Operations Console frame (MSM-PRD-02 Section 9A; CLAUDE.md rule 11): a staff area of its own, apart from
 * the Meesam System Admin, for the watch operations lead (manage) and the publication reviewer (verify).
 * Anyone else gets "not found".
 */
export default async function OpsLayout({ children, params }: { children: ReactNode; params: Promise<{ locale: string }> }) {
  const { locale: raw } = await params;
  if (!isLocale(raw)) notFound();
  const locale: Locale = raw;
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("publication_reviewer")) notFound();
  const lead = roles.includes("watch_lead");
  const t = translator(locale);
  const other: Locale = locale === "ar" ? "en" : "ar";
  return (
    <div className="app ms-shell">
      <header className="ms-top">
        <Link href={`/${locale}/ops`} className="ms-word brand-link" aria-label={t("ops.title")}><Logo tone="reversed" height={22} /></Link>
        <span className="staff-badge">{t("ops.title")}</span>
        <span className="ms-top__sp" />
        <div className="app-account">
          <span className="ms-acct__btn"><span className="ms-acct__mono" aria-hidden="true">{session.userName.slice(0, 1)}</span><span className="ms-acct__txt"><span className="ms-acct__name">{session.userName}</span><span className="ms-acct__sub">{roles.filter((r) => r !== "system_admin").map((r) => t(`admin.staff.role.${r}`)).join(" · ")}</span></span></span>
          <LangSwitch locale={locale} other={other} label={t("lang.switch")} fallback={`/${other}/ops`} />
          <form method="post" action="/api/auth/logout"><input type="hidden" name="locale" value={locale} /><button type="submit" className="ms-btn ms-btn--quiet">{t("nav.logout")}</button></form>
        </div>
      </header>
      <nav className="ms-nav" aria-label={t("ops.title")}>
        {/* Founder ruling 19 Dec 2026: a publication reviewer's side list holds Verify marks, UAE pairs, Reading and the own login only */}
        {lead ? <NavLink href={`/${locale}/ops`} exact>{t("ops.nav.registries")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/calendar`}>{t("ops.nav.calendar")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/inbox`}>{t("ops.nav.inbox")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/incidents`}>{t("ops.nav.incidents")}</NavLink> : null}
        <NavLink href={`/${locale}/ops/reading`}>{t("ops.nav.reading")}</NavLink>
        <NavLink href={`/${locale}/ops/verify`}>{t("ops.nav.verify")}</NavLink>
        {lead ? <NavLink href={`/${locale}/ops/pictures`}>{t("ops.nav.pictures")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/meanings`}>{t("ops.nav.meanings")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/weak-words`}>{t("ops.nav.weak")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/headings`}>{t("ops.nav.headings")}</NavLink> : null}
        <NavLink href={`/${locale}/ops/labels`}>{t("ops.nav.labels")}</NavLink>
        {lead ? <NavLink href={`/${locale}/ops/bench`}>{t("ops.nav.bench")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/quality`}>{t("ops.nav.quality")}</NavLink> : null}
        {lead ? <NavLink href={`/${locale}/ops/figures`}>{t("ops.nav.figures")}</NavLink> : null}
        <Link href={`/${locale}/settings`} className="ms-nav__item">{t("admin.nav.myLogin")}</Link>
        {roles.includes("system_admin") ? <Link href={`/${locale}/admin`} className="ms-nav__item nav-sub--more">{t("admin.title")}</Link> : null}
      </nav>
      {/* the words of the page shown when a console page fails in the browser (ops/error.tsx reads them here) */}
      <span id="ops-error-words" hidden data-title={t("ops.failed.title")} data-body={t("ops.failed.body")} data-again={t("ops.failed.again")} />
      <main className="ms-main app-main"><PageTiming expectedMs={await pageExpectedMs()} /><BackButton label={t("common.back")} />{children}<footer className="app-legal"><p className="ms-cap tm-note">{t("footer.trademarks")}</p></footer></main>
    </div>
  );
}
