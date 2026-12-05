import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { addManualIssue, MAX_MANUAL_BYTES } from "@/lib/ops";

export const runtime = "nodejs";
export const maxDuration = 300;

/**
 * Temporary collection by hand (Founder ruling 19 Nov 2026): the watch operations lead adds a publication they
 * downloaded from a registry whose site refuses Meesam's fetcher. Only for a source switched to "by hand";
 * the database checks the role and the switch again.
 */
export async function POST(req: Request) {
  const session = await getSession();
  // A file above the limit is refused before it is read: reading several hundred megabytes into the web service
  // stops it (seen 22 Nov 2026 with a 576 MB bulletin, answered by the host with error 502).
  const declared = Number(req.headers.get("content-length") ?? 0);
  if (declared > MAX_MANUAL_BYTES + 1024 * 1024) {
    const from = /\/(ar|en)\//.exec(req.headers.get("referer") ?? "")?.[1] ?? "en";
    await req.body?.cancel().catch(() => undefined);
    return go(req, `/${from}/ops/inbox`, { error: "tooLarge" }, "by-hand");
  }
  let form: FormData;
  try { form = await req.formData(); } catch { return new NextResponse(null, { status: 400 }); }
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("watch_lead")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/ops/inbox`;
  const sourceId = String(form.get("source") ?? "");
  const issueNo = String(form.get("issue_no") ?? "").trim().slice(0, 80);
  const publishedOn = String(form.get("published_on") ?? "");
  const file = form.get("file");
  if (!/^[0-9a-f-]{36}$/.test(sourceId) || !issueNo || !(file instanceof File) || file.size === 0) return go(req, back, { error: "required" }, "by-hand");
  if (file.size > MAX_MANUAL_BYTES) return go(req, back, { error: "tooLarge" }, "by-hand");
  const result = await addManualIssue(session, sourceId, issueNo, publishedOn, file.name, Buffer.from(await file.arrayBuffer()));
  return result.ok ? go(req, back, { saved: result.again ? "addedAgain" : "added" }) : go(req, back, { error: result.problem }, "by-hand");
}
