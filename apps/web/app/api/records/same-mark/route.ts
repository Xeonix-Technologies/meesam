import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { dismissSameMark, stageSameMarks } from "@/lib/sameMark";

export const runtime = "nodejs";

/**
 * The other applications of the same mark (migration 0165): the ticked ones are staged as a bulk import, to review and
 * load as usual; "not mine" hides one number for good. Owners and agencies; a Viewer changes nothing (the guard).
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const record = String(form.get("record") ?? "");
  const back = `/${locale}/records/same-mark`;
  const q: Record<string, string> = /^[0-9a-f-]{36}$/.test(record) ? { record } : {};
  const action = String(form.get("action") ?? "");
  try {
    if (action.startsWith("not:")) {
      const id = action.slice(4);
      if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { ...q, error: "generic" });
      await dismissSameMark(auth.session, id);
      return go(req, back, { ...q, saved: "hidden" });
    }
    const ids = form.getAll("m").map(String).filter((v) => /^[0-9a-f-]{36}$/.test(v));
    const r = await stageSameMarks(auth.session, ids);
    if ("error" in r) return go(req, back, { ...q, error: r.error === "none" ? "none" : "generic" });
    return go(req, `/${locale}/records/import/${r.id}`);
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "sameMark", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { ...q, error: "generic" });
  }
}
