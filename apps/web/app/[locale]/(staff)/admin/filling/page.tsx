import { AutoRefresh } from "@/components/AutoRefresh";
import { notFound } from "next/navigation";
import { formatDateTime, isLocale, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { listFillingRuns, staffRoles } from "@/lib/staff";
import { PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/**
 * System Admin → Filling (Founder rulings 22 and 23 Dec 2026; migration 0249): the one-time filling of this
 * environment with what registries published and the staff's reference work held on staging. A System Administrator
 * rehearses it first (everything is done and undone; the counts stay here), then starts it once.
 */
export default async function AdminFilling({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session || !(await staffRoles(session)).includes("system_admin")) notFound();
  const t = translator(locale);
  const runs = await listFillingRuns();
  const running = runs.some((r) => r.ok === null);
  const filled = runs.some((r) => r.mode === "run" && r.ok);
  const rehearsed = runs.some((r) => r.mode === "rehearsal" && r.ok && r.finished_at && Date.now() - new Date(r.finished_at).getTime() < 24 * 3600 * 1000);
  const shown = runs.find((r) => r.report?.tables?.length);
  return (
    <>
      <PageHead title={t("admin.filling.title")} sub={t("admin.filling.sub")} />
      {saved || running ? <AutoRefresh seconds={5} /> : null}
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`admin.filling.saved.${saved}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`admin.filling.errors.${error}`)}</div></div> : null}
      <Panel title={t("admin.filling.what")}>
        <p className="ms-sub">{t("admin.filling.whatText")}</p>
        {filled ? <p className="ms-note__t">{t("admin.filling.filled")}</p> : (
          <>
            <form method="post" action="/api/admin/filling" className="ops-src__state" style={{ marginBlockStart: 12 }}>
              <input type="hidden" name="locale" value={locale} />
              <button type="submit" name="action" value="rehearsal" className="ms-btn ms-btn--sm" disabled={running}>{t("admin.filling.rehearse")}</button>
              {running ? <span className="ms-cap">{t("admin.filling.running")}</span> : null}
            </form>
            <p className="ms-cap">{t("admin.filling.rehearseHint")}</p>
            {rehearsed ? (
              <form method="post" action="/api/admin/filling" className="end-ask__box" style={{ marginBlockStart: 12 }}>
                <input type="hidden" name="locale" value={locale} />
                <label className="ms-check"><input type="checkbox" name="confirm_fill" required /> <span>{t("admin.filling.tick")}</span></label>
                <div><button type="submit" name="action" value="run" className="ms-btn ms-btn--sm ms-btn--quiet" disabled={running}>{t("admin.filling.run")}</button></div>
              </form>
            ) : null}
          </>
        )}
      </Panel>
      <Panel title={`${t("admin.filling.runs")} · ${runs.length}`}>
        {runs.length === 0 ? <p className="ms-sub">{t("admin.filling.none")}</p> : (
          <div className="ops-table"><Table head={[t("admin.filling.cols.started"), t("admin.filling.cols.kind"), t("admin.filling.cols.result"), t("admin.filling.cols.files"), t("admin.filling.cols.detail")]}>
            {runs.map((r) => (
              <tr key={r.id}>
                <td className="when">{formatDateTime(r.started_at, locale)}{r.requested_by_name ? <div className="ms-cap">{r.requested_by_name}</div> : null}</td>
                <td>{t(`admin.filling.kind.${r.mode}`)}</td>
                <td>{r.ok === null ? <span className="flag flag-amber">{t("admin.filling.result.running")}</span> : r.ok ? <span className="flag flag-green">{t("admin.filling.result.ok")}</span> : <span className="flag flag-red">{t("admin.filling.result.failed")}</span>}</td>
                <td>{r.report?.files ? t("admin.filling.filesLine", { named: r.report.files.named, copied: r.report.files.copied, here: r.report.files.here, missing: r.report.files.missing }) : "—"}</td>
                <td className="ops-detail">{r.error ?? (r.report?.notes ?? []).join(" · ")}</td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
      {shown?.report?.tables ? (
        <Panel title={t("admin.filling.tables", { when: formatDateTime(shown.started_at, locale) })}>
          <div className="ops-table"><Table head={[t("admin.filling.cols.table"), t("admin.filling.cols.read"), t("admin.filling.cols.added"), t("admin.filling.cols.rest"), t("admin.filling.cols.changed")]}>
            {shown.report.tables.map((x) => (
              <tr key={x.table}>
                <td style={{ whiteSpace: "nowrap" }}><code>{x.table}</code></td>
                <td className="num">{x.read}</td>
                <td className="num">{x.added}</td>
                <td className="num">{x.already_here_or_left_out}</td>
                <td className="ops-detail">{[...x.changed, ...x.files.map((f) => `${f}: ${t("admin.filling.fileCopied")}`)].join(" · ")}</td>
              </tr>
            ))}
          </Table></div>
          <p className="ms-cap">{t("admin.filling.tablesHint")}</p>
        </Panel>
      ) : null}
    </>
  );
}
