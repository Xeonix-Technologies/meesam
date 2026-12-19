import Link from "next/link";
import { notFound } from "next/navigation";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { getAgentContact, getMarkAux, getMarkEmail, listAgentNameMarks, requestMarkPages } from "@/lib/ops";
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
export default async function OpsFigureMarksPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string; name?: string; key?: string; mark?: string; q?: string; page?: string; saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { registry, name, key, mark, q: asking, page: pageNo, saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  // Founder ruling 19 Dec 2026 ("Close Figures to reviewers"): the watch operations lead and System Administrators only
  if (!session || !(roles.includes("watch_lead") || roles.includes("system_admin"))) notFound();
  const code = (registry ?? "").trim().toUpperCase().slice(0, 4);
  const asked = (name ?? "").slice(0, 600).trim();
  const byKey = (key ?? "").slice(0, 600).trim();
  if (!code || (!asked && !byKey)) notFound();
  const t = translator(locale);
  const q = (asking ?? "").trim().slice(0, 80);
  const page = Math.max(1, Math.min(10_000, Number(pageNo) || 1));
  const found = await listAgentNameMarks(code, byKey || null, asked || null, q, page);
  const marks = found.marks;
  const pages = Math.max(1, Math.ceil(found.total / found.per));
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  // contact details: the lead and System Administrators only (0141); a reviewer sees the marks alone
  const decides = roles.includes("watch_lead") || roles.includes("system_admin");
  const contact = decides ? await getAgentContact(session, code, byKey || asked).catch(() => null) : null;
  const who = byKey ? `key=${encodeURIComponent(byKey)}` : `name=${encodeURIComponent(asked)}`;
  const self = (m?: string, pg: number = page) => `/${locale}/ops/figures/marks?registry=${code}&${who}${q ? `&q=${encodeURIComponent(q)}` : ""}${pg > 1 ? `&page=${pg}` : ""}${m ? `&mark=${m}` : ""}`;
  const open = marks.find((m) => m.id === mark) ?? null;
  const aux = open ? await getMarkAux(open.issue_id, open.id, locale) : null;
  // the e-mail printed with the open mark, and its correction (0178): the lead and System Administrators only
  const markEmail = open && decides ? await getMarkEmail(session, open.id).catch(() => null) : null;
  let pagePending = false;
  if (open && aux && !aux.has_page && open.page) {
    // the page is cut from the registry's file by the worker; asked for here, it arrives in a moment
    try { await requestMarkPages(session, open.issue_id, open.id); pagePending = true; } catch (e) { console.error(JSON.stringify({ level: "error", at: "ops.figures.marks", message: (e as Error).message })); }
  }
  return (
    <>
      <PageHead title={t("ops.figures.marksOf.title")} sub={t("ops.figures.marksOf.sub")} />
      <p><bdi><b>{marks[0]?.agent_name ?? (asked || byKey)}</b></bdi> <span className="ms-cap">· {t(q ? "ops.figures.marksOf.countFound" : "ops.figures.marksOf.countAll", { n: n(found.total) })}</span></p>
      {saved === "markEmail" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.markEmail.saved")}</div></div> : null}
      {saved === "contact" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.contact.saved")}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(error === "email" ? "ops.figures.contact.badEmail" : "ops.figures.contact.notSaved")}</div></div> : null}
      {contact ? (
        <Panel title={t("ops.figures.contact.title")} sub={t("ops.figures.contact.sub")}>
          <div className="fig-contact">
            <div>
              <p><b>{t("ops.figures.contact.printed")}</b></p>
              {contact.printed.marks > 0 ? (
                <dl className="fig-dl">
                  <dt>{t("ops.figures.contact.address")}</dt><dd><bdi>{contact.printed.address ?? "·"}</bdi></dd>
                  <dt>{t("ops.figures.contact.box")}</dt><dd>{contact.printed.box ?? "·"}</dd>
                  <dt>{t("ops.figures.contact.phone")}</dt><dd dir="ltr">{contact.printed.phone ?? "·"}</dd>
                  <dt>{t("ops.figures.contact.email")}</dt><dd dir="ltr">{contact.printed.email ?? "·"}</dd>
                </dl>
              ) : <p className="ms-sub">{t("ops.figures.contact.nonePrinted")}</p>}
            </div>
            <form method="post" action="/api/ops/figures/contact">
              <p><b>{t("ops.figures.contact.added")}</b></p>
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={code} /><input type="hidden" name="who" value={contact.key} />
              <input type="hidden" name="back" value={self(open?.id)} />
              {/* Founder, 3 Dec 2026: a field with nothing added yet starts with what the bulletins print, to be corrected
                  and saved by the person; nothing is stored until Save is pressed (rule 13: printed details are stored nowhere new) */}
              {(["address", "phone", "email", "website", "person", "note"] as const).map((k) => (
                <label key={k} className="ms-field"><span className="ms-field__l">{t(`ops.figures.contact.${k}`)}</span>
                  <input className="ms-input" name={k} id={`c-${k}`} defaultValue={contact.added[k] ?? (k === "address" || k === "phone" || k === "email" ? contact.printed[k] ?? "" : "")} dir={k === "phone" || k === "email" || k === "website" ? "ltr" : "auto"} type={k === "email" ? "email" : "text"} /></label>
              ))}
              {(["address", "phone", "email"] as const).some((k) => !contact.added[k] && contact.printed[k]) ? <p className="ms-cap">{t("ops.figures.contact.prefilled")}</p> : null}
              <button type="submit" className="ms-btn ms-btn--sm">{t("ops.figures.contact.save")}</button>
            </form>
          </div>
        </Panel>
      ) : null}
      {open && aux ? (
        <AuxProvider url={`/api/ops/aux?issue=${open.issue_id}&mark=${open.id}&lang=${locale}`} initial={{ t: aux.t, t_pending: false, has_page: aux.has_page, page_pending: pagePending || aux.page_pending }}>
          <Panel title={`${open.code} · ${open.issue_no} · ${open.application_no ?? ""}`}>
            <PageFrame title={t("ops.verify.pageTitle")} src={`/api/ops/page?issue=${open.issue_id}&mark=${open.id}#view=FitH`} waiting={t("ops.verify.pageComing")} none={t("ops.verify.noPage")}>
              {open.page ? <p className="ms-cap">{t("ops.figures.marksOf.page", { n: open.page })}</p> : null}
            </PageFrame>
            {markEmail ? (
              <form method="post" action="/api/ops/figures/mark-email" className="ms-row" style={{ gap: 8, alignItems: "end", flexWrap: "wrap", marginBlockStart: 10 }}>
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="mark" value={open.id} /><input type="hidden" name="back" value={self(open.id)} />
                <label className="ms-field" style={{ maxInlineSize: 360, marginBlockEnd: 0 }}><span className="ms-field__l">{t("ops.figures.markEmail.label")}</span>
                  <input className="ms-input" name="email" id="mark-email" type="email" dir="ltr" maxLength={254} defaultValue={markEmail.corrected ?? markEmail.printed ?? ""} /></label>
                <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.figures.markEmail.save")}</button>
                <span className="ms-cap">{markEmail.printed ? <>{t("ops.figures.markEmail.printed")}: <bdi dir="ltr">{markEmail.printed}</bdi></> : t("ops.figures.markEmail.nonePrinted")}</span>
              </form>
            ) : null}
          </Panel>
        </AuxProvider>
      ) : null}
      <Panel title={t("ops.figures.marksOf.list")}>
        {/* looks only among the marks of this one name: by number, wording or applicant */}
        <form method="get" className="ms-row" style={{ gap: 8, alignItems: "end", marginBlockEnd: 10 }}>
          <input type="hidden" name="registry" value={code} />{byKey ? <input type="hidden" name="key" value={byKey} /> : <input type="hidden" name="name" value={asked} />}
          <label className="ms-field" style={{ maxInlineSize: 360, marginBlockEnd: 0 }}><span className="ms-field__l">{t("ops.figures.marksOf.search")}</span>
            <input className="ms-input" type="search" name="q" id="marks-q" defaultValue={q} dir="auto" /></label>
          <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.figures.marksOf.find")}</button>
          {q ? <Link className="ms-btn ms-btn--sm ms-btn--quiet" href={`/${locale}/ops/figures/marks?registry=${code}&${who}`}>{t("ops.figures.marksOf.clear")}</Link> : null}
        </form>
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
        {pages > 1 ? (
          <div className="ms-row" style={{ gap: 8, alignItems: "center", marginBlockStart: 10 }}>
            {page > 1 ? <Link className="ms-btn ms-btn--sm ms-btn--quiet" href={self(undefined, page - 1)}>{t("ops.figures.marksOf.prev")}</Link> : null}
            <span className="ms-cap">{t("ops.figures.marksOf.pageOf", { n: n(page), of: n(pages) })}</span>
            {page < pages ? <Link className="ms-btn ms-btn--sm ms-btn--quiet" href={self(undefined, page + 1)}>{t("ops.figures.marksOf.next")}</Link> : null}
          </div>
        ) : null}
      </Panel>
      <p className="ms-cap">{t("ops.figures.rule")}</p>
    </>
  );
}
