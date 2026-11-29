import Link from "next/link";
import type { ReactNode } from "react";
import type { Translator, Locale } from "@meesam/i18n";

/**
 * Display order of the intake steps (internal ids stay stable in URLs and routes). The documents step comes
 * right after "who manages it": the certificate is uploaded first and the reader fills what follows
 * (Founder, 16 Nov 2026; System Description 4.7 step 5).
 */
export const STEP_ORDER = [1, 5, 2, 3, 4, 6] as const;
/** The steps shown: "who manages it" is left out when the account has one possible answer (Founder, 29 Nov 2026). */
export const stepOrder = (oneManager?: boolean): readonly number[] => (oneManager ? STEP_ORDER.filter((s) => s !== 1) : STEP_ORDER);
export const position = (step: number, order: readonly number[] = STEP_ORDER) => order.indexOf(step) + 1;
export const nextStep = (step: number, order: readonly number[] = STEP_ORDER) => order[Math.min(position(step, order), order.length - 1)] ?? 6;
export const prevStep = (step: number, order: readonly number[] = STEP_ORDER) => (position(step, order) > 1 ? order[position(step, order) - 2] ?? 1 : null);

export function Steps({ t, current, order = STEP_ORDER }: { t: Translator; current: number; order?: readonly number[] }) {
  const cur = position(current, order);
  return (
    <ol className="wizard-steps" aria-label={t("intake.title")}>
      {order.map((id, i) => (
        <li key={id} className={i + 1 === cur ? "active" : i + 1 < cur ? "done" : ""}>
          <span className="n">{i + 1}</span>
          <span>{t(`intake.steps.${id}`)}</span>
        </li>
      ))}
    </ol>
  );
}

export function WizardFrame({ t, locale, draftId, step, title, children, error, notice, oneManager, back }: { t: Translator; locale: Locale; draftId: string; step: number; title: string; children: ReactNode; error?: string | null; notice?: string | null; oneManager?: boolean; back?: number | null }) {
  const order = stepOrder(oneManager);
  // "Back" goes where the user came from: the review for a step opened by its "Change" link, the certificate for the review
  const to = back ?? prevStep(step, order);
  return (
    <section className="card wizard">
      <Steps t={t} current={step} order={order} />
      <h1>{title}</h1>
      {error ? <p className="error" role="alert">{t(`intake.errors.${error}`)}</p> : null}
      {notice ? <p className="notice" role="status">{t(`intake.notices.${notice}`)}</p> : null}
      {children}
      {to ? <p className="muted small"><Link href={`/${locale}/records/new/${draftId}/${to}`}>{t("common.back")}</Link></p> : null}
    </section>
  );
}
