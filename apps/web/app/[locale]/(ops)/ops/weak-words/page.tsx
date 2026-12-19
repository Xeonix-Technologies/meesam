import { notFound } from "next/navigation";
import { leadOnly } from "@/lib/opsGuard";
import { formatDateTime, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel } from "@/components/ms";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { frequentWords, listWeakWordsChanges, weakWords } from "@/lib/ops";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Weak words (migration 0155; EU common practice CP5; first list approved by the Founder 4 Dec 2026).
 * Words seen in many unrelated marks give no shared-word or "contained" credit. Every staff role sees the list; the watch
 * operations lead and System Administrators change it. Each save is a new engine version, logged below.
 */
export default async function OpsWeakWordsPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  const may = roles.includes("watch_lead") || roles.includes("system_admin");
  const [list, changes, frequent] = await Promise.all([weakWords(), listWeakWordsChanges(), frequentWords("AE").catch(() => [])]);
  const words = (xs: string[]) => xs.join(locale === "ar" ? "، " : ", ");
  return (
    <>
      <PageHead title={t("ops.weak.title")} sub={t("ops.weak.sub")} />
      {saved === "saved" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.weak.saved")}</div></div> : null}
      {error === "many" || error === "generic" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.weak.errors.${error}`)}</div></div> : null}
      <Panel title={t("ops.weak.list", { version: String(list.version) })}>
        {may ? (
          <form method="post" action="/api/ops/weak-words" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field"><span className="ms-field__l">{t("ops.weak.en")}</span>
              <textarea className="ms-input" name="en" rows={10} dir="ltr" defaultValue={list.en.join("\n")} /></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.weak.ar")}</span>
              <textarea className="ms-input" name="ar" rows={10} dir="rtl" lang="ar" defaultValue={list.ar.join("\n")} /></label>
            <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.weak.note")}</span>
              <input className="ms-input" name="note" maxLength={500} /></label>
            <p className="ms-cap ops-form__wide">{t("ops.weak.hint")}</p>
            <div><button type="submit" className="ms-btn">{t("ops.weak.save")}</button></div>
          </form>
        ) : (
          <>
            <p className="ms-sub"><b>{t("ops.weak.en")}:</b> {list.en.length ? words(list.en) : t("ops.weak.none")}</p>
            <p className="ms-sub"><b>{t("ops.weak.ar")}:</b> <span lang="ar" dir="rtl">{list.ar.length ? words(list.ar) : t("ops.weak.none")}</span></p>
          </>
        )}
      </Panel>
      <Panel title={t("ops.weak.frequent")}>
        <p className="ms-cap">{t("ops.weak.frequentSub")}</p>
        {frequent.length === 0 ? <p className="ms-sub">{t("ops.weak.noFrequent")}</p> : (["en", "ar"] as const).map((sc) => (
          <p key={sc} className="ms-cap" dir={sc === "ar" ? "rtl" : "ltr"} lang={sc}>
            <b>{t(sc === "en" ? "ops.weak.en" : "ops.weak.ar")}:</b>{" "}
            {frequent.filter((f) => f.script === sc).map((f) => `${f.word} (${new Intl.NumberFormat(locale).format(f.marks)})${(sc === "en" ? list.en : list.ar).some((w) => w.toLowerCase().includes(f.word)) ? " ✓" : ""}`).join(sc === "ar" ? "، " : ", ")}
          </p>
        ))}
      </Panel>
      <Panel title={t("ops.weak.changes")}>
        {changes.length === 0 ? <p className="ms-sub">{t("ops.weak.noChanges")}</p> : (
          <div className="ops-list">
            {changes.map((c) => (
              <div key={c.version} className="ms-note" role="group">
                <div className="ms-note__t">{formatDateTime(c.changed_at, locale)} · {t("ops.weak.version", { version: String(c.version) })} · {c.by_name ?? t("ops.weak.byRuling")}</div>
                {c.added_en.length + c.added_ar.length > 0 ? <p className="ms-cap">{t("ops.weak.added")}: {words([...c.added_en, ...c.added_ar])}</p> : null}
                {c.removed_en.length + c.removed_ar.length > 0 ? <p className="ms-cap">{t("ops.weak.removed")}: {words([...c.removed_en, ...c.removed_ar])}</p> : null}
                {c.note ? <p className="ms-cap">{c.note}</p> : null}
              </div>
            ))}
          </div>
        )}
      </Panel>
    </>
  );
}
