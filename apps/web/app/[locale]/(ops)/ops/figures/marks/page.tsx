import Link from "next/link";
import { notFound } from "next/navigation";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { getMarkAux, listAgentNameMarks, requestMarkPages } from "@/lib/ops";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { AuxProvider, PageFrame } from "../../verify/[issue]/aux";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Figures → the marks a registry printed under one agent name, with the page of the
 * publication (Founder, 1 Dec 2026: "it will be easier for me if I can go back and review the publication"), so that
 * a person deciding whether two names are one office can see what was printed. Staff only; one exact name of one
 * registry, never a search (rule 13). The page shown is cut from the registry's own file, as on Verify marks.
 */
export default async function OpsFigureMarksPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string; name?: string; key?: string; mark?: string }> }) {
  const { locale } = await params;
  const { registry, name, key, mark } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  if (!session || !(roles.includes("watch_lead") || roles.includes("system_admin") || roles.includes("publication_reviewer"))) notFound();
  const code = (registry ?? "").trim().toUpperCase().slice(0, 4);
  const asked = (name ?? "").slice(0, 600).trim();
  const byKey = (key ?? "").slice(0, 600).trim();
  if (!code || (!asked && !byKey)) notFound();
  const t = translator(locale);
  const marks = await listAgentNameMarks(code, byKey || null, asked || null);
  const self = (m?: string) => `/${locale}/ops/figures/marks?registry=${code}&${byKey ? `key=${encodeURIComponent(byKey)}` : `name=${encodeURIComponent(asked)}`}${m ? `&mark=${m}` : ""}`;
  const open = marks.find((m) => m.id === mark) ?? null;
  const aux = open ? await getMarkAux(open.issue_id, open.id, locale) : null;
  let pagePending = false;
  if (open && aux && !aux.has_page && open.page) {
    // the page is cut from the registry's file by the worker; asked for here, it arrives in a moment
    try { await requestMarkPages(session, open.issue_id, open.id); pagePending = true; } catch (e) { console.error(JSON.stringify({ level: "error", at: "ops.figures.marks", message: (e as Error).message })); }
  }
  return (
    <>
      <PageHead title={t("ops.figures.marksOf.title")} sub={t("ops.figures.marksOf.sub")} />
      <p><bdi><b>{marks[0]?.agent_name ?? (asked || byKey)}</b></bdi> <span className="ms-cap">· {t("ops.figures.marksOf.count", { n: marks.length })}</span></p>
      {open && aux ? (
        <AuxProvider url={`/api/ops/aux?issue=${open.issue_id}&mark=${open.id}&lang=${locale}`} initial={{ t: aux.t, t_pending: false, has_page: aux.has_page, page_pending: pagePending || aux.page_pending }}>
          <Panel title={`${open.code} · ${open.issue_no} · ${open.application_no ?? ""}`}>
            <PageFrame title={t("ops.verify.pageTitle")} src={`/api/ops/page?issue=${open.issue_id}&mark=${open.id}#view=FitH`} waiting={t("ops.verify.pageComing")} none={t("ops.verify.noPage")}>
              {open.page ? <p className="ms-cap">{t("ops.figures.marksOf.page", { n: open.page })}</p> : null}
            </PageFrame>
          </Panel>
        </AuxProvider>
      ) : null}
      <Panel title={t("ops.figures.marksOf.list")}>
        {marks.length === 0 ? <p className="ms-sub">{t("ops.figures.marksOf.none")}</p> : (
          <Table head={[t("ops.figures.marksOf.head.issue"), t("ops.figures.marksOf.head.number"), t("ops.figures.marksOf.head.mark"), t("ops.figures.marksOf.head.applicant"), t("ops.figures.marksOf.head.agent"), ""]}>
            {marks.map((m) => (
              <tr key={m.id} aria-current={m.id === open?.id ? "true" : undefined}>
                <td>{m.issue_no}<div className="ms-cap">{m.published_on ? formatDate(m.published_on, locale) : ""}</div></td>
                <td className="num">{m.application_no ?? "·"}</td>
                <td><bdi>{m.mark ?? "·"}</bdi></td>
                <td><bdi>{m.applicant_name ?? "·"}</bdi></td>
                <td><bdi>{m.agent_name}</bdi></td>
                <td>{m.page ? <Link className="ms-btn ms-btn--sm ms-btn--quiet" href={self(m.id)}>{t("ops.figures.marksOf.see")}</Link> : null}</td>
              </tr>
            ))}
          </Table>
        )}
      </Panel>
      <p className="ms-cap">{t("ops.figures.rule")}</p>
    </>
  );
}
