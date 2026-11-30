import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { stageAgentMarks } from "@/lib/agentMarks";

export const runtime = "nodejs";

/** An agency adds its own marks from the bulletins: the chosen ones (or all) are staged as a bulk import, to review and load as usual. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  if (auth.session.accountKind !== "agency_office") return new NextResponse(null, { status: 404 });
  const back = `/${locale}/records/bulletins`;
  const ids = form.getAll("m").map(String).filter((v) => /^[0-9a-f-]{36}$/.test(v));
  try {
    const r = await stageAgentMarks(auth.session, form.get("action") === "all" ? "all" : ids);
    if ("error" in r) return go(req, back, { error: r.error === "none" ? "none" : "generic" });
    return go(req, `/${locale}/records/import/${r.id}`);
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "agentMarks.stage", message: (e as Error).message }));
    return go(req, back, { error: "generic" });
  }
}
