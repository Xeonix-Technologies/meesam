import { NextResponse } from "next/server";
import { requireVerified } from "@/lib/guard";
import { alertPublishedPicture } from "@/lib/alerts";
import { getObject, vaultConfig } from "@/lib/s3";

export const runtime = "nodejs";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/**
 * The picture a registry printed for the published mark of one alert, for the account the alert belongs to
 * (migration 0143). The database answers only for the account's own alert and only where the re-use register
 * allows showing; the picture is streamed through the app and is never a public link.
 */
export async function GET(req: Request) {
  const auth = await requireVerified(req, "en");
  if ("response" in auth) return auth.response;
  const id = new URL(req.url).searchParams.get("alert") ?? "";
  if (!UUID.test(id)) return new NextResponse("Not found", { status: 404 });
  const key = await alertPublishedPicture(auth.session, id);
  if (!key) return new NextResponse("Not found", { status: 404 });
  try {
    const obj = await getObject(vaultConfig("PUBLICATIONS"), key);
    return new NextResponse(new Uint8Array(obj.body), { headers: { "content-type": obj.contentType ?? "image/png", "cache-control": "private, max-age=300", "content-disposition": "inline" } });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "alerts.picture", message: (e as Error).message }));
    return new NextResponse("Not found", { status: 404 });
  }
}
