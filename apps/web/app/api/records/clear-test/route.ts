import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { clearTestData, testClearOn } from "@/lib/records";

export const runtime = "nodejs";

/**
 * "Clear my test data" (Founder ruling 29 Nov 2026; migration 0114). Exists only where TEST_DATA_CLEAR=on (staging;
 * never production): elsewhere the route answers 404. The account's administrator removes all of the account's
 * trademarks at once; the database checks the role and keeps the rows and their audit history.
 */
export async function POST(req: Request) {
  if (!testClearOn()) return new NextResponse(null, { status: 404 });
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/records`;
  if (form.get("confirm") !== "1") return go(req, back, { error: "clearConfirm" });
  try {
    const n = await clearTestData(auth.session);
    console.log(JSON.stringify({ level: "info", at: "records.clear-test", account: auth.session.accountId, by: auth.session.userId, removed: n }));
  } catch (e) {
    const err = e as Error & { cause?: { code?: string; message?: string } };
    console.error(JSON.stringify({ level: "error", at: "records.clear-test", code: err.cause?.code ?? null, message: err.cause?.message ?? err.message }));
    return go(req, back, { error: "clearAdmin" });
  }
  return go(req, back, { saved: "cleared" });
}
