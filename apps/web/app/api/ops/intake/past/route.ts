import { NextResponse } from "next/server";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { addPastIssue, MAX_MANUAL_BYTES } from "@/lib/ops";

export const runtime = "nodejs";
export const maxDuration = 300;

/**
 * "Load past issues" (Founder rulings 29 Nov 2026; migration 0118): one past issue, packed by the console into one
 * archive, from the watch operations lead. Answers in JSON to the console's loader, which sends the issues one after
 * another. The database checks the role again, and that the issue's date is past.
 */
export async function POST(req: Request) {
  const no = (problem: string, status = 200) => NextResponse.json({ ok: false, problem }, { status });
  const session = await getSession();
  if (!session || !(await staffRoles(session)).includes("watch_lead")) return new NextResponse(null, { status: 404 });
  if (Number(req.headers.get("content-length") ?? 0) > MAX_MANUAL_BYTES + 1024 * 1024) { await req.body?.cancel().catch(() => undefined); return no("tooLarge"); }
  let form: FormData;
  try { form = await req.formData(); } catch { return no("generic", 400); }
  const sourceId = String(form.get("source") ?? "");
  const issueNo = String(form.get("issue_no") ?? "").trim().slice(0, 80);
  const publishedOn = String(form.get("published_on") ?? "");
  const file = form.get("file");
  if (!/^[0-9a-f-]{36}$/.test(sourceId) || !issueNo || !/^\d{4}-\d{2}-\d{2}$/.test(publishedOn) || !(file instanceof File) || file.size === 0) return no("required");
  if (file.size > MAX_MANUAL_BYTES) return no("tooLarge");
  const out = await addPastIssue(session, sourceId, issueNo, publishedOn, file.name, Buffer.from(await file.arrayBuffer()));
  return out.ok ? NextResponse.json({ ok: true, completed: out.completed === true, already: out.already === true }) : NextResponse.json({ ok: false, problem: out.problem, detail: out.detail });
}
