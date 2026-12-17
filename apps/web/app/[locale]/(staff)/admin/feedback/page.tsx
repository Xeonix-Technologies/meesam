import { notFound } from "next/navigation";
import { formatDateTime, isLocale, pickText, translator } from "@meesam/i18n";
import { feedbackSeen, listFeedback } from "@/lib/staff";
import { getSession } from "@/lib/session";
import { PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/** System Admin → Feedback (ruling R11): what signed-in users wrote in the feedback form and what visitors sent from the Contact form (0163), newest first. Reading only. */
export default async function AdminFeedback({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const session = await getSession();
  // new = arrived since this login last opened the page (migration 0223); opening the page is what marks them read
  const before = session ? await feedbackSeen(session.userId).catch(() => null) : null;
  const since = before ? new Date(before).getTime() : 0;
  const isNew = (at: string) => new Date(at).getTime() > since;
  const items = await listFeedback();
  const fresh = items.filter((f) => isNew(f.created_at)).length;
  return (
    <>
      <PageHead title={t("admin.feedback.title")} sub={t("admin.feedback.sub")} />
      <Panel title={`${t("admin.feedback.items")} · ${items.length}`}>
        {fresh > 0 ? <p className="ms-sub">{t("admin.feedback.fresh", { n: fresh })}</p> : null}
        {items.length === 0 ? <p className="ms-sub">{t("admin.feedback.none")}</p> : (
          <div className="ops-table"><Table head={[t("admin.feedback.when"), t("admin.feedback.who"), t("admin.feedback.text")]}>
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
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
    </>
  );
}
