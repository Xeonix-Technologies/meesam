import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { addDraftUpload, getDraft, removeDraftUpload, replaceDraftData, setDraftUploadExtraction } from "@/lib/records";
import { extractionConfigured, mergeExtraction, otherNumber, readDocument, type Extraction } from "@/lib/extract";
import { readyForReview } from "@/lib/checks";
import { storeUpload } from "@/lib/upload";
import { uploadAndRead } from "@/lib/intake";
import { deleteObject, vaultConfig } from "@/lib/s3";

export const runtime = "nodejs";

export async function POST(req: Request, { params }: { params: Promise<{ draftId: string }> }) {
  const { draftId } = await params;
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const draft = await getDraft(auth.session, draftId);
  if (!draft || draft.status !== "open") return go(req, `/${locale}/records`);
  const filing = draft.kind === "filing";
  const stepRaw = Number(form.get("return_step"));
  const back = filing ? `/${locale}/records/request/${draftId}/${[3, 6].includes(stepRaw) ? stepRaw : 6}` : `/${locale}/records/new/${draftId}/5`;

  // "This entry is for the document's number": the entry starts again from that document. What was typed or proposed for
  // the earlier number goes (it belongs to another mark); who manages the mark and its client stay (Founder's test, 11 Dec 2026).
  const useDoc = form.get("use_document");
  if (typeof useDoc === "string" && useDoc && !filing) {
    const u = draft.uploads.find((x) => x.object_key === useDoc);
    const ex = (u?.extracted ?? null) as Extraction | null;
    if (u && ex && otherNumber(draft.data, ex)) {
      const d = draft.data as Record<string, unknown>;
      const kept: Record<string, unknown> = {};
      for (const k of ["manager", "agency_account_id", "_one_manager", "client_name", "client_id"]) if (d[k] !== undefined) kept[k] = d[k];
      const merged = mergeExtraction(kept as typeof draft.data, ex, u.file_name);
      await replaceDraftData(auth.session, draftId, merged.data);
      return go(req, `/${locale}/records/new/${draftId}/${readyForReview(merged.data) ? 6 : 5}`, { notice: "read", n: String(merged.filled.length) });
    }
    return go(req, back);
  }

  const remove = form.get("remove");
  if (typeof remove === "string" && remove) {
    const gone = draft.uploads.find((u) => u.object_key === remove);
    if (gone) {
      await removeDraftUpload(auth.session, draftId, remove);
      // what was read from the removed document leaves with it (found by the Founder, 30 Nov 2026: a certificate added by
      // mistake and removed still filled the form). A value the user has typed or changed carries no source and stays.
      const sources = { ...(draft.data._sources ?? {}) };
      const fromIt = Object.entries(sources).filter(([, v]) => v?.file === gone.file_name).map(([k]) => k);
      if (fromIt.length && !draft.uploads.some((u) => u.object_key !== remove && u.file_name === gone.file_name)) {
        const data = { ...draft.data } as Record<string, unknown>;
        for (const k of fromIt) { delete data[k]; delete sources[k]; }
        data._sources = sources;
        await replaceDraftData(auth.session, draftId, data as typeof draft.data);
      }
      try { await deleteObject(vaultConfig(), remove); } catch (err) { console.error(JSON.stringify({ level: "error", at: "vault.delete", message: (err as Error).message })); }
    }
    return go(req, back);
  }

  const file = form.get("file");
  const docType = String(form.get("doc_type") ?? "");
  const purpose0 = String(form.get("purpose") ?? "");
  if (!(file instanceof File)) return go(req, back, { error: "fileType" });
  // a document of an existing trademark: stored, read, its type identified, and on to the review (lib/intake.ts)
  if (!filing && purpose0 !== "mark_image") {
    try {
      const out = await uploadAndRead(auth.session, draft, file, docType || null);
      return go(req, `/${locale}/records/new/${draftId}/${out.step}`, out.query);
    } catch (err) {
      console.error(JSON.stringify({ level: "error", at: "intake.upload", message: (err as Error).message }));
      return go(req, back, { error: "vault" });
    }
  }
  try {
    const taken = new Set(draft.uploads.map((u) => u.object_key));
    const stored = await storeUpload(file, purpose0 === "mark_image" ? "IMG" : docType, draft.data.registry_code ?? "XX", draft.data.registration_no ?? null, draft.data.application_no ?? null, taken, auth.session);
    if ("error" in stored) return go(req, back, { error: stored.error });
    const purpose = String(form.get("purpose") ?? "");
    await addDraftUpload(auth.session, draftId, purpose === "mark_image" ? { ...stored, purpose } : stored);
    if (filing) return go(req, back); // a filing request's attachments are not read: its fields are typed by the applicant
    // the reader fills what the document states; the user reviews every field before anything is saved (4.7 step 7)
    if (!extractionConfigured()) { await setDraftUploadExtraction(auth.session, draftId, stored.object_key, null, "skipped"); return go(req, back, { notice: "noReader" }); }
    try {
      const ex = await readDocument(stored);
      if (!ex) { await setDraftUploadExtraction(auth.session, draftId, stored.object_key, null, "skipped"); return go(req, back); }
      const fresh = await getDraft(auth.session, draftId);
      const merged = mergeExtraction(fresh?.data ?? draft.data, ex, stored.file_name);
      await replaceDraftData(auth.session, draftId, merged.data);
      await setDraftUploadExtraction(auth.session, draftId, stored.object_key, ex, "extracted");
      // upload, read and go on in one step (Founder, 29 Nov 2026): a certificate that filled what the review needs opens the review at once
      if (merged.filled.length && readyForReview(merged.data)) return go(req, `/${locale}/records/new/${draftId}/6`, { notice: "read", n: String(merged.filled.length) });
      return go(req, back, { notice: merged.filled.length ? "read" : "readNothing", n: String(merged.filled.length) });
    } catch (err) {
      console.error(JSON.stringify({ level: "error", at: "intake.read", message: (err as Error).message }));
      await setDraftUploadExtraction(auth.session, draftId, stored.object_key, null, "failed");
      return go(req, back, { notice: "readFailed" });
    }
  } catch (err) {
    console.error(JSON.stringify({ level: "error", at: "intake.upload", message: (err as Error).message }));
    return go(req, back, { error: "vault" });
  }
}
