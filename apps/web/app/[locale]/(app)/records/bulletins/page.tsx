import { notFound, redirect } from "next/navigation";
import { TickAll } from "@/components/TickAll";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { listAgentMarks } from "@/lib/agentMarks";
import { Empty, MarkName, PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/**
 * An agency's own marks in the bulletins (Founder, 30 Nov 2026; migration 0129): every mark a registry printed under
 * the agency's name that is not in its account yet, one line each, with a tick to choose it. "Add" stages the chosen
 * marks as a bulk import. Its own marks only: this is not a search of the bulletins (rule 13).
 */
export default async function AgentBulletinMarks({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ error?: string }> }) {
  const { locale } = await params;
  const { error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  if (session.accountKind !== "agency_office") notFound();
  const t = translator(locale);
  const marks = await listAgentMarks(session);
  return (
    <>
      <PageHead title={t("agentMarks.title")} sub={t("agentMarks.sub")} />
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`agentMarks.errors.${error}`)}</div></div> : null}
      {marks.length === 0 ? <Empty title={t("agentMarks.none")} body={t("agentMarks.noneBody")} /> : (
        <form method="post" action="/api/records/bulletins">
          <input type="hidden" name="locale" value={locale} />
          <Panel title={t("agentMarks.count", { n: marks.length })} sub={t("agentMarks.how")}
            actions={<><button type="submit" name="action" value="all" className="ms-btn ms-btn--sm ms-btn--quiet">{t("agentMarks.addAll", { n: marks.length })}</button> <button type="submit" name="action" value="chosen" className="ms-btn ms-btn--sm">{t("agentMarks.addChosen")}</button></>}>
              <Table head={[<TickAll key="all" name="m" label={t("common.selectAll")} />, t("portfolio.cols.mark"), t("intake.applicationNo"), t("news.fields.classes"), t("portfolio.cols.client"), t("news.when")]}>
                {marks.map((m) => (
                  <tr key={m.mark_id}>
                    <td><input type="checkbox" name="m" value={m.mark_id} aria-label={t("agentMarks.choose", { number: m.application_no })} /></td>
                    <td><MarkName size="sm" runs={[m.mark_text_ar, m.mark_text_en]} /></td>
                    <td className="num"><bdi dir="ltr">{m.registry_code} · {m.application_no}</bdi></td>
                    <td className="num">{(m.classes ?? []).join(", ") || "—"}</td>
                    <td dir="auto">{m.applicant ?? "—"}</td>
                    <td>{formatDate(m.publication_date, locale)} · {t("news.issue", { no: m.issue_no })}</td>
                  </tr>
                ))}
              </Table>
          </Panel>
        </form>
      )}
    </>
  );
}
