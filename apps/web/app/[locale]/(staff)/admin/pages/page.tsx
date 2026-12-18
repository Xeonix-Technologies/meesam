import { notFound } from "next/navigation";
import { formatDateTime, isLocale, translator } from "@meesam/i18n";
import { listSlowPages, pageExpectedMs } from "@/lib/staff";
import { PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/** System Admin → Slow pages (migration 0224; Founder, 16 Dec 2026): the pages that took longer than expected in the last seven days. Reading only. */
export default async function AdminSlowPages({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const [rows, expected] = await Promise.all([listSlowPages(7), pageExpectedMs()]);
  const secs = (ms: number) => (ms / 1000).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  return (
    <>
      <PageHead title={t("admin.pages.title")} sub={t("admin.pages.sub", { s: secs(expected) })} />
      <Panel title={`${t("admin.pages.items")} · ${rows.length}`}>
        {rows.length === 0 ? <p className="ms-sub">{t("admin.pages.none")}</p> : (
          <div className="ops-table"><Table head={[t("admin.pages.cols.page"), t("admin.pages.cols.times"), t("admin.pages.cols.worst"), t("admin.pages.cols.usual"), t("admin.pages.cols.last")]}>
            {rows.map((r) => (
              <tr key={r.path}>
                <td><span className="mono" dir="ltr">{r.path}</span></td>
                <td className="mono">{r.times}{r.opened > 0 ? <div className="ms-cap">{t("admin.pages.opened", { n: r.opened })}</div> : null}</td>
                <td className="mono">{t("admin.pages.seconds", { s: secs(r.worst_ms) })}</td>
                <td className="mono">{t("admin.pages.seconds", { s: secs(r.usual_ms) })}</td>
                <td>{formatDateTime(r.last_at, locale)}</td>
              </tr>
            ))}
          </Table></div>
        )}
        <p className="ms-cap">{t("admin.pages.note")}</p>
      </Panel>
    </>
  );
}
