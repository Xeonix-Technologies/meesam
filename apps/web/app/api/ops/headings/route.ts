import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { removeHeadingRendering, setHeadingRendering } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → Class headings (migration 0241): the watch operations lead or a System Administrator approves a
 * registry's wording as one part of an edition's official class heading, or takes an approval away. The database checks
 * the role again and that the edition has that part.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/ops/headings`;
  const action = String(form.get("action") ?? "");
  const edition = String(form.get("edition") ?? "").slice(0, 40), cls = Number(form.get("cls") ?? 0);
  const stay: Record<string, string> = edition && cls ? { edition, cls: String(cls) } : {};
  try {
    if (action === "remove") {
      const id = String(form.get("id") ?? "");
      if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { error: "generic" });
      await removeHeadingRendering(session, id);
      return go(req, back, { saved: "removed" });
    }
    const wording = String(form.get("wording") ?? "").replace(/\s+/g, " ").trim().slice(0, 300);
    const note = String(form.get("note") ?? "").trim().slice(0, 500);
    const part = Number(form.get("part") ?? 0);
    const registry = String(form.get("registry") ?? "").trim().toUpperCase().slice(0, 4);
    if (!wording || !note || !Number.isInteger(part) || part < 1 || !Number.isInteger(cls) || cls < 1 || cls > 45 || !edition || !registry) return go(req, back, { ...stay, error: "required" });
    await setHeadingRendering(session, registry, cls, edition, part, wording, note);
    return go(req, back, { ...stay, saved: "approved" });
  } catch (e) {
    const err = e as { code?: string; cause?: { code?: string; message?: string }; message?: string };
    const code = err.cause?.code ?? err.code ?? "";
    if (code === "P0002") return go(req, back, { ...stay, error: "part" });
    if (code === "22023") return go(req, back, { ...stay, error: "required" });
    console.error(JSON.stringify({ level: "error", at: "ops.headings", message: (err.cause?.message ?? err.message ?? "").slice(0, 200), code }));
    return go(req, back, { ...stay, error: "generic" });
  }
}
