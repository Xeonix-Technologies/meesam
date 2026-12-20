import { notFound } from "next/navigation";
import { formatDateTime, isLocale, pickText, translator } from "@meesam/i18n";
import { feedbackSeen, listFeedback } from "@/lib/staff";
import { getSession } from "@/lib/session";
import { PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/** System Admin → Feedback (ruling R11): what signed-in users wrote in the feedback form and what visitors sent from the Contact form (0163), newest first; each message managed by state, kind, handler and a private note (0234). */
export default async function AdminFeedback({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ state?: string; sort?: string; q?: string; saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { state: stateQ, sort: sortQ, q: qQ, saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const session = await getSession();
  // new = arrived since this login last opened the page (migration 0223); opening the page is what marks them read
  const before = session ? await feedbackSeen(session.userId).catch(() => null) : null;
  const since = before ? new Date(before).getTime() : 0;
  const isNew = (at: string) => new Date(at).getTime() > since;
  const all = await listFeedback();
  const fresh = all.filter((f) => isNew(f.created_at)).length;
  // Managing the messages (Founder, 20 Dec 2026): a state, a kind, who took it and a private note; found by state, kind and words.
  const STATES = ["new", "handling", "done"] as const;
  const SORTS = ["fault", "wish", "question", "praise"] as const;
  const state = (STATES as readonly string[]).includes(stateQ ?? "") ? stateQ! : "";
  const sort = (SORTS as readonly string[]).includes(sortQ ?? "") ? sortQ! : "";
  const q = (qQ ?? "").trim().slice(0, 100);
  const needle = q.toLocaleLowerCase();
  const items = all.filter((f) => (!state || f.state === state) && (!sort || f.sort === sort) && (!needle || `${f.body} ${f.staff_note ?? ""} ${f.user_name ?? ""} ${f.contact_name ?? ""}`.toLocaleLowerCase().includes(needle)));
  const count = (st: string) => all.filter((f) => f.state === st).length;
  const tone = (st: string) => (st === "done" ? "flag-green" : st === "handling" ? "flag-amber" : "");
  return (
    <>
      <PageHead title={t("admin.feedback.title")} sub={t("admin.feedback.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("admin.feedback.saved")}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t("admin.feedback.error")}</div></div> : null}
      <Panel title={`${t("admin.feedback.items")} · ${items.length}`} sub={`${t("admin.feedback.state.new")}: ${count("new")} · ${t("admin.feedback.state.handling")}: ${count("handling")} · ${t("admin.feedback.state.done")}: ${count("done")}`}>
        <form method="get" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap", gap: 12, marginBlockEnd: 12 }}>
          <label className="ms-field"><span className="ms-field__l">{t("admin.feedback.stateLabel")}</span>
            <select className="ms-input" name="state" defaultValue={state}><option value="">{t("admin.feedback.any")}</option>{STATES.map((x) => <option key={x} value={x}>{t(`admin.feedback.state.${x}`)}</option>)}</select></label>
          <label className="ms-field"><span className="ms-field__l">{t("admin.feedback.sortLabel")}</span>
            <select className="ms-input" name="sort" defaultValue={sort}><option value="">{t("admin.feedback.any")}</option>{SORTS.map((x) => <option key={x} value={x}>{t(`admin.feedback.sort.${x}`)}</option>)}</select></label>
          <label className="ms-field" style={{ flex: "1 1 220px" }}><span className="ms-field__l">{t("admin.feedback.words")}</span><input className="ms-input" name="q" defaultValue={q} dir="auto" maxLength={100} /></label>
          <div><button type="submit" className="ms-btn ms-btn--quiet ms-btn--sm">{t("admin.feedback.find")}</button></div>
        </form>
        {fresh > 0 ? <p className="ms-sub">{t("admin.feedback.fresh", { n: fresh })}</p> : null}
        {items.length === 0 ? <p className="ms-sub">{t("admin.feedback.none")}</p> : (
          <div className="ops-table"><Table head={[t("admin.feedback.when"), t("admin.feedback.who"), t("admin.feedback.text"), t("admin.feedback.handling")]}>
            {items.map((f) => (
              <tr key={f.id}>
                <td>{isNew(f.created_at) ? <span className="flag flag-green" style={{ marginInlineEnd: 8 }}>{t("admin.feedback.new")}</span> : null}{formatDateTime(f.created_at, locale)}{f.page ? <div className="ms-cap" dir="ltr">{f.page}</div> : null}</td>
                {f.kind === "contact"
                  ? <td><span className="flag flag-amber">{t(`contact.topics.${f.topic ?? "other"}`)}</span><div>{f.contact_name}</div><div className="ms-cap" dir="ltr">{f.contact_email}</div>{f.user_name ? <div className="ms-cap">{f.user_name} · {pickText(f.account_name, locale)}</div> : <div className="ms-cap">{t("admin.feedback.signedOut")}</div>}</td>
                  : <td>{f.user_name ?? "—"}<div className="ms-cap">{pickText(f.account_name, locale) || "—"}</div></td>}
                <td dir="auto" style={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{f.body}
                  {Number(f.shots) > 0 ? <div className="ms-row" style={{ gap: 8, marginBlockStart: 8, flexWrap: "wrap" }}>
                    {Array.from({ length: Number(f.shots) }, (_, i) => (
                      <a key={i} href={`/api/admin/feedback/${f.id}/${i + 1}`} target="_blank" rel="noreferrer" title={t("admin.feedback.openShot")}>
                        <img src={`/api/admin/feedback/${f.id}/${i + 1}`} alt={t("admin.feedback.shot", { n: i + 1 })} style={{ maxInlineSize: 160, maxBlockSize: 110, border: "1px solid var(--line-strong)", borderRadius: 6, background: "#fff" }} />
                      </a>))}
                  </div> : null}</td>
                <td style={{ minInlineSize: 230 }}>
                  <span className={`flag ${tone(f.state)}`}>{t(`admin.feedback.state.${f.state}`)}</span>{f.handler_name ? <span className="ms-cap"> · {f.handler_name}</span> : null}
                  <form method="post" action="/api/admin/feedback" style={{ display: "grid", gap: 6, marginBlockStart: 8 }}>
                    <input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={f.id} />
                    <input type="hidden" name="keep_state" value={state} /><input type="hidden" name="keep_sort" value={sort} /><input type="hidden" name="keep_q" value={q} />
                    <select className="ms-input" name="state" defaultValue={f.state} aria-label={t("admin.feedback.stateLabel")}>{STATES.map((x) => <option key={x} value={x}>{t(`admin.feedback.state.${x}`)}</option>)}</select>
                    <select className="ms-input" name="sort" defaultValue={f.sort ?? ""} aria-label={t("admin.feedback.sortLabel")}><option value="">{t("admin.feedback.sort.none")}</option>{SORTS.map((x) => <option key={x} value={x}>{t(`admin.feedback.sort.${x}`)}</option>)}</select>
                    <textarea className="ms-input" name="note" rows={2} maxLength={2000} dir="auto" defaultValue={f.staff_note ?? ""} placeholder={t("admin.feedback.note")} aria-label={t("admin.feedback.note")} />
                    <div><button type="submit" className="ms-btn ms-btn--quiet ms-btn--sm">{t("admin.feedback.save")}</button></div>
                  </form>
                </td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
    </>
  );
}
