import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";
import { addDraftUpload, createDraft, getDraft, replaceDraftData, saveDraftStep, setDraftUploadExtraction } from "./records";
import { extractionConfigured, mergeExtraction, readDocument } from "./extract";
import { readyForReview } from "./checks";
import { DOC_TYPES, storeUpload } from "./upload";

type Draft = NonNullable<Awaited<ReturnType<typeof getDraft>>>;

/**
 * Opens an "Add existing trademark" draft. "Who manages it" is a question only for an owner with an appointed agency;
 * an agency, and an owner without one, have one possible answer and the draft takes it (Founder, 29 Nov 2026).
 */
export async function openExistingDraft(s: Session): Promise<{ id: string; choice: boolean }> {
  const id = await createDraft(s, "existing");
  const choice = s.accountKind !== "agency_office" && ((await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) =>
    tx.execute(sql`SELECT 1 AS x FROM core.appointment a WHERE a.owner_account_id = ${s.accountId}::uuid AND a.status = 'accepted' AND a.ended_at IS NULL LIMIT 1`))) as unknown as unknown[]).length > 0;
  if (!choice) await saveDraftStep(s, id, 1, { manager: "self", _one_manager: true });
  return { id, choice };
}

/** What the reader says a document is, as a vault type code (item 43). Anything else stays as it was filed. */
const KIND_TYPE: Record<string, string> = { certificate: "ORC", application_receipt: "APP", publication: "PUB", renewal: "REN", power_of_attorney: "POA" };

/**
 * One file dropped or chosen in the entry wizard: stored, read, and the draft filled (Founder, 29 Nov 2026: upload,
 * read and continue in one step; Meesam identifies the type of document). The user no longer names the type: the
 * reader does, and until it has, the first file counts as the registration certificate. Returns the wizard step to
 * open next: the review when the draft holds what it needs, otherwise the certificate step with what happened.
 */
export async function uploadAndRead(s: Session, draft: Draft, file: File, docType: string | null): Promise<{ step: number; query: Record<string, string> }> {
  const given = docType && (DOC_TYPES as readonly string[]).includes(docType) ? docType : null;
  const provisional = given ?? (draft.uploads.some((u) => u.doc_type === "ORC") ? "OTH" : "ORC");
  const taken = new Set(draft.uploads.map((u) => u.object_key));
  const stored = await storeUpload(file, provisional, draft.data.registry_code ?? "XX", draft.data.registration_no ?? null, draft.data.application_no ?? null, taken, s);
  if ("error" in stored) return { step: 5, query: { error: stored.error } };
  await addDraftUpload(s, draft.id, stored);
  if (!extractionConfigured()) { await setDraftUploadExtraction(s, draft.id, stored.object_key, null, "skipped"); return { step: 5, query: { notice: "noReader" } }; }
  try {
    const ex = await readDocument(stored);
    if (!ex) { await setDraftUploadExtraction(s, draft.id, stored.object_key, null, "skipped"); return { step: 5, query: {} }; }
    const identified = given ?? KIND_TYPE[ex.document_kind ?? ""] ?? null;
    const fresh = await getDraft(s, draft.id);
    const merged = mergeExtraction(fresh?.data ?? draft.data, ex, stored.file_name);
    await replaceDraftData(s, draft.id, merged.data);
    await setDraftUploadExtraction(s, draft.id, stored.object_key, ex, "extracted", identified && identified !== provisional ? identified : undefined);
    const query: Record<string, string> = merged.filled.length ? { notice: "read", n: String(merged.filled.length) } : {};
    // the review opens whenever the draft holds what it needs, also when this file added nothing new to it
    if (readyForReview(merged.data)) return { step: 6, query };
    return { step: 5, query: merged.filled.length ? query : { notice: "readNothing" } };
  } catch (err) {
    console.error(JSON.stringify({ level: "error", at: "intake.read", message: (err as Error).message }));
    await setDraftUploadExtraction(s, draft.id, stored.object_key, null, "failed");
    return { step: 5, query: { notice: "readFailed" } };
  }
}
