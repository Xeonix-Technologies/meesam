import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { isLocale } from "@meesam/i18n";
import { db } from "@/lib/db";
import { go, requireVerified } from "@/lib/guard";
import { addDocument, recordNumbers, setMarkImage } from "@/lib/records";
import { storeUpload } from "@/lib/upload";
import { NextResponse } from "next/server";
import { getSession } from "@/lib/session";
import { publishedPictureKey } from "@/lib/intake";
import { getObject, vaultConfig } from "@/lib/s3";

export const runtime = "nodejs";

const IMAGE_TYPES = new Set(["image/png", "image/jpeg", "image/webp"]);
const MAX_IMAGE_BYTES = 5 * 1024 * 1024;

/**
 * Upload or replace the mark's image (Mark and classes tab). The file is a vault document and the
 * record points at it; the previous image stays in the vault as history (item 43: nothing is deleted).
 * Founder ruling 18 Nov 2026: the mark image is filed under its own document type, IMG (a 15th code).
 */
export async function POST(req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/records/${id}`;
  let file = form.get("file");
  // "Use the bulletin's picture" (Founder, 30 Nov 2026; migration 0126): the picture the registry printed for this number is
  // taken as the mark's image because a user said so. It is filed like an uploaded image, and a better one can replace it.
  const fromBulletin = form.get("from") === "bulletin";
  if (fromBulletin) {
    try {
      const key = await publishedPictureKey(auth.session, id);
      if (!key) return go(req, back, { error: "imageType", tab: "mark" });
      const obj = await getObject(vaultConfig("PUBLICATIONS"), key);
      file = new File([new Uint8Array(obj.body) as unknown as BlobPart], "bulletin.png", { type: "image/png" });
    } catch (err) {
      console.error(JSON.stringify({ level: "error", at: "record.image.bulletin", message: (err as Error).message }));
      return go(req, back, { error: "vault", tab: "mark" });
    }
  }
  if (!(file instanceof File) || !IMAGE_TYPES.has(file.type)) return go(req, back, { error: "imageType", tab: "mark" });
  if (file.size === 0 || file.size > MAX_IMAGE_BYTES) return go(req, back, { error: "imageSize", tab: "mark" });
  const numbers = await recordNumbers(auth.session, id);
  if (!numbers) return go(req, `/${locale}/records`);
  const ctx = { accountId: auth.session.accountId, userId: auth.session.userId };
  const existing = (await withAccount(db(), ctx, (tx) => tx.execute(sql`SELECT object_key FROM core.document WHERE record_id = ${id}::uuid`))) as unknown as Array<{ object_key: string }>;
  const taken = new Set(existing.map((e) => e.object_key));
  const registry = (await withAccount(db(), ctx, (tx) =>
    tx.execute(sql`SELECT g.code FROM core.record r JOIN registry.registry g ON g.id = r.registry_id WHERE r.id = ${id}::uuid`))) as unknown as Array<{ code: string }>;
  try {
    const stored = await storeUpload(file, "IMG", registry[0]?.code ?? "XX", numbers.registration_no, numbers.application_no, taken, auth.session);
    if ("error" in stored) return go(req, back, { error: stored.error, tab: "mark" });
    // the bulletin's picture counts as the clear image once a user has taken it (Founder ruling 30 Nov 2026); it is marked so that the page keeps asking for the holder's own
    const docId = await addDocument(auth.session, id, fromBulletin ? { ...stored, source: "registry_bulletin" } : stored);
    await setMarkImage(auth.session, id, docId);
  } catch (err) {
    console.error(JSON.stringify({ level: "error", at: "record.image", message: (err as Error).message }));
    return go(req, back, { error: "vault", tab: "mark" });
  }
  return go(req, back, { tab: "mark", saved: "1" });
}

/** The bulletin's picture of this trademark's own number, shown to its holder beside the image box so that it can be taken or bettered. */
export async function GET(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const session = await getSession();
  if (!session || !/^[0-9a-f-]{36}$/.test(id)) return new NextResponse(null, { status: 404 });
  try {
    const key = await publishedPictureKey(session, id);
    if (!key) return new NextResponse(null, { status: 404 });
    const obj = await getObject(vaultConfig("PUBLICATIONS"), key);
    return new NextResponse(new Uint8Array(obj.body), { headers: { "content-type": "image/png", "content-disposition": "inline", "cache-control": "private, max-age=600", "x-content-type-options": "nosniff" } });
  } catch (err) {
    console.error(JSON.stringify({ level: "error", at: "record.image.published", message: (err as Error).message }));
    return new NextResponse(null, { status: 404 });
  }
}
