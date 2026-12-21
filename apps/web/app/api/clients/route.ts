import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { joinOwnClients } from "@/lib/records";

export const runtime = "nodejs";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/**
 * Agency → Clients, "Join two clients" (Founder ruling 21 Dec 2026: "B. Yes"; migration 0237): the trademarks filed under
 * the first client move under the second and the first name is kept as a spelling of the second. Any user of the agency
 * except a Viewer, and only after the tick that names what will happen.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/clients`;
  const s = auth.session;
  if (s.accountKind !== "agency_office" || s.role === "viewer") return go(req, back, { error: "generic" });
  const from = String(form.get("from") ?? ""), into = String(form.get("into") ?? "");
  if (!UUID.test(from) || !UUID.test(into) || from === into) return go(req, back, { error: "joinSame" });
  if (form.get("confirm") !== "1") return go(req, back, { error: "joinConfirm" });
  try {
    await joinOwnClients(s, from, into);
    return go(req, back, { saved: "joined" });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "clients.join", message: (e as Error).message.slice(0, 200) }));
    return go(req, back, { error: "generic" });
  }
}
