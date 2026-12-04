import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { answerLabel, decideWordEquiv, drawLabels, harvestWordEquiv, LABEL_KINDS } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → UAE pairs (migration 0160): the watch team draws pairs from the registry's published marks,
 * judges them, and decides word pairs. The database checks the role again and that the re-use register allows deriving.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("publication_reviewer")) return new NextResponse(null, { status: 404 });
  const registry = "AE";
  const action = String(form.get("action") ?? "");
  const kindRaw = String(form.get("kind") ?? "words");
  const kind = (LABEL_KINDS as readonly string[]).includes(kindRaw) || kindRaw === "wordpairs" ? kindRaw : "words";
  const back = `/${locale}/ops/labels`;
  try {
    if (action === "draw" && kind !== "wordpairs") await drawLabels(session, registry, kind);
    else if (action === "answer") {
      const id = String(form.get("id") ?? "");
      if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { kind, error: "generic" });
      await answerLabel(session, id, String(form.get("answer") ?? ""));
    } else if (action === "harvest") await harvestWordEquiv(session, registry);
    else if (action === "decide") await decideWordEquiv(session, registry, String(form.get("latin") ?? "").slice(0, 100), String(form.get("arabic") ?? "").slice(0, 100), String(form.get("decided") ?? ""));
    else return go(req, back, { kind, error: "generic" });
  } catch (e) {
    const code = (e as { cause?: { code?: string } }).cause?.code;
    console.error(JSON.stringify({ level: "error", at: "ops.labels", action, message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { kind, error: code === "22023" && action === "draw" ? "reuse" : "generic" });
  }
  return go(req, back, { kind, ...(action === "draw" || action === "harvest" ? { saved: action } : {}) });
}
