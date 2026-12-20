import { notFound, redirect } from "next/navigation";
import { formatDate, isLocale, pickText, translator } from "@meesam/i18n";
import { Empty, PageHead, Panel, Table } from "@/components/ms";
import { listAccountIssues } from "@/lib/publications";
import type { IssueItem } from "@/lib/publications";
import { getSession } from "@/lib/session";

export const dynamic = "force-dynamic";

/**
 * Publications (Founder, 26 Nov 2026; narrowed 12 Dec 2026): the issues still open to opposition and the older ones that
 * concern this account, newest first; for each of the account's own marks, alerts and notices, the file and the page
 * where it is printed. No file is handed out here, and it is not a search.
 */
export default async function Publications({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (!session.isStaff && session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  const t = translator(locale);
  const issues = await listAccountIssues(session);
  const where = (x: IssueItem) => (x.page ? (x.file ? t("publications.where", { file: `\u2068${x.file}\u2069`, page: x.page }) : t("publications.wherePage", { page: x.page })) : x.file ? `\u2068${x.file}\u2069` : "");
  const registries = [...new Map(issues.map((i) => [i.registry_code, i])).values()];
  return (
    <>
      <PageHead title={t("publications.title")} sub={t("publications.sub")} />
      {issues.length === 0 ? <Empty title={t("publications.none")} body={t("publications.noneBody")} /> : registries.map((g) => {
        const list = issues.filter((i) => i.registry_code === g.registry_code);
        return (
          <Panel key={g.registry_code} title={`${pickText(g.registry_name, locale) || g.registry_code} · ${list.length}`}>
            <div className="ops-table"><Table head={[t("publications.cols.issue"), t("publications.cols.date"), t("publications.cols.until"), t("publications.cols.yours")]}>
              {list.map((i) => (
                <tr key={i.id}>
                  <td><b className="num">{i.issue_no}</b></td>
                  <td>{i.published_on ? formatDate(i.published_on, locale) : "—"}</td>
                  <td>{i.oppose_until ? <>{formatDate(i.oppose_until, locale)}{i.is_current ? null : <> <span className="ms-cap">({t("publications.ended")})</span></>}</> : "—"}</td>
                  <td>{i.items.length === 0 ? <span className="ms-cap">{t("publications.nothing")}</span> : i.items.map((x, k) => (
                    <div key={k}><b>{t(`publications.kinds.${x.kind}`)}</b>: <bdi dir="auto">{[x.en, x.ar].filter(Boolean).join(" · ") || "—"}</bdi>{x.no ? <> · <bdi dir="ltr" className="num">{x.no}</bdi></> : null}{where(x) ? <span className="ms-cap"> · <bdi dir="auto">{where(x)}</bdi></span> : null}{(x.mark || x.notice) && x.page ? <> · <a className="ms-link" href={`/api/publications/page?${x.mark ? `mark=${x.mark}` : `notice=${x.notice}`}&locale=${locale}`} target="_blank" rel="noopener noreferrer">{t("publications.seePage")}</a></> : null}</div>
                  ))}</td>
                </tr>
              ))}
            </Table></div>
            <p className="ms-cap">{t("publications.source", { registry: pickText(g.registry_name, locale) || g.registry_code })}{g.location ? <> <a href={g.location} target="_blank" rel="noopener noreferrer">{t("publications.sourceLink")}</a></> : null}</p>
          </Panel>
        );
      })}
      <p className="ms-cap">{t("publications.note")}</p>
    </>
  );
}
