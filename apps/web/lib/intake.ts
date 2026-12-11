import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";
import { addDraftUpload, createDraft, getDraft, replaceDraftData, saveDraftStep, setDraftUploadExtraction } from "./records";
import { extractionConfigured, mergeExtraction, otherNumber, readDocument } from "./extract";
import { readyForReview, type IntakeData } from "./checks";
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
    // a document that states another mark's number fills nothing: the step says so and the user chooses (11 Dec 2026)
    if (otherNumber(fresh?.data ?? draft.data, ex)) {
      await setDraftUploadExtraction(s, draft.id, stored.object_key, ex, "extracted", identified && identified !== provisional ? identified : undefined);
      return { step: 5, query: { notice: "otherNumber" } };
    }
    // the reader says the copy is too poor to read safely: nothing is taken, a clearer copy is asked for
    if (ex.legible === false) return { step: 5, query: { notice: "poorCopy" } };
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


// ---- What the registry published about the number being entered (Founder, 29 Nov 2026; migration 0125) ----

export interface Published { mark_text_ar: string | null; mark_text_en: string | null; classes: number[] | null; publication_date: string; issue_no: string | null; goods: string | null; applicant: string | null; page: number | null; filing_date: string | null; oppose_until: string | null; has_picture: boolean }
/** The latest publication of one exact number at one registry, where the re-use register allows showing; null when there is none. */
export async function publishedFor(s: Session, registryCode: string, number: string): Promise<Published | null> {
  const rows = (await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
    SELECT mark_text_ar, mark_text_en, classes, publication_date::text, issue_no, goods, applicant, page, filing_date::text, oppose_until::text, has_picture FROM watch.fn_published_for(${registryCode}, ${number})`))) as unknown as Published[];
  return rows[0] ?? null;
}
/**
 * Proposes the published values for the fields the entry still leaves empty. Nothing the user typed or a document gave
 * is replaced; each proposed field carries the bulletin as its source, shown on the review, where accepting saves it as
 * the user's own entry (rule 13: the published data and the record stay apart).
 */
export function proposePublished(data: IntakeData, pub: Published, label: string, pageNote: string | null): { patch: Partial<IntakeData>; sources: NonNullable<IntakeData["_sources"]>; filled: string[] } {
  const patch: Partial<IntakeData> = {};
  const sources: NonNullable<IntakeData["_sources"]> = {};
  const filled: string[] = [];
  const src = { file: label, quote: pageNote, confidence: 1, published: true };
  const note = (k: string) => { sources[k] = src; filled.push(k); };
  if (!data.mark_text_ar && pub.mark_text_ar) { patch.mark_text_ar = pub.mark_text_ar.slice(0, 200); note("mark_text_ar"); }
  if (!data.mark_text_en && pub.mark_text_en) { patch.mark_text_en = pub.mark_text_en.slice(0, 200); note("mark_text_en"); }
  if (!data.classes?.length && pub.classes?.length) { patch.classes = pub.classes.map(Number); note("classes"); }
  if (!data.goods && pub.goods) { patch.goods = pub.goods; note("goods"); }
  if (!data.publication_date && pub.publication_date) { patch.publication_date = pub.publication_date; note("publication_date"); }
  if (!data.filing_date && pub.filing_date) { patch.filing_date = pub.filing_date; note("filing_date"); }
  // the bulletin proves one thing about the stage: the mark was published. The user says whether it went further.
  if (!data.stage) { patch.stage = "published"; note("stage"); }
  patch._published = { issue_no: pub.issue_no, publication_date: pub.publication_date, oppose_until: pub.oppose_until, has_picture: pub.has_picture };
  return { patch, sources, filled };
}

/** Where the bulletin's picture of a trademark's own number is kept, for a record the caller can open (migration 0126); null when there is none. */
export async function publishedPictureKey(s: Session, recordId: string): Promise<string | null> {
  const rows = (await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`SELECT watch.fn_published_picture(${recordId}::uuid) AS k`))) as unknown as Array<{ k: string | null }>;
  const k = rows[0]?.k ?? null;
  // only a picture the worker cut out of an issue: never another object of the publications bucket
  return k && /\.marks\/[A-Za-z0-9_.-]+\.png$/.test(k) ? k : null;
}
