import { formatDate, isLocale, translator } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { getDraft, saveDraftStep } from "@/lib/records";
import { INTAKE_STAGES, readyForReview, type IntakeData } from "@/lib/checks";
import { nextStep, stepOrder } from "@/components/intake";
import { proposePublished, publishedFor } from "@/lib/intake";

export const runtime = "nodejs";
const str = (f: FormData, k: string, max = 200) => { const v = f.get(k); return typeof v === "string" ? v.trim().slice(0, max) : ""; };
/** Browsers send a two-digit year typed into a date field as 00yy; registries did not exist then, so read it as 20yy and say so. */
let yearFixed = false;
const dateOrUndef = (v: string) => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(v)) return undefined;
  if (Number(v.slice(0, 4)) < 100) { yearFixed = true; return `20${v.slice(2)}`; }
  return v;
};

/** Saves one intake step and moves to the next (System Description 4.7). Nothing is final until step 7. */
export async function POST(req: Request, { params }: { params: Promise<{ draftId: string }> }) {
  const { draftId } = await params;
  const form = await req.formData();
  const locale = isLocale(str(form, "locale")) ? str(form, "locale") : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const draft = await getDraft(auth.session, draftId);
  if (!draft || draft.status !== "open") return go(req, `/${locale}/records`);
  const step = Number(str(form, "step"));
  const base = `/${locale}/records/new/${draftId}`;
  const patch: Partial<IntakeData> = {};
  // the entry may begin from the application number instead of a document (Founder, 30 Nov 2026)
  const byNumber = str(form, "by") === "number";

  if (byNumber) {
    const registry = str(form, "registry_code", 2).toUpperCase();
    const number = str(form, "application_no", 60);
    if (!/^[A-Z]{2}$/.test(registry) || !number) return go(req, `${base}/5`, { error: "required" });
    patch.registry_code = registry;
    patch.application_no = number;
  } else if (step === 1) {
    const manager = str(form, "manager");
    patch.manager = manager === "agency" ? "agency" : "self";
    if (patch.manager === "agency") patch.agency_account_id = str(form, "agency_account_id", 40) || undefined;
  } else if (step === 2) {
    const registry = str(form, "registry_code", 2).toUpperCase();
    const stage = str(form, "stage");
    if (!/^[A-Z]{2}$/.test(registry) || !(INTAKE_STAGES as string[]).includes(stage)) return go(req, `${base}/2`, { error: "required" });
    patch.registry_code = registry;
    patch.stage = stage as IntakeData["stage"];
    // the number may be given here, early, so that what the registry published can fill the next steps (migration 0125)
    const early = str(form, "application_no", 60);
    if (early || form.has("application_no")) patch.application_no = early || undefined;
  } else if (step === 3) {
    const type = str(form, "mark_type");
    if (!["word", "device", "combined"].includes(type)) return go(req, `${base}/3`, { error: "required" });
    patch.mark_type = type as IntakeData["mark_type"];
    patch.mark_text_ar = str(form, "mark_text_ar") || undefined;
    patch.mark_text_en = str(form, "mark_text_en") || undefined;
    patch.classes = form.getAll("classes").map((v) => Number(v)).filter((n) => Number.isInteger(n));
    patch.goods = str(form, "goods", 4000) || undefined;
    if (type !== "device" && !patch.mark_text_ar && !patch.mark_text_en) return go(req, `${base}/3`, { error: "markText" });
  } else if (step === 4) {
    patch.application_no = str(form, "application_no", 60) || undefined;
    patch.filing_date = dateOrUndef(str(form, "filing_date"));
    patch.acceptance_date = dateOrUndef(str(form, "acceptance_date"));
    patch.publication_date = dateOrUndef(str(form, "publication_date"));
    patch.opposition_end = dateOrUndef(str(form, "opposition_end"));
    patch.registration_no = str(form, "registration_no", 60) || undefined;
    patch.registration_date = dateOrUndef(str(form, "registration_date"));
    patch.expiry_date = dateOrUndef(str(form, "expiry_date"));
    patch.renewal_date = dateOrUndef(str(form, "renewal_date"));
  } else if (step === 5) {
    // documents are added by the upload handler; this just advances
  } else {
    return go(req, `${base}/1`);
  }
  // a value typed by the user replaces a read one and no longer carries a document source
  const sources = { ...(draft.data._sources ?? {}) };
  for (const [k, v] of Object.entries(patch)) if (k !== "_sources" && JSON.stringify(v) !== JSON.stringify((draft.data as Record<string, unknown>)[k])) delete sources[k];
  // what the registry published about this number fills what is still empty (Founder, 29 Nov 2026): proposed, with the
  // bulletin as its source, and saved only when the user accepts the review. A failed look-up never stops the entry.
  let proposed = 0;
  let found = false;
  if (byNumber || step === 2 || step === 4) {
    const now = { ...draft.data, ...patch } as IntakeData;
    const asked = `${now.registry_code ?? ""}|${now.application_no ?? ""}`;
    // asked again by "Find and fill" even when the number is the one already entered (found 30 Nov 2026: the same number said "not found")
    if (now.registry_code && now.application_no && (byNumber || asked !== `${draft.data.registry_code ?? ""}|${draft.data.application_no ?? ""}`)) {
      // what an earlier number had proposed leaves with that number; a value the user typed carries no source and stays
      for (const [k, v] of Object.entries(sources)) if (v?.published) {
        (patch as Record<string, unknown>)[k] = k === "classes" ? [] : null; (now as Record<string, unknown>)[k] = undefined; delete sources[k];
      }
      patch._published = null;
      try {
        const pub = await publishedFor(auth.session, now.registry_code, now.application_no);
        if (pub) {
          found = true;
          const t = translator(locale as Parameters<typeof translator>[0]);
          const label = t("intake.publishedSource", { registry: now.registry_code, issue: pub.issue_no ?? "—", date: formatDate(pub.publication_date, locale as Parameters<typeof formatDate>[1]) });
          const got = proposePublished(now, pub, label, pub.page ? t("intake.publishedPage", { page: String(pub.page) }) : null);
          Object.assign(patch, got.patch); Object.assign(sources, got.sources); proposed = got.filled.length;
        }
      } catch (err) { console.error(JSON.stringify({ level: "error", at: "intake.published", message: (err as Error).message })); }
    }
  }
  (patch as IntakeData)._sources = sources;
  await saveDraftStep(auth.session, draftId, byNumber ? 2 : step, patch);
  if (byNumber) {
    if (!found) return go(req, `${base}/2`, { notice: "notPublished" });
    return go(req, readyForReview({ ...draft.data, ...patch } as IntakeData) ? `${base}/6` : `${base}/3`, { notice: "published" });
  }
  if (yearFixed) { yearFixed = false; return go(req, `${base}/4`, { notice: "yearFixed" }); }
  // from the certificate straight to the review when it filled what the review needs; each field there has its "Change" link
  // a step opened from the review's "Change" link returns to the review (Founder, 29 Nov 2026)
  if (str(form, "ret") === "review") return go(req, `${base}/6`);
  if ((step === 5 || (step === 1 && draft.uploads.length > 0)) && readyForReview({ ...draft.data, ...patch } as IntakeData)) return go(req, `${base}/6`);
  return go(req, `${base}/${nextStep(step, stepOrder(draft.data._one_manager))}`, proposed ? { notice: "published" } : undefined);
}
