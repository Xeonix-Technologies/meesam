import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { addAgentLink, removeAgentLink } from "@/lib/agentMarks";

export const runtime = "nodejs";

/** System Admin → Agents in the bulletins: tie an agency account to a printed name, or untie it. System administrators only here; the database also admits the watch lead. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  const action = String(form.get("action") ?? "");
  const registry = String(form.get("registry") ?? "").trim().toUpperCase().slice(0, 4);
  const back = `/${locale}/admin/agents`;
  const more: Record<string, string> = registry ? { registry } : {};
  try {
    if (action === "add") {
      const accountId = String(form.get("account_id") ?? "");
      const name = String(form.get("name") ?? "").trim().slice(0, 300);
      if (!/^[0-9a-f-]{36}$/.test(accountId) || !registry || !name) return go(req, back, { ...more, error: "required" });
      // the tie is made only once staff have ticked the line that names the printed name and the agency (Founder, 16 Dec 2026)
      if (form.get("confirm") !== "1") return go(req, back, { ...more, error: "confirm" });
      await addAgentLink(session, accountId, registry, name);
      // the other printed names of the same office that staff ticked under the line (Founder, 15 Dec 2026); a name tied
      // meanwhile, or no longer printed, is passed over and the others are still tied
      const also = [...new Set(form.getAll("also").map((v) => String(v).trim().slice(0, 300)).filter((v) => v && v !== name))].slice(0, 20);
      let extra = 0;
      for (const other of also) {
        try { await addAgentLink(session, accountId, registry, other); extra += 1; }
        catch (e2) { const c = (e2 as { code?: string; cause?: { code?: string } }).cause?.code ?? (e2 as { code?: string }).code ?? ""; if (c !== "23505" && c !== "P0002") throw e2; }
      }
      return go(req, back, { ...more, saved: extra ? "tiedMore" : "tied" });
    }
    if (action === "remove") {
      const id = String(form.get("id") ?? "");
      if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { ...more, error: "generic" });
      await removeAgentLink(session, id);
      return go(req, back, { ...more, saved: "untied" });
    }
  } catch (e) {
    const err = e as { code?: string; cause?: { code?: string }; message?: string };
    const code = err.cause?.code ?? err.code ?? "";
    if (code === "P0002") return go(req, back, { ...more, error: "unknownName" });
    if (code === "23505") return go(req, back, { ...more, error: "taken" });
    if (code === "22023") return go(req, back, { ...more, error: "required" });
    console.error(JSON.stringify({ level: "error", at: "admin.agents", message: (err.message ?? "").slice(0, 200), code }));
  }
  return go(req, back, { ...more, error: "generic" });
}
