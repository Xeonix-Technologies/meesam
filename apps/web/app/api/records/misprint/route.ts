import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { answerPrintFix } from "@/lib/printFix";

export const runtime = "nodejs";

/**
 * A misprint in the registry's print of a trademark the account holds (migration 0169): the holder says whether
 * Meesam's reading is right. Owners and agencies; a Viewer changes nothing (the guard).
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const record = String(form.get("record") ?? "");
  const fix = String(form.get("fix") ?? "");
  const answer = String(form.get("answer") ?? "");
  const uuid = /^[0-9a-f-]{36}$/;
  if (!uuid.test(record)) return go(req, `/${locale}/records`);
  const back = `/${locale}/records/${record}`;
  if (!uuid.test(fix) || (answer !== "right" && answer !== "not_right")) return go(req, back, { error: "generic" });
  try {
    await answerPrintFix(auth.session, record, fix, answer, String(form.get("note") ?? "").trim().slice(0, 600));
    return go(req, back, { saved: answer === "right" ? "misprintRight" : "misprintNotRight" });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "printFix.answer", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { error: "generic" });
  }
}
