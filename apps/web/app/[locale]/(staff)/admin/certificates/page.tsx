import { notFound } from "next/navigation";
import { formatDateTime, isLocale, pickText, translator } from "@meesam/i18n";
import { listUnborneCorrections, readerUsage } from "@/lib/staff";
import { Empty, PageHead, Panel, Table } from "@/components/ms";

export const dynamic = "force-dynamic";

/**
 * System Admin → Certificates (Founder rulings 28 and 29 Nov 2026; migrations 0113, 0114). A record of the
 * corrections that the certificate or the registry's publication did not bear out, with how many the same user has:
 * it is here to see whether it recurs, because a changed date changes the price. Reading only: staff open no
 * certificate and settle nothing; the account withdraws its correction or adds another certificate.
 * Below it, what the certificate reader has used, for the cost report.
 */
export default async function AdminCertificates({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const [items, usage] = await Promise.all([listUnborneCorrections(), readerUsage()]);
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  return (
    <>
      <PageHead title={t("admin.certificates.title")} sub={t("admin.certificates.sub")} />
      <Panel title={`${t("admin.certificates.held")} · ${items.length}`}>
        {items.length === 0 ? <Empty title={t("admin.certificates.none")} /> : (
          <div className="ops-table"><Table head={[t("admin.certificates.when"), t("admin.certificates.who"), t("admin.certificates.mark"), t("admin.certificates.field"), t("admin.certificates.read"), t("admin.certificates.corrected"), t("admin.certificates.findings"), t("admin.certificates.state")]}>
            {items.map((c) => (
              <tr key={c.id}>
                <td>{formatDateTime(c.created_at, locale)}</td>
                <td>{c.user_name}<div className="ms-cap num">{c.user_email}</div><div className="ms-cap">{pickText(c.account, locale)}</div>
                  <div className="ms-cap">{c.by_user > 1 ? <b>{t("admin.certificates.byUser", { n: c.by_user })}</b> : t("admin.certificates.byUser", { n: c.by_user })}</div></td>
                <td><span dir="auto">{pickText(c.mark_text, locale) || "—"}</span><div className="ms-cap"><span className="num">{c.registry_code}</span> · <span className="num">{c.number ?? "—"}</span></div></td>
                <td>{t(`record.certConfirm.fields.${c.field}`)}</td>
                <td dir="auto">{c.certificate_value ?? "—"}</td>
                <td dir="auto"><b>{c.corrected_value}</b></td>
                <td>{t("admin.certificates.certificateSays")}: {t(`admin.certificates.check.${c.certificate_check ?? "unclear"}`)}{c.certificate_passage ? <div className="ms-cap" dir="auto">“{c.certificate_passage}”</div> : null}
                  <div>{t("admin.certificates.publicationSays")}: {t(`admin.certificates.check.${c.published_check ?? "none"}`)}{c.published_value ? <span className="ms-cap" dir="auto"> {c.published_value}</span> : null}</div></td>
                <td>{t(`record.certConfirm.states.${c.state}`)}</td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>

      <Panel title={t("admin.certificates.usage")}>
        <p className="ms-cap">{t("admin.certificates.usageNote")}</p>
        {usage.length === 0 ? <p className="ms-sub">{t("admin.certificates.usageNone")}</p> : (
          <div className="ops-table"><Table head={[t("admin.certificates.u.month"), t("admin.certificates.u.model"), t("admin.certificates.u.readings"), t("admin.certificates.u.checks"), t("admin.certificates.u.input"), t("admin.certificates.u.output")]}>
            {usage.map((u) => (
              <tr key={`${u.month}:${u.model}`}>
                <td className="num">{u.month.slice(0, 7)}</td><td dir="ltr">{u.model ?? "—"}</td>
                <td className="num">{n(u.readings)}</td><td className="num">{n(u.checks)}</td><td className="num">{n(u.input_tokens)}</td><td className="num">{n(u.output_tokens)}</td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
    </>
  );
}
