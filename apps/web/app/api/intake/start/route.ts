import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { getDraft } from "@/lib/records";
import { openExistingDraft, uploadAndRead } from "@/lib/intake";

export const runtime = "nodejs";

/**
 * "Add existing trademark" by dropping the certificate on the Dashboard or the Portfolio (Founder, 29 Nov 2026):
 * opens the draft, stores and reads the file, and goes to the review. An owner with an appointed agency is first
 * asked who manages the mark.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const file = form.get("file");
  if (!(file instanceof File) || file.size === 0) return go(req, `/${locale}/records/new`);
  try {
    const { id, choice } = await openExistingDraft(auth.session);
    const draft = await getDraft(auth.session, id);
    if (!draft) return go(req, `/${locale}/records`);
    const base = `/${locale}/records/new/${id}`;
    const out = await uploadAndRead(auth.session, draft, file, null);
    return go(req, `${base}/${choice && !out.query.error ? 1 : out.step}`, out.query);
  } catch (err) {
    console.error(JSON.stringify({ level: "error", at: "intake.start", message: (err as Error).message }));
    return go(req, `/${locale}/records/new`);
  }
}
