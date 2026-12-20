import { createHash } from "node:crypto";
import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";
import { ALLOWED_UPLOAD_TYPES, MAX_UPLOAD_BYTES, putObject, vaultConfig, vaultKey } from "./s3";

/**
 * The vault names already in use anywhere in Meesam that share this key's stem (migration 0115): the same number,
 * date and type can come up again after a removal or in a second account, and a name is never given twice.
 */
export async function vaultNamesTaken(s: Session, key: string): Promise<string[]> {
  const stem = key.replace(/\.[a-z0-9]+$/, "");
  const r = (await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`SELECT object_key AS k FROM core.fn_vault_names_taken(${stem}::text)`))) as unknown as Array<{ k: string }>;
  return r.map((x) => x.k);
}

export const DOC_TYPES = ["APP", "OAC", "RSP", "PUB", "OPP", "ORC", "REN", "DOU", "ASG", "LIC", "CNA", "POA", "LGR", "OTH"] as const;
export type DocType = (typeof DOC_TYPES)[number];
/** The mark's own image: a fifteenth code (Founder ruling 18 Nov 2026), set by the image upload, not chosen from the document list. */
export const MARK_IMAGE_TYPE = "IMG";

export interface StoredUpload { object_key: string; doc_type: string; file_name: string; content_type: string; size: number; sha256: string; uploaded_at: string }

/** Whether the registry keeps one number from filing to registration (`rules.numbers.one_number`, migration 0197). */
export async function registryOneNumber(s: Session, registryCode: string): Promise<boolean> {
  const r = (await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
    SELECT COALESCE(bool_or((p.rules -> 'numbers' ->> 'one_number')::boolean), false) AS one
      FROM registry.registry g JOIN registry.registry_profile p ON p.registry_id = g.id WHERE g.code = ${registryCode}`))) as unknown as Array<{ one: boolean }>;
  return Boolean(r[0]?.one);
}

/** Validates, names per item 43 and stores one uploaded file in the vault bucket. */
export async function storeUpload(file: File, docType: string, registryCode: string, registrationNo: string | null, applicationNo: string | null, taken: Set<string>, s: Session): Promise<StoredUpload | { error: string }> {
  if (docType !== MARK_IMAGE_TYPE && !(DOC_TYPES as readonly string[]).includes(docType)) return { error: "docType" };
  const ext = ALLOWED_UPLOAD_TYPES[file.type];
  if (!ext) return { error: "fileType" };
  if (file.size === 0 || file.size > MAX_UPLOAD_BYTES) return { error: "fileSize" };
  const body = Buffer.from(await file.arrayBuffer());
  const sha256 = createHash("sha256").update(body).digest("hex");
  let name = vaultKey(registrationNo, applicationNo, new Date(), docType, ext, await registryOneNumber(s, registryCode));
  let key = `${registryCode}/${name}`;
  for (const k of await vaultNamesTaken(s, key)) taken.add(k);
  const first = name;
  for (let n = 2; taken.has(key); n++) {
    name = first.replace(/\.([a-z0-9]+)$/, `_${n}.$1`);
    key = `${registryCode}/${name}`;
  }
  await putObject(vaultConfig(), key, body, file.type);
  return { object_key: key, doc_type: docType, file_name: file.name.slice(0, 200), content_type: file.type, size: body.length, sha256, uploaded_at: new Date().toISOString() };
}
