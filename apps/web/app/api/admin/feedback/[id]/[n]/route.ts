import { NextResponse } from "next/server";
import { getSession } from "@/lib/session";
import { feedbackAttachment, staffRoles } from "@/lib/staff";
import { getObject, vaultConfig } from "@/lib/s3";

export const runtime = "nodejs";

/** System Admin → Feedback: one screenshot of a note (migration 0199). System administrators only. */
export async function GET(_req: Request, { params }: { params: Promise<{ id: string; n: string }> }) {
  const { id, n } = await params;
  const session = await getSession();
  if (!session || !/^[0-9a-f-]{36}$/.test(id) || !/^[1-3]$/.test(n)) return new NextResponse(null, { status: 404 });
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  try {
    const a = await feedbackAttachment(id, Number(n));
    if (!a || !/^_feedback\/[0-9a-f-]{36}\/[1-3]\.(png|jpg|webp)$/.test(a.key)) return new NextResponse(null, { status: 404 });
    const obj = await getObject(vaultConfig(), a.key);
    return new NextResponse(new Uint8Array(obj.body), { headers: { "content-type": a.type, "content-disposition": "inline", "cache-control": "private, max-age=300", "x-content-type-options": "nosniff" } });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "admin.feedback.shot", message: (e as Error).message }));
    return new NextResponse(null, { status: 404 });
  }
}
