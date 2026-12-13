import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { recordEvents, toIcs } from "@/lib/calendar";
import { publicBase, requireVerified } from "@/lib/guard";

export const runtime = "nodejs";

/** "Add all dates to my calendar" for one trademark: one calendar file with every open date of its "Next dates", reminders included (Founder, 13 Dec 2026). Row-level security decides whose trademark it is. */
export async function GET(req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const l = new URL(req.url).searchParams.get("locale") ?? "";
  const locale = isLocale(l) ? l : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  if (!/^[0-9a-f-]{36}$/.test(id)) return new NextResponse("Not found", { status: 404 });
  const events = await recordEvents(auth.session, id);
  if (events.length === 0) return new NextResponse("Not found", { status: 404 });
  return new NextResponse(toIcs(events, locale, publicBase(req)), {
    headers: { "content-type": "text/calendar; charset=utf-8", "content-disposition": 'attachment; filename="meesam-dates.ics"', "cache-control": "private, no-store" },
  });
}
