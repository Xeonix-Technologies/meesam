import Link from "next/link";
import { TickAll } from "@/components/TickAll";
import { notFound, redirect } from "next/navigation";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { listSameMarks } from "@/lib/sameMark";
import { Empty, MarkName, PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/**
 * The other applications of the same mark (Founder rulings 7 Dec 2026; migration 0165): for the trademarks the account
 * holds, the other numbers the registry printed with the same applicant and wording, one line each with a tick.
 * "Add" stages the ticked ones as a bulk import (each its own trademark, not active); "Not mine" hides one for good.
 * The account's own only: this is not a search of the bulletins (rule 13).
 */
export default async function SameMarkOthers({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ error?: string; saved?: string; record?: string }> }) {
  const { locale } = await params;
  const { error, saved, record } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  const t = translator(locale);
  const one = record && /^[0-9a-f-]{36}$/.test(record) ? record : undefined;
  const marks = await listSameMarks(session, one);
  const canChange = session.role !== "viewer";
  return (
    <>
      <PageHead title={t("sameMark.title")} sub={t("sameMark.sub")} />
      {saved === "hidden" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("sameMark.hidden")}</div></div> : null}
      {error === "none" || error === "generic" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`sameMark.errors.${error}`)}</div></div> : null}
      {one ? <p className="ms-cap"><Link className="ms-link" href={`/${locale}/records/same-mark`}>{t("sameMark.showAll")}</Link></p> : null}
      {marks.length === 0 ? <Empty title={t("sameMark.none")} body={t("sameMark.noneBody")} /> : (
        <form method="post" action="/api/records/same-mark">
          <input type="hidden" name="locale" value={locale} />
          {one ? <input type="hidden" name="record" value={one} /> : null}
          <Panel title={t("sameMark.count", { n: marks.length })} sub={t("sameMark.how")}
            actions={canChange ? <button type="submit" name="action" value="add" className="ms-btn ms-btn--sm">{t("sameMark.addChosen")}</button> : undefined}>
            <Table head={[canChange ? <TickAll key="all" name="m" label={t("common.selectAll")} /> : "", t("portfolio.cols.mark"), t("intake.applicationNo"), t("news.fields.classes"), t("news.fields.applicant"), t("news.when"), ""]}>
              {marks.map((m) => (
                <tr key={m.mark_id}>
                  <td>{canChange ? <input type="checkbox" name="m" value={m.mark_id} aria-label={t("agentMarks.choose", { number: m.application_no })} /> : null}</td>
                  <td><MarkName size="sm" runs={[m.mark_text_ar, m.mark_text_en]} /></td>
                  <td className="num"><bdi dir="ltr">{m.registry_code} · {m.application_no}</bdi></td>
                  <td className="num">{(m.classes ?? []).join(", ") || "—"}</td>
                  <td dir="auto">{m.applicant ?? "—"}{m.applicant_read ? <div className="ms-cap" dir="auto">{t("sameMark.readAs", { text: m.applicant_read })}</div> : null}</td>
                  <td>{formatDate(m.publication_date, locale)} · {t("news.issue", { no: m.issue_no })}</td>
                  <td>{canChange ? <button type="submit" name="action" value={`not:${m.mark_id}`} formNoValidate className="ms-link" style={{ background: "none", border: 0, padding: 0, cursor: "pointer", font: "inherit" }}>{t("sameMark.notMine")}</button> : null}</td>
                </tr>
              ))}
            </Table>
          </Panel>
        </form>
      )}
    </>
  );
}
