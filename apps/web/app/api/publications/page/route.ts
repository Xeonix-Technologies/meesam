import { NextResponse } from "next/server";
import { isLocale, translator } from "@meesam/i18n";
import { accountMarkPage, accountNoticePage } from "@/lib/publications";
import { getObject, vaultConfig } from "@/lib/s3";
import { getSession } from "@/lib/session";

export const runtime = "nodejs";

/**
 * The bulletin page(s) on which one mark is printed, for the account that has this mark on its own Publications list
 * (its own trademark, or the mark of one of its watch alerts; Founder, 12 Dec 2026; migration 0207). The database says
 * whether the mark is on the list. Only the cut page(s) are given, never the registry's whole file. While the worker
 * is still cutting them, a small page waits and refreshes.
 */
export async function GET(req: Request) {
  const session = await getSession();
  if (!session) return new NextResponse(null, { status: 404 });
  if (!session.isStaff && session.verificationStatus !== "verified") return new NextResponse(null, { status: 404 });
  const q = new URL(req.url).searchParams;
  const mark = q.get("mark") ?? "";
  const notice = q.get("notice") ?? "";
  const uuid = /^[0-9a-f-]{36}$/;
  if (!uuid.test(mark) && !uuid.test(notice)) return new NextResponse(null, { status: 404 });
  let key: string | null;
  try { key = uuid.test(mark) ? await accountMarkPage(session, mark) : await accountNoticePage(session, notice); } catch { return new NextResponse(null, { status: 404 }); }
  if (!key) {
    const lr = q.get("locale") ?? ""; const locale = isLocale(lr) ? lr : "en"; const t = translator(locale);
    const esc = (x: string) => x.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);
    const html = `<!DOCTYPE html><html lang="${locale}" dir="${locale === "ar" ? "rtl" : "ltr"}"><head><meta charset="utf-8"><meta http-equiv="refresh" content="5"><title>${esc(t("publications.pageTitle"))}</title>` +
      `<style>body{font:16px/1.5 system-ui,sans-serif;margin:3rem;color:#1a2233}</style></head><body><p>${esc(t("publications.pageCutting"))}</p></body></html>`;
    return new NextResponse(html, { headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } });
  }
  try {
    const obj = await getObject(vaultConfig("PUBLICATIONS"), key);
    return new NextResponse(new Uint8Array(obj.body), { headers: { "content-type": "application/pdf", "content-disposition": "inline", "cache-control": "private, no-store", "x-content-type-options": "nosniff" } });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "publications.page", message: (e as Error).message }));
    return new NextResponse(null, { status: 404 });
  }
}
