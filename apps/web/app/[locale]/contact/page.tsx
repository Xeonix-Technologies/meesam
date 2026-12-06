import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { AuthShell } from "@/components/AuthShell";
import { CONTACT_TOPICS } from "@/lib/public";

export const dynamic = "force-dynamic";

const ERRORS = ["name", "email", "topic", "length", "limit", "generic"] as const;

/**
 * Contact (Founder ruling 6 Dec 2026, option (a)): Meesam's own form in place of an e-mail link. Human support covers
 * technical and payment matters (rule 11); anything else is answered by Help. Messages are read by staff in
 * System Admin → Feedback (migration 0163).
 */
export default async function Contact({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ sent?: string; error?: string }> }) {
  const { locale } = await params;
  const { sent, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const err = ERRORS.find((x) => x === error);
  return (
    <AuthShell locale={locale} path="/contact" title={t("contact.title")}>
      <p className="home-lead">{t("contact.lead")} <Link href={`/${locale}/help`}>{t("help.title")}</Link></p>
      {sent ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("contact.sent")}</div></div> : null}
      {err ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`contact.errors.${err}`)}</div></div> : null}
      {sent ? null : (
        <form method="post" action="/api/contact" className="ms-stack">
          <input type="hidden" name="locale" value={locale} />
          {/* left empty by people, who never see it; a robot that fills it is answered "sent" and nothing is kept */}
          <div aria-hidden="true" style={{ position: "absolute", insetInlineStart: "-10000px", blockSize: 1, overflow: "hidden" }}>
            <label>Website<input type="text" name="website" tabIndex={-1} autoComplete="off" /></label>
          </div>
          <label className="ms-field"><span className="ms-field__l">{t("contact.name")}</span>
            <input className="ms-input" name="name" required minLength={2} maxLength={120} autoComplete="name" dir="auto" /></label>
          <label className="ms-field"><span className="ms-field__l">{t("contact.email")}</span>
            <input className="ms-input" type="email" name="email" required maxLength={254} autoComplete="email" dir="ltr" /></label>
          <label className="ms-field"><span className="ms-field__l">{t("contact.topic")}</span>
            <select className="ms-input" name="topic" required defaultValue="technical">
              {CONTACT_TOPICS.map((k) => <option key={k} value={k}>{t(`contact.topics.${k}`)}</option>)}
            </select></label>
          <label className="ms-field"><span className="ms-field__l">{t("contact.body")}</span>
            <textarea className="ms-input" name="body" rows={6} minLength={5} maxLength={4000} required dir="auto" style={{ inlineSize: "100%", font: "inherit", lineHeight: 1.6 }} /></label>
          <p className="ms-cap">{t("contact.note")}</p>
          <div><button type="submit" className="ms-btn">{t("contact.send")}</button></div>
        </form>
      )}
    </AuthShell>
  );
}
