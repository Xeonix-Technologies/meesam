import { execFile } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import { publishedPictureKey } from "./intake";
import { addDocument, profileRules, setMarkImage } from "./records";
import { getObject, vaultConfig } from "./s3";
import type { Session } from "./session";
import { storeUpload } from "./upload";

/**
 * The mark's image has three sources and Meesam uses the best one (Founder ruling 11 Dec 2026):
 *   1. the image the owner or the agency added: always the one in use, never replaced by Meesam;
 *   2. the picture inside the mark's own certificate;
 *   3. the picture the registry printed for the number in its bulletin.
 * Between 2 and 3 the one with more picture points is taken, the certificate's when they are equal. The image taken
 * is filed like an uploaded one, marked with where it came from, and the earlier file stays in the vault.
 *
 * A certificate's picture is taken out of the file as it is (pdfimages), never redrawn from the page. Which picture
 * of the file is the mark is data on the registry's profile (rules.certificate.picture: the page, and the sizes of
 * the office's own pictures to pass over, such as its header, its seal and its code square): the mark is the one
 * picture left. Where the profile says nothing, or more or fewer than one picture is left, nothing is taken.
 */
type PictureRule = { page?: number; skip?: Array<[number, number]>; min?: [number, number] };
type Taken = { png: Buffer; width: number; height: number };
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

function run(cmd: string, args: string[]): Promise<string> {
  return new Promise((resolve, reject) => execFile(cmd, args, { timeout: 30_000, maxBuffer: 4 * 1024 * 1024 }, (err, stdout) => (err ? reject(err) : resolve(String(stdout)))));
}

function pngSize(png: Buffer): { width: number; height: number } | null {
  return png.length > 24 && png.readUInt32BE(0) === 0x89504e47 ? { width: png.readUInt32BE(16), height: png.readUInt32BE(20) } : null;
}

export async function certificatePicture(pdf: Buffer, rule: PictureRule | undefined): Promise<Taken | null> {
  if (!rule?.skip?.length) return null;
  const dir = await mkdtemp(path.join(os.tmpdir(), "cert-"));
  try {
    const file = path.join(dir, "c.pdf");
    await writeFile(file, pdf);
    const page = String(rule.page ?? 1);
    const list = await run("pdfimages", ["-list", "-f", page, "-l", page, file]);
    const [minW, minH] = rule.min ?? [100, 50];
    const left = list.split("\n").map((l) => l.trim().split(/\s+/)).filter((c) => c[2] === "image")
      .map((c) => ({ num: Number(c[1]), w: Number(c[3]), h: Number(c[4]) }))
      .filter((i) => i.w >= minW && i.h >= minH && !rule.skip!.some(([w, h]) => w === i.w && h === i.h));
    if (left.length !== 1) return null;
    await run("pdfimages", ["-png", "-f", page, "-l", page, file, path.join(dir, "x")]);
    const png = await readFile(path.join(dir, `x-${String(left[0]!.num).padStart(3, "0")}.png`));
    const size = pngSize(png);
    return size ? { png, ...size } : null;
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

/** Takes the best picture Meesam can find by itself as the mark's image. Returns its source when one was taken. */
export async function bestMarkImage(s: Session, recordId: string): Promise<"certificate" | "registry_bulletin" | null> {
  const rec = ((await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT g.code, r.registration_no, r.application_no, r.mark_image_doc_id,
           (SELECT d.extracted ->> 'source' FROM core.document d WHERE d.id = r.mark_image_doc_id) AS src
      FROM core.record r JOIN registry.registry g ON g.id = r.registry_id WHERE r.id = ${recordId}::uuid`))) as unknown as Array<{ code: string; registration_no: string | null; application_no: string | null; mark_image_doc_id: string | null; src: string | null }>)[0];
  if (!rec) return null;
  // the holder's own image is the best there is
  if (rec.mark_image_doc_id && !rec.src) return null;

  const found: Array<Taken & { source: "certificate" | "registry_bulletin" }> = [];
  try {
    // only a certificate Meesam has read and whose number is this record's
    const certs = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
      SELECT d.object_key FROM core.document d JOIN core.certificate_reading c ON c.document_id = d.id JOIN core.record r ON r.id = d.record_id
       WHERE d.record_id = ${recordId}::uuid AND d.removed_at IS NULL AND d.doc_type IN ('ORC', 'REN') AND d.content_type = 'application/pdf'
         AND (c.application_no IN (r.application_no, r.registration_no) OR c.registration_no IN (r.application_no, r.registration_no))
       ORDER BY d.created_at DESC LIMIT 1`))) as unknown as Array<{ object_key: string }>;
    if (certs[0]) {
      const rules = (await profileRules(rec.code)) as { certificate?: { picture?: PictureRule } } | null;
      const obj = await getObject(vaultConfig(), certs[0].object_key);
      const pic = await certificatePicture(obj.body, rules?.certificate?.picture);
      if (pic) found.push({ ...pic, source: "certificate" });
    }
  } catch (err) {
    console.error(JSON.stringify({ level: "warn", at: "markImage.certificate", record: recordId, message: (err as Error).message }));
  }
  try {
    const key = await publishedPictureKey(s, recordId);
    if (key) {
      const png = (await getObject(vaultConfig("PUBLICATIONS"), key)).body;
      const size = pngSize(png);
      if (size) found.push({ png, ...size, source: "registry_bulletin" });
    }
  } catch (err) {
    console.error(JSON.stringify({ level: "warn", at: "markImage.bulletin", record: recordId, message: (err as Error).message }));
  }
  if (!found.length) return null;
  const best = found.sort((a, b) => b.width * b.height - a.width * a.height || (a.source === "certificate" ? -1 : 1))[0]!;
  if (rec.src === best.source) return null;

  const existing = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT object_key FROM core.document WHERE record_id = ${recordId}::uuid`))) as unknown as Array<{ object_key: string }>;
  const file = new File([new Uint8Array(best.png) as unknown as BlobPart], best.source === "certificate" ? "certificate.png" : "bulletin.png", { type: "image/png" });
  const stored = await storeUpload(file, "IMG", rec.code, rec.registration_no, rec.application_no, new Set(existing.map((e) => e.object_key)), s);
  if ("error" in stored) return null;
  const docId = await addDocument(s, recordId, { ...stored, source: best.source });
  await setMarkImage(s, recordId, docId);
  return best.source;
}
