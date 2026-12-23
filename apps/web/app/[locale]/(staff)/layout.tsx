import { PageTiming } from "@/components/PageTiming";
import { pageExpectedMs } from "@/lib/staff";
import Link from "next/link";
import { LangSwitch } from "@/components/LangSwitch";
import { myAppearance } from "@/lib/appearance";
import { notFound, redirect } from "next/navigation";
import type { ReactNode } from "react";
import { isLocale, translator, type Locale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { staffRoles, feedbackNewCount } from "@/lib/staff";
import { NavLink } from "@/components/NavLink";
import { BackButton } from "@/components/BackButton";
import { Logo } from "@/components/Logo";

export const dynamic = "force-dynamic";

/**
 * Staff frame (CLAUDE.md rule 11): the Meesam System Admin sits behind the system_admin role and is a separate
 * area from customer accounts. A signed-in user without a staff role gets "not found", not a hint that it exists.
 */
export default async function StaffLayout({ children, params }: { children: ReactNode; params: Promise<{ locale: string }> }) {
  const { locale: raw } = await params;
  if (!isLocale(raw)) notFound();
  const locale: Locale = raw;
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  const roles = await staffRoles(session);
  // staff who hold only a watch role work in the Watch Operations Console, a separate area
  if (!roles.includes("system_admin")) { if (roles.includes("watch_lead") || roles.includes("publication_reviewer")) redirect(`/${locale}/ops`); notFound(); }
  const t = translator(locale);
  const other: Locale = locale === "ar" ? "en" : "ar";
  const newFeedback = await feedbackNewCount(session.userId).catch(() => 0);
  return (
    <div className="app ms-shell" data-bg={await myAppearance(session)}>
      <header className="ms-top">
        <Link href={`/${locale}/admin`} className="ms-word brand-link" aria-label={t("admin.title")}><Logo tone="reversed" height={22} /></Link>
        <span className="staff-badge">{t("admin.title")}</span>
        <span className="ms-top__sp" />
        <div className="app-account">
          <span className="ms-acct__btn"><span className="ms-acct__mono" aria-hidden="true">{session.userName.slice(0, 1)}</span><span className="ms-acct__txt"><span className="ms-acct__name">{session.userName}</span><span className="ms-acct__sub">{t("admin.title")}</span></span></span>
          {/* no Feedback link here: staff read the feedback, they do not send it (Founder, 20 Dec 2026) */}
          <LangSwitch locale={locale} other={other} label={t("lang.switch")} fallback={`/${other}/admin`} />
          <form method="post" action="/api/auth/logout"><input type="hidden" name="locale" value={locale} /><button type="submit" className="ms-btn ms-btn--quiet">{t("nav.logout")}</button></form>
        </div>
      </header>
      <nav className="ms-nav" aria-label={t("admin.title")}>
        <NavLink href={`/${locale}/admin`} exact>{t("admin.nav.accounts")}</NavLink>
        <NavLink href={`/${locale}/admin/staff`}>{t("admin.nav.staff")}</NavLink>
        <NavLink href={`/${locale}/admin/certificates`}>{t("admin.nav.certificates")}</NavLink>
        <NavLink href={`/${locale}/admin/agents`}>{t("admin.nav.agents")}</NavLink>
        <NavLink href={`/${locale}/admin/backups`}>{t("admin.nav.backups")}</NavLink>
        <NavLink href={`/${locale}/admin/filling`}>{t("admin.nav.filling")}</NavLink>
        <NavLink href={`/${locale}/admin/pages`}>{t("admin.nav.pages")}</NavLink>
          <NavLink href={`/${locale}/admin/feedback`}><span>{t("admin.nav.feedback")}</span>{newFeedback ? <span className="nav-badge" title={t("admin.feedback.fresh", { n: newFeedback })}>{newFeedback}</span> : null}</NavLink>
        <Link href={`/${locale}/settings`} className="ms-nav__item">{t("admin.nav.myLogin")}</Link>
        {roles.includes("watch_lead") || roles.includes("publication_reviewer") ? <Link href={`/${locale}/ops`} className="ms-nav__item nav-sub--more">{t("ops.title")}</Link> : null}
        {session.isStaff ? null : <Link href={`/${locale}/dashboard`} className="ms-nav__item nav-sub--more">{t("admin.nav.back")}</Link>}
      </nav>
      <main className="ms-main app-main"><PageTiming expectedMs={await pageExpectedMs()} /><BackButton label={t("common.back")} />{children}<footer className="app-legal"><p className="ms-cap tm-note">{t("footer.trademarks")}</p></footer></main>
    </div>
  );
}
