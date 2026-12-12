import { isLocale, pickText, type Locale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { getRecord, numberProblem, recordNumbers, updateCertificate, setPriorityClaimed } from "@/lib/records";
import { certificateDatesInUse, correctCertificate, fillFromCertificate, type CorrectionField } from "@/lib/certificate";
import { sendCorrectionMail } from "@/lib/mail";

export const runtime = "nodejs";
// a two-digit year typed into a date field arrives as 00yy; read it as 20yy
const date = (v: FormDataEntryValue | null) => (typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) ? (Number(v.slice(0, 4)) < 100 ? `20${v.slice(2)}` : v) : null);
const text = (v: FormDataEntryValue | null) => (typeof v === "string" && v.trim() ? v.trim().slice(0, 60) : null);

export async function POST(req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/records/${id}`;
  const numbers = { application_no: text(form.get("application_no")), registration_no: text(form.get("registration_no")) };
  const before = await recordNumbers(auth.session, id);
  const typed = { filing_date: date(form.get("filing_date")), registration_date: date(form.get("registration_date")), expiry_date: date(form.get("expiry_date")) };
  // A mark that is not active and whose own certificate was read has its dates from the certificate. A date typed
  // here that the certificate does not show was saved, and silently put back at the next step (Founder's scenario 4,
  // 12 Dec 2026). It is a correction, and goes the way of every correction (ruling of 28 Nov 2026): checked against
  // the certificate and the publication, then accepted or held, and said so. The record keeps the certificate's date meanwhile.
  const cert = await certificateDatesInUse(auth.session, id).catch(() => null);
  const differs = cert ? (["filing_date", "registration_date", "expiry_date"] as const).filter((f) => typed[f] && cert[f] && typed[f] !== cert[f]) : [];
  const dates = { ...typed };
  for (const f of differs) dates[f] = cert![f];
  try {
    await updateCertificate(auth.session, id, { ...numbers, ...dates });
  } catch (e) {
    const err = e as Error & { cause?: { code?: string; message?: string; constraint_name?: string; constraint?: string } };
    console.error(JSON.stringify({ level: "error", at: "record.certificate", record: id, code: err.cause?.code ?? null, message: err.cause?.message ?? err.message }));
    // 23505: the number is on an active trademark of another holder, or already in this account (migration 0111). Nothing was saved.
    return go(req, back, { tab: "certificate", error: numberProblem(e) ?? (err.cause?.code === "23505" ? "numberTaken" : err.cause?.code === "42501" ? "notAllowed" : "generic") });
  }
  await setPriorityClaimed(auth.session, id, form.get("priority_claimed") === "1");
  // the number was corrected: if it is now the certificate's, the dates are taken from the certificate (Founder, 28 Nov 2026)
  const changed = before && ((numbers.application_no ?? before.application_no) !== before.application_no || (numbers.registration_no ?? before.registration_no) !== before.registration_no);
  const filled = changed ? await fillFromCertificate(auth.session, id) : false;
  if (differs.length) {
    let held = false;
    try {
      for (const f of differs) {
        const out = await correctCertificate(auth.session, id, f as CorrectionField, typed[f]!);
        if (out.state === "accepted") continue;
        held = true;
        const r = await getRecord(auth.session, id);
        const mark = r ? pickText(r.mark_text, locale) || r.registration_no || r.application_no || "" : "";
        await Promise.allSettled(out.alert.map((x) => sendCorrectionMail(x.email, x.name, (isLocale(x.locale) ? x.locale : "en") as Locale, x.staff ? "heldStaff" : "held",
          { mark, field: f, value: typed[f]!, note: "", path: x.staff ? "admin/certificates" : `records/${id}` })));
      }
    } catch (e) {
      const code = (e as Error & { cause?: { code?: string } }).cause?.code;
      console.error(JSON.stringify({ level: "error", at: "record.certificate.correction", record: id, code: code ?? null, message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
      return go(req, back, { tab: "certificate", error: code === "42501" ? "notAllowed" : code === "55000" ? "certNotYet" : "generic" });
    }
    return held ? go(req, back, { tab: "certificate", error: "certHeld" }) : go(req, back, { tab: "certificate", saved: "certCorrected" });
  }
  return go(req, back, { tab: "certificate", saved: filled ? "fromCertificate" : "1" });
}
