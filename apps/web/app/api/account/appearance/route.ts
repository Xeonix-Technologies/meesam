import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { setAppearance } from "@/lib/appearance";

export const runtime = "nodejs";

/** Settings → Appearance (migration 0200): the signed-in login's own page background. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const back = `/${locale}/settings`;
  try {
    await setAppearance(session, form.get("appearance") === "white" ? "white" : "default");
    return go(req, back, { saved: "appearance" }, "appearance");
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "account.appearance", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
    return go(req, back, { error: "generic" }, "appearance");
  }
}
