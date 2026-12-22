import { sql } from "drizzle-orm";
import { withAccount, withRole, type Db, type RegistryProfileRules } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import { copyObject, deleteObject, vaultConfig, vaultKey } from "./s3";
import type { Session } from "./session";
import { runChecks, type IntakeData, type IntakeStage, type Warning } from "./checks";

type Row = Record<string, unknown>;
const rows = (r: unknown) => r as unknown as Row[];
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

// ---------------------------------------------------------------- reference data
export interface RegistryRef { id: string; code: string; name: I18nText; supported: boolean }

export async function listRegistries(onlySupported = true): Promise<RegistryRef[]> {
  const r = await withRole(db(), "meesam_app", (tx) =>
    tx.execute(sql`SELECT id, code, name, supported FROM registry.registry WHERE code <> 'XX' AND (${!onlySupported} OR supported) ORDER BY launch_wave NULLS LAST, code`),
  );
  return rows(r).map((x) => ({ id: String(x.id), code: String(x.code), name: x.name as I18nText, supported: Boolean(x.supported) }));
}

export async function profileRules(registryCode: string): Promise<RegistryProfileRules | null> {
  const r = await withRole(db(), "meesam_app", (tx) =>
    tx.execute(sql`SELECT p.rules FROM registry.registry g, LATERAL registry.fn_current_profile(g.id) p WHERE g.code = ${registryCode}`),
  );
  return (rows(r)[0]?.rules as RegistryProfileRules | undefined) ?? null;
}

export interface NiceClassRef { id: string; number: number; heading: I18nText }
export async function listNiceClasses(): Promise<NiceClassRef[]> {
  const r = await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT id, number, heading FROM registry.nice_class ORDER BY number`));
  return rows(r).map((x) => ({ id: String(x.id), number: Number(x.number), heading: x.heading as I18nText }));
}

// ---------------------------------------------------------------- intake drafts (4.7)
export interface Upload { object_key: string; doc_type: string; file_name: string; content_type: string; size: number; sha256: string; uploaded_at: string; extracted?: unknown; extraction_status?: "pending" | "extracted" | "failed" | "skipped"; purpose?: string }
export interface Draft { id: string; kind: string; step: number; data: IntakeData; uploads: Upload[]; warnings: Warning[]; status: string; record_id: string | null }

const toDraft = (x: Row): Draft => ({
  id: String(x.id), kind: String(x.kind ?? "existing"), step: Number(x.step), data: (x.data as IntakeData) ?? {}, uploads: (x.uploads as Upload[]) ?? [],
  warnings: (x.warnings as Warning[]) ?? [], status: String(x.status), record_id: (x.record_id as string | null) ?? null,
});

export async function getDraft(s: Session, id: string): Promise<Draft | null> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT * FROM core.intake_draft WHERE id = ${id}::uuid`));
  const x = rows(r)[0];
  return x ? toDraft(x) : null;
}

export async function createDraft(s: Session, kind = "existing"): Promise<string> {
  const r = await withAccount(db(), ctx(s), (tx) =>
    tx.execute(sql`INSERT INTO core.intake_draft (account_id, user_id, kind) VALUES (${s.accountId}::uuid, ${s.userId}::uuid, ${kind}) RETURNING id`),
  );
  return String(rows(r)[0]!.id);
}

export async function saveDraftStep(s: Session, id: string, step: number, patch: Partial<IntakeData>): Promise<void> {
  await withAccount(db(), ctx(s), (tx) =>
    tx.execute(sql`UPDATE core.intake_draft SET data = data || ${JSON.stringify(patch)}::jsonb, step = greatest(step, ${step}::smallint)
                   WHERE id = ${id}::uuid AND status = 'open'`),
  );
}

export async function addDraftUpload(s: Session, id: string, upload: Upload): Promise<void> {
  await withAccount(db(), ctx(s), (tx) =>
    tx.execute(sql`UPDATE core.intake_draft SET uploads = uploads || ${JSON.stringify([upload])}::jsonb WHERE id = ${id}::uuid AND status = 'open'`),
  );
}

export async function setDraftUploadExtraction(s: Session, id: string, objectKey: string, extracted: unknown, status: string, docType?: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    UPDATE core.intake_draft SET uploads = (SELECT jsonb_agg(CASE WHEN u ->> 'object_key' = ${objectKey}
        THEN u || jsonb_build_object('extracted', ${JSON.stringify(extracted ?? null)}::jsonb, 'extraction_status', ${status}::text)
               || CASE WHEN ${docType ?? null}::text IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('doc_type', ${docType ?? null}::text) END   -- the type the reader identified
        ELSE u END) FROM jsonb_array_elements(uploads) u)
     WHERE id = ${id}::uuid AND status = 'open'`));
}

export async function replaceDraftData(s: Session, id: string, data: IntakeData): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`UPDATE core.intake_draft SET data = ${JSON.stringify(data)}::jsonb WHERE id = ${id}::uuid AND status = 'open'`));
}

export async function removeDraftUpload(s: Session, id: string, objectKey: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) =>
    tx.execute(sql`UPDATE core.intake_draft SET uploads = COALESCE((SELECT jsonb_agg(u) FROM jsonb_array_elements(uploads) u WHERE u ->> 'object_key' <> ${objectKey}), '[]'::jsonb)
                   WHERE id = ${id}::uuid AND status = 'open'`),
  );
}

export async function saveDraftWarnings(s: Session, id: string, warnings: Warning[]): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`UPDATE core.intake_draft SET warnings = ${JSON.stringify(warnings)}::jsonb WHERE id = ${id}::uuid`));
}

type Tx = Parameters<Parameters<typeof withAccount>[2]>[0];

/**
 * A registry's number is refused in three cases (migration 0111; Founder ruling 28 Nov 2026, the lock at activation):
 * it is on an active trademark of another holder ("numberActive"), it is already in this account ("numberMine"), or
 * two active trademarks would carry it ("numberTaken"). Null for any other error.
 */
export function numberProblem(e: unknown): "numberActive" | "numberMine" | "numberTaken" | null {
  const c = (e as { cause?: { code?: string; message?: string; constraint_name?: string } })?.cause ?? (e as { code?: string; message?: string; constraint_name?: string });
  if (!c || c.code !== "23505") return null;
  const what = `${c.constraint_name ?? ""} ${c.message ?? ""}`;
  if (/record_number_active|active trademark in Meesam/.test(what)) return "numberActive";
  if (/record_number_account|already in this account/.test(what)) return "numberMine";
  if (/record_one_per_application/.test(what)) return "numberTaken";
  return null;
}

/**
 * Creates the family, record, classes and events of a trademark that already exists at a registry, then lets
 * the database compute its stage and clocks. Shared by the single "Add existing trademark" wizard and by the
 * bulk import, so both load a trademark by exactly the same rules.
 */
export async function insertLoadedRecord(tx: Tx, s: Session, data: IntakeData, warnings: Warning[], entryMode: "existing" | "bulk_import",
                                         source: "manual" | "bulk_import", markText: I18nText, familyName: I18nText): Promise<string> {
  const reg = rows(await tx.execute(sql`SELECT id FROM registry.registry WHERE code = ${data.registry_code}`))[0];
  if (!reg) throw new Error("registry not found");
  const registryId = String(reg.id);
  const ownerAccountId = data.manager === "agency" && s.accountKind === "agency_office" ? null : s.accountId;
  // An agency adding a client's mark without an appointment: the family is owned by the agency's
  // account until an owner redeems a pass (System Description 4.4). RULING NEEDED for the final model.
  // the agency's own client the mark was entered for (bulk import; Founder ruling 27 Nov 2026): found in its list, or added to it
  const clientId = data.client_name && s.accountKind === "agency_office"
    ? (rows(await tx.execute(sql`SELECT core.fn_client_ensure(${data.client_name}) AS id`))[0]?.id as string | null | undefined) ?? null : null;
  const fam = rows(await tx.execute(sql`INSERT INTO core.mark_family (owner_account_id, name, mark_type, client_id) VALUES (${ownerAccountId ?? s.accountId}::uuid, ${JSON.stringify(familyName)}::jsonb, ${data.mark_type}::core.mark_type, ${clientId}::uuid) RETURNING id`))[0]!;
  const rec = rows(await tx.execute(sql`
    INSERT INTO core.record (mark_family_id, registry_id, application_no, registration_no, filing_date, mark_text, entry_mode, paid_state, warnings,
                             agent_of_record_account_id)
    VALUES (${String(fam.id)}::uuid, ${registryId}::uuid, ${data.application_no ?? null}, ${data.registration_no ?? null}, ${data.filing_date ?? null}::date,
            ${Object.keys(markText).length ? JSON.stringify(markText) : null}::jsonb, ${entryMode}::core.entry_mode, 'free_loaded', ${JSON.stringify(warnings)}::jsonb,
            ${data.manager === "agency" && data.agency_account_id ? data.agency_account_id : null}::uuid)
    RETURNING id`))[0]!;
  const recordId = String(rec.id);

  for (const n of data.classes ?? []) {
    await tx.execute(sql`INSERT INTO core.record_class (record_id, nice_class_id, terms)
                         SELECT ${recordId}::uuid, id, ${data.goods ? JSON.stringify([{ en: data.goods }]) : null}::jsonb FROM registry.nice_class WHERE number = ${n}
                         ON CONFLICT DO NOTHING`);
  }
  await tx.execute(sql`INSERT INTO core.record_registry_scope (record_id, registry_id, kind) VALUES (${recordId}::uuid, ${registryId}::uuid, 'filed')`);

  // events in order; each one recomputes stage and timers (0001 trigger)
  const events: Array<[string, string | undefined]> = [["filed", data.filing_date]];
  const st = data.stage as IntakeStage;
  const rank = ["filed", "accepted", "published", "fee_paid", "registered", "renewed"].indexOf(st);
  if (rank >= 1) events.push(["accepted", data.acceptance_date]);
  if (rank >= 2) events.push(["published", data.publication_date]);
  if (rank >= 4) events.push(["registered", data.registration_date]);
  if (rank >= 5) events.push(["renewed", data.renewal_date]);
  // the certificate's own expiry, when given, drives the renewal, expiry and grace clocks (0008)
  if (data.expiry_date) await tx.execute(sql`SELECT set_config('meesam.keep_expiry', ${data.expiry_date}, true)`);
  for (const [type, date] of events) {
    if (!date) continue;
    await tx.execute(sql`INSERT INTO core.record_event (record_id, event_type, event_date, source, detail, created_by_account_id)
                         VALUES (${recordId}::uuid, ${type}::core.event_type, ${date}::date, ${source}::core.event_source, ${JSON.stringify({ via: entryMode === "bulk_import" ? "import" : "intake" })}::jsonb, ${s.accountId}::uuid)`);
  }
  if (st === "fee_paid") await tx.execute(sql`UPDATE core.timer SET state = 'met', met_at = now() WHERE record_id = ${recordId}::uuid AND timer_type = 'pay_registration' AND state = 'open'`);
  // the certificate's own dates win over the computed ones (certificate information is editable, item 37)
  if (data.registration_date || data.expiry_date) {
    await tx.execute(sql`UPDATE core.record SET registration_date = COALESCE(${data.registration_date ?? null}::date, registration_date),
                                                expiry_date = COALESCE(${data.expiry_date ?? null}::date, expiry_date) WHERE id = ${recordId}::uuid`);
  }
  await tx.execute(sql`SELECT set_config('meesam.keep_expiry', '', true)`);
  await tx.execute(sql`SELECT core.fn_close_historical_timers(${recordId}::uuid)`);
  return recordId;
}

/** Step 7: everything accepted — create family, record, classes, events, documents; close historical clocks. */
export async function commitDraft(s: Session, draft: Draft, confirmations: Record<string, string>): Promise<string> {
  const renamed: string[] = [];
  const data = draft.data;
  if (!data.registry_code || !data.stage || !data.mark_type) throw new Error("draft incomplete");
  const rules = await profileRules(data.registry_code);
  const warnings = runChecks(data, rules).map((w) => {
    const key = `${w.code}:${w.field}`;
    return confirmations[key] !== undefined ? { ...w, confirmed_note: confirmations[key], confirmed_at: new Date().toISOString() } : w;
  });
  const markText: I18nText = {};
  if (data.mark_text_ar) markText.ar = data.mark_text_ar;
  if (data.mark_text_en) markText.en = data.mark_text_en;
  const familyName: I18nText = Object.keys(markText).length ? markText : { en: data.application_no ?? "mark" };

  const result = await withAccount(db(), ctx(s), async (tx) => {
    const recordId = await insertLoadedRecord(tx, s, data, warnings, "existing", "manual", markText, familyName);

    // documents from the draft's uploads: filed under the record's final vault name (item 43) now that the
    // registry and numbers are known; the draft copy is removed afterwards, outside the transaction
    const taken = new Set<string>();
    const oneNumber = Boolean((rows(await tx.execute(sql`SELECT COALESCE(bool_or((p.rules -> 'numbers' ->> 'one_number')::boolean), false) AS one FROM registry.registry g JOIN registry.registry_profile p ON p.registry_id = g.id WHERE g.code = ${data.registry_code}`))[0] as { one?: boolean } | undefined)?.one);
    for (const u of draft.uploads) {
      const ext = u.object_key.split(".").pop() ?? "bin";
      let name = vaultKey(data.registration_no ?? null, data.application_no ?? null, new Date(u.uploaded_at), u.doc_type, ext, oneNumber);
      let key = `${data.registry_code}/${name}`;
      // a name in use anywhere in Meesam is not given again (migration 0115); the draft's own file keeps its name
      const stem = key.replace(/\.[a-z0-9]+$/, "");
      for (const x of rows(await tx.execute(sql`SELECT object_key AS k, on_document FROM core.fn_vault_names_taken(${stem}::text)`))) if (x.on_document || x.k !== u.object_key) taken.add(String(x.k));
      if (taken.has(key) && !taken.has(u.object_key) && u.object_key.startsWith(stem)) { key = u.object_key; }
      const first = name;
      for (let n = 2; taken.has(key); n++) { name = first.replace(/\.([a-z0-9]+)$/, `_${n}.$1`); key = `${data.registry_code}/${name}`; }
      taken.add(key);
      if (key !== u.object_key) { await copyObject(vaultConfig(), u.object_key, key); renamed.push(u.object_key); }
      const status = u.extraction_status === "extracted" ? "accepted" : "pending"; // the account holder accepted the read values on the review step
      await tx.execute(sql`INSERT INTO core.document (record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, uploaded_by_user_id, uploaded_by_account_id, extraction_status, extracted)
                           VALUES (${recordId}::uuid, ${u.doc_type}, ${key}, ${u.file_name}, ${u.content_type}, ${u.size}, decode(${u.sha256}, 'hex'), ${s.userId}::uuid, ${s.accountId}::uuid, ${status}::core.extraction_status, ${JSON.stringify(u.extracted ?? null)}::jsonb)`);
    }
    await tx.execute(sql`UPDATE core.intake_draft SET status = 'committed', record_id = ${recordId}::uuid, warnings = ${JSON.stringify(warnings)}::jsonb WHERE id = ${draft.id}::uuid`);
    return recordId;
  });
  for (const k of renamed) { try { await deleteObject(vaultConfig(), k); } catch (e) { console.error(JSON.stringify({ level: "warn", at: "intake.commit.cleanup", key: k, message: (e as Error).message })); } }
  return result;
}

// ---------------------------------------------------------------- records
/** An agency's own client list (core.client): the names it entered marks for, with the number of marks under each. */
export async function listOwnClients(s: Session): Promise<Array<{ id: string; name: string; marks: number }>> {
  if (s.accountKind !== "agency_office") return [];
  return rows(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT id, name, marks FROM core.fn_clients()`))) as unknown as Array<{ id: string; name: string; marks: number }>;
}
/** Two clients of the agency's own list are one: the first's trademarks move under the second (migration 0237). */
export async function joinOwnClients(s: Session, from: string, into: string): Promise<void> {
  if (s.accountKind !== "agency_office") return;
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_client_join(${from}::uuid, ${into}::uuid)`));
}
export interface RecordState {
  record_id: string; mark_family_id: string; registry_id: string; registry_code: string; application_no: string | null; registration_no: string | null;
  filing_date: string | null; registration_date: string | null; expiry_date: string | null; mark_text: I18nText | null; stage: string; status_label: I18nText | null;
  terminal: boolean; entry_mode: string; paid_state: string; poa_state: string; watch_active: boolean; is_madrid: boolean; days_remaining: number | null;
  next_timer_type: string | null; next_due_date: string | null; has_suggestions: boolean; awaiting_deadline_entry: boolean; new_alerts: number;
  warnings: Warning[]; holding_agency: I18nText | null; mark_type: "word" | "device" | "combined";
  /** the mark's class numbers, lowest first (given by listPortfolio; shown wherever marks of one name stand side by side) */
  class_numbers?: number[] | null;
  /** the owner of the mark when it is not this account (an agency looking at a client's record) */
  client: I18nText | null;
  /** when Meesam started working for the record; null = loaded in bulk and waiting for activation (migration 0104) */
  activated_at: string | null;
  /** in the basket since; null = activation not requested */
  activation_requested_at: string | null;
}

export async function listPortfolio(s: Session): Promise<RecordState[]> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT v.*, r.warnings, f.mark_type, r.activated_at, r.activation_requested_at,
           (SELECT array_agg(c.number ORDER BY c.number) FROM core.record_class rc JOIN registry.nice_class c ON c.id = rc.nice_class_id WHERE rc.record_id = v.record_id) AS class_numbers,
           -- in the watch now (paid, or free while the pilot is free; migration 0069), not only "paid for"
           COALESCE(core.fn_record_watched(v.record_id), false) AS watch_active,
           (SELECT a2.name FROM core.appointment a JOIN core.appointment_record ar ON ar.appointment_id = a.id JOIN core.account a2 ON a2.id = a.agency_account_id
             WHERE ar.record_id = v.record_id AND ar.removed_at IS NULL AND a.status = 'accepted' AND a.ended_at IS NULL LIMIT 1) AS holding_agency,
           COALESCE((SELECT o.name FROM core.account o WHERE o.id = f.owner_account_id AND f.owner_account_id <> ${s.accountId}::uuid),
                    (SELECT jsonb_build_object('en', c.name) FROM core.client c WHERE c.id = f.client_id)) AS client
      FROM core.v_record_state v JOIN core.record r ON r.id = v.record_id JOIN core.mark_family f ON f.id = r.mark_family_id
     ORDER BY v.stage, v.next_due_date NULLS LAST, r.created_at DESC`));
  return rows(r) as unknown as RecordState[];
}

/**
 * The side menu: the first marks of the portfolio and how many there are in all; the whole portfolio is not loaded
 * for it. Up to 200 marks they come in the Portfolio page's order (stage, then next date); a larger portfolio is
 * ordered by stage and newest first, which needs no look at each mark's dates (measured 27 Nov 2026: 0.2 s per
 * thousand marks through the state view, on every page).
 */
export interface NavMark { record_id: string; mark_text: I18nText | null; registration_no: string | null; application_no: string | null; registry_code: string; /** the mark's class numbers, lowest first */ classes: number[] | null }
export async function listNavMarks(s: Session, limit: number): Promise<{ marks: NavMark[]; total: number }> {
  return withAccount(db(), ctx(s), async (tx) => {
    const total = Number(rows(await tx.execute(sql`SELECT count(*)::int AS n FROM core.record`))[0]?.n ?? 0);
    const marks = rows(await tx.execute(total <= 200
      ? sql`SELECT v.record_id, v.mark_text, v.registration_no, v.application_no, v.registry_code,
                     (SELECT array_agg(c.number ORDER BY c.number) FROM core.record_class rc JOIN registry.nice_class c ON c.id = rc.nice_class_id WHERE rc.record_id = v.record_id) AS classes
              FROM core.v_record_state v JOIN core.record r ON r.id = v.record_id
             ORDER BY v.stage, v.next_due_date NULLS LAST, r.created_at DESC LIMIT ${limit}`
      : sql`SELECT r.id AS record_id, r.mark_text, r.registration_no, r.application_no, g.code AS registry_code,
                     (SELECT array_agg(c.number ORDER BY c.number) FROM core.record_class rc JOIN registry.nice_class c ON c.id = rc.nice_class_id WHERE rc.record_id = r.id) AS classes
              FROM core.record r JOIN registry.registry g ON g.id = r.registry_id
             ORDER BY r.stage, r.created_at DESC LIMIT ${limit}`)) as unknown as NavMark[];
    return { marks: groupSameNames(marks), total };
  });
}
/**
 * Marks of one name stand together in the side menu, the lowest class first (Founder, 13 Dec 2026: "add the class next
 * to each so I know which is which, and ... put the lower class number on top"). The order of the names is unchanged:
 * a name keeps the place of its first mark. Names are compared without case, spaces or punctuation ("Oro - Selekt" is
 * "Oro Selekt").
 */
export function groupSameNames<T extends { record_id: string; registry_code: string; mark_text: I18nText | null; classes?: number[] | null }>(marks: T[]): T[] {
  const key = (m: T) => `${m.registry_code}|${[m.mark_text?.en, m.mark_text?.ar].map((v) => (v ?? "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "")).join("|")}`;
  const groups = new Map<string, T[]>();
  for (const m of marks) {
    const k = key(m).endsWith("||") ? `id:${m.record_id}` : key(m);
    const g = groups.get(k);
    if (g) g.push(m); else groups.set(k, [m]);
  }
  const low = (m: T) => (Array.isArray(m.classes) && m.classes.length ? Number(m.classes[0]) : 99);
  return [...groups.values()].flatMap((g) => (g.length > 1 ? [...g].sort((x, y) => low(x) - low(y)) : g));
}

export interface RecordDetail extends RecordState {
  /** the application claims priority from an earlier filing: opens the profile clocks that require it */
  priority_claimed: boolean;
  /** self-declared comparison with the registry's own record: when, and who (as named at the time) */
  registry_checked_at: string | null; registry_checked_by: { user?: string; account?: I18nText } | null;
  classes: Array<{ id: string; number: number; heading: I18nText; terms: I18nText[] | null }>;
  timers: Array<{ id: string; timer_type: string; family: string; due_date: string | null; due_at: string | null; state: string; awaiting_user_entry: boolean; source: string }>;
  events: Array<{ id: string; event_type: string; event_date: string; source: string; registry_status: string | null; detail: Row; confirmed_at: string | null; created_at: string; created_by_account: I18nText | null; created_through: I18nText | null }>;
  documents: Array<{ id: string; doc_type: string; file_name: string; object_key: string; valid_until: string | null; created_at: string; size_bytes: number | null;
    /** "registry_bulletin" where the file is the picture the registry printed, taken as the mark's image (Founder, 30 Nov 2026) */
    source: string | null;
    /** a certificate's expiry date as Meesam read it (migration 0106), shown as its validity where none was typed */
    read_expiry: string | null }>;
  edits: Array<{ id: string; table_name: string; account: I18nText | null; through: I18nText | null; created_at: string; /** the agency of an appointment line, for the appointment's own parties */ agency?: I18nText | null; /** the row before and after the change, as the audit kept it */ changed: { before?: Record<string, unknown> | null; after?: Record<string, unknown> | null } | null }>;
  rules: RegistryProfileRules | null;
  madrid: Row | null;
  agent_of_record: I18nText | null;
  can_edit: boolean;
  /** this account holds the record in its own right (its own, or under an appointment), not through a cross-border instruction */
  holds: boolean;
  /** the agency's own name for the client the mark was entered for (core.client); a label, not an account */
  client_label: string | null;
  /** the mark's family belongs to this account (not held under an appointment or an instruction) */
  own: boolean;
  /** the passage of the certificate the expiry date was read from (migration 0106), so the account can see where the date came from */
  certificate_source: string | null;
  /** what activation asks of this record and what it has (migration 0105): the mark's image; for a registered mark, its certificate */
  activation: { has_image: boolean; needs_certificate: boolean; has_certificate: boolean; ready: boolean;
                /** migration 0106: none, unread, unclear (a clearer copy is asked for), mismatch (the certificate's expiry date is not the record's) or match */
                certificate_state: "none" | "unread" | "unclear" | "mismatch" | "match" | null; certificate_expiry: string | null; record_expiry: string | null;
                /** migration 0107: the filing date is matched as well; these say which of the two dates is the matter */
                certificate_filing: string | null; record_filing: string | null; expiry_agrees: boolean | null; filing_agrees: boolean | null;
                /** migration 0108: the number the certificate gives, and whether every number on it is one of the record's */
                certificate_number: string | null; number_agrees: boolean | null;
                /** migration 0112: the issuing office and the classes are matched as well; the mark's name is a note only (null: nothing to compare) */
                certificate_office: string | null; record_office: string | null; office_agrees: boolean | null;
                certificate_classes: number[] | null; record_classes: number[] | null; classes_agree: boolean | null;
                certificate_name: string | null; name_agrees: boolean | null;
                /** migration 0111: this waiting mark's number is on an active trademark of another holder */
                number_taken: boolean | null;
                /** the record carries an application or registration number (migration 0124): without one it cannot be activated */
                has_number?: boolean | null;
                /** migration 0113: the reading in use was confirmed with a tick; corrections still open */
                certificate_confirmed: boolean | null; corrections_open: number | null } | null;
  /** what the certificate in use says, as read (migration 0113) */
  certificate_read: { mark_text_en: string | null; mark_text_ar: string | null; classes: number[] | null; filing_date: string | null; registration_date: string | null; expiry_date: string | null; confirmed_at: string | null } | null;
  /** corrections of the reading that are open or were settled lately (migration 0113) */
  corrections: Array<{ id: string; field: string; certificate_value: string | null; corrected_value: string; state: "checking" | "accepted" | "held" | "rejected" | "withdrawn"; certificate_check: string | null; published_check: string | null; published_value: string | null; settled_note: string | null }>;
  mark_image_doc_id: string | null;
  registry_name: I18nText | null;
  filing_request: Record<string, unknown> | null;
}

export async function getRecord(s: Session, id: string): Promise<RecordDetail | null> {
  return withAccount(db(), ctx(s), async (tx) => {
    const base = rows(await tx.execute(sql`
      SELECT v.*, r.warnings, r.madrid, r.activated_at, r.activation_requested_at, r.mark_image_doc_id, r.filing_request, r.priority_claimed, r.registry_checked_at, r.registry_checked_by, (SELECT mark_type FROM core.mark_family WHERE id = r.mark_family_id) AS mark_type,
             (SELECT g.name FROM registry.registry g WHERE g.id = r.registry_id) AS registry_name,
             core.fn_can_access(r.id, ${s.accountId}::uuid, true) AS can_edit,
             core.fn_i_hold_record(r.id) AS holds,
             (SELECT to_jsonb(n) FROM core.fn_activation_needs(r.id) n) AS activation,
             (SELECT jsonb_build_object('mark_text_en', c.mark_text_en, 'mark_text_ar', c.mark_text_ar, 'classes', c.classes, 'filing_date', c.filing_date, 'registration_date', c.registration_date,
                                        'expiry_date', c.expiry_date, 'confirmed_at', c.confirmed_at)
                FROM core.certificate_reading c WHERE c.document_id = core.fn_certificate_in_use(r.id)) AS certificate_read,
             COALESCE((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.created_at DESC) FROM (SELECT id, field, certificate_value, corrected_value, state, certificate_check, published_check, published_value, settled_note, created_at
                         FROM core.certificate_correction WHERE record_id = r.id AND state <> 'withdrawn' ORDER BY created_at DESC LIMIT 12) k), '[]'::jsonb) AS corrections,
             (SELECT c.source FROM core.certificate_reading c JOIN core.document cd ON cd.id = c.document_id
               WHERE c.record_id = r.id AND c.state = 'read' AND cd.removed_at IS NULL ORDER BY c.expiry_date DESC LIMIT 1) AS certificate_source,
             (SELECT name FROM core.account WHERE id = r.agent_of_record_account_id) AS agent_of_record,
             (SELECT a2.name FROM core.appointment a JOIN core.appointment_record ar ON ar.appointment_id = a.id JOIN core.account a2 ON a2.id = a.agency_account_id
               WHERE ar.record_id = r.id AND ar.removed_at IS NULL AND a.status = 'accepted' AND a.ended_at IS NULL LIMIT 1) AS holding_agency,
             -- client = the owner's account when the mark is not this account's (the page's rules for the owner pass depend on it);
             -- client_label = the agency's own name for the client it entered the mark for (core.client), a label only
             (SELECT o.name FROM core.mark_family f JOIN core.account o ON o.id = f.owner_account_id WHERE f.id = r.mark_family_id AND f.owner_account_id <> ${s.accountId}::uuid) AS client,
             (SELECT c.name FROM core.mark_family f JOIN core.client c ON c.id = f.client_id WHERE f.id = r.mark_family_id) AS client_label,
             (SELECT f.owner_account_id = ${s.accountId}::uuid FROM core.mark_family f WHERE f.id = r.mark_family_id) AS own,
             (SELECT p.rules FROM registry.fn_current_profile(r.registry_id) p) AS rules
        FROM core.v_record_state v JOIN core.record r ON r.id = v.record_id WHERE r.id = ${id}::uuid`))[0];
    if (!base) return null;
    const classes = rows(await tx.execute(sql`SELECT rc.id, c.number, c.heading, rc.terms FROM core.record_class rc JOIN registry.nice_class c ON c.id = rc.nice_class_id WHERE rc.record_id = ${id}::uuid ORDER BY c.number`));
    const timers = rows(await tx.execute(sql`SELECT id, timer_type, family, due_date, due_at, state, awaiting_user_entry, source FROM core.timer WHERE record_id = ${id}::uuid ORDER BY state = 'open' DESC, due_date NULLS LAST`));
    const events = rows(await tx.execute(sql`SELECT e.id, e.event_type, e.event_date, e.source, e.registry_status, e.detail, e.confirmed_at, e.created_at, x.name AS created_by_account, x.through AS created_through
                                             FROM core.record_event e LEFT JOIN LATERAL core.fn_record_actor(e.record_id, e.created_by_account_id) x ON true WHERE e.record_id = ${id}::uuid ORDER BY e.event_date DESC, e.created_at DESC`));
    const documents = rows(await tx.execute(sql`SELECT d.id, d.doc_type, d.file_name, d.object_key, d.valid_until, d.created_at, d.size_bytes, d.extracted ->> 'source' AS source,
                                                             (SELECT c.expiry_date FROM core.certificate_reading c WHERE c.document_id = d.id) AS read_expiry
                                                        FROM core.document d WHERE d.record_id = ${id}::uuid ORDER BY d.created_at DESC`));
    // An edit is stored once for each counterparty it was told to, so a trademark with two agencies held every line
    // twice: the Timeline shows it once. A line about an agency's appointment names the agency, and is shown only to
    // that appointment's own two parties, so an agency reads nothing of another agency (migration 0246; 22 Dec 2026).
    const editRows = rows(await tx.execute(sql`SELECT e.id, e.table_name, x.name AS account, x.through, e.created_at, e.changed,
                                                      CASE WHEN e.table_name = 'appointment_record' THEN core.fn_timeline_agency(NULLIF(COALESCE(e.changed -> 'after', e.changed -> 'before') ->> 'appointment_id', '')::uuid) END AS agency
                                                 FROM core.record_edit e LEFT JOIN LATERAL core.fn_record_actor(e.record_id, e.account_id) x ON true WHERE e.record_id = ${id}::uuid ORDER BY e.created_at DESC LIMIT 100`));
    const seenEdit = new Set<string>();
    const edits = editRows.filter((e) => {
      if (e.table_name === "appointment_record" && !e.agency) return false;
      const k = `${String(e.created_at)}|${String(e.table_name)}|${JSON.stringify(e.changed)}`;
      if (seenEdit.has(k)) return false;
      seenEdit.add(k);
      return true;
    }).slice(0, 50);
    return { ...(base as unknown as RecordState), classes, timers, events, documents, edits, rules: (base.rules as RegistryProfileRules) ?? null, madrid: (base.madrid as Row) ?? null, agent_of_record: (base.agent_of_record as I18nText) ?? null, can_edit: Boolean(base.can_edit), holds: Boolean(base.holds), mark_image_doc_id: (base.mark_image_doc_id as string | null) ?? null, registry_name: (base.registry_name as I18nText | null) ?? null, filing_request: (base.filing_request as Record<string, unknown> | null) ?? null } as unknown as RecordDetail;
  });
}

/** 3.7 Record a stage change: one event, timers recomputed by the database. */
export async function addStageChange(s: Session, recordId: string, eventType: string, eventDate: string, number: string | null, registryStatus: string | null): Promise<void> {
  await withAccount(db(), ctx(s), async (tx) => {
    await tx.execute(sql`INSERT INTO core.record_event (record_id, event_type, event_date, source, registry_status, detail, created_by_account_id)
                         VALUES (${recordId}::uuid, ${eventType}::core.event_type, ${eventDate}::date, 'manual', ${registryStatus}, ${JSON.stringify(number ? { number } : {})}::jsonb, ${s.accountId}::uuid)`);
    if (eventType === "registered" && number) await tx.execute(sql`UPDATE core.record SET registration_no = COALESCE(registration_no, ${number}) WHERE id = ${recordId}::uuid`);
    if (eventType === "filed") await tx.execute(sql`UPDATE core.record SET application_no = COALESCE(application_no, ${number}), filing_date = COALESCE(filing_date, ${eventDate}::date) WHERE id = ${recordId}::uuid`);
  });
}

/** Certificate information is editable (item 37). */
export async function updateCertificate(s: Session, recordId: string, patch: { registration_no?: string | null; registration_date?: string | null; expiry_date?: string | null; application_no?: string | null; filing_date?: string | null }): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT core.fn_correct_certificate(${recordId}::uuid, ${patch.application_no ?? null}, ${patch.filing_date ?? null}::date,
                                       ${patch.registration_no ?? null}, ${patch.registration_date ?? null}::date, ${patch.expiry_date ?? null}::date)`));
  await recheckRecord(s, recordId);
}

/** Priority claim on the record; the database opens or cancels the clocks the registry profile ties to it (migration 0020). */
export const setPriorityClaimed = (s: Session, recordId: string, claimed: boolean) =>
  withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_set_priority_claimed(${recordId}::uuid, ${claimed})`));

/**
 * Re-runs the advisory checks on a saved record (4.7: a check can fail after acceptance too). Warnings that no
 * longer apply disappear; ones the user already confirmed stay confirmed while the same finding stands.
 */
export async function recheckRecord(s: Session, recordId: string): Promise<void> {
  const r = await getRecord(s, recordId);
  if (!r) return;
  const dateOf = (type: string) => r.events.filter((e) => e.event_type === type).map((e) => String(e.event_date).slice(0, 10)).sort().pop();
  const has = (type: string) => r.events.some((e) => e.event_type === type);
  const stage: IntakeStage = has("renewed") ? "renewed" : has("registered") || r.registration_no ? "registered" : has("published") ? "published" : has("accepted") ? "accepted" : "filed";
  const data: IntakeData = {
    registry_code: r.registry_code, stage, mark_type: r.mark_type, classes: r.classes.map((c) => c.number),
    application_no: r.application_no ?? undefined, filing_date: r.filing_date ? String(r.filing_date).slice(0, 10) : undefined,
    acceptance_date: dateOf("accepted"), publication_date: dateOf("published"),
    registration_no: r.registration_no ?? undefined, registration_date: r.registration_date ? String(r.registration_date).slice(0, 10) : undefined,
    expiry_date: r.expiry_date ? String(r.expiry_date).slice(0, 10) : undefined, renewal_date: dateOf("renewed"),
  };
  const before = new Map((r.warnings ?? []).map((w) => [`${w.code}:${w.field}`, w]));
  const now = runChecks(data, r.rules).map((w) => {
    const old = before.get(`${w.code}:${w.field}`);
    return old?.confirmed_at && JSON.stringify(old.params ?? {}) === JSON.stringify(w.params ?? {}) ? { ...w, confirmed_at: old.confirmed_at, confirmed_note: old.confirmed_note } : w;
  });
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`UPDATE core.record SET warnings = ${JSON.stringify(now)}::jsonb WHERE id = ${recordId}::uuid AND warnings IS DISTINCT FROM ${JSON.stringify(now)}::jsonb`));
}

/** Corrects the number and the goods wording of classes already on the record; never adds one. */
export async function correctClasses(s: Session, recordId: string, rows_: Array<{ id: string; number: number; goods: string }>): Promise<void> {
  await withAccount(db(), ctx(s), async (tx) => {
    for (const c of rows_) {
      const terms = c.goods ? JSON.stringify([/[\u0600-\u06FF]/.test(c.goods) ? { ar: c.goods } : { en: c.goods }]) : null;
      await tx.execute(sql`UPDATE core.record_class rc SET nice_class_id = (SELECT id FROM registry.nice_class WHERE number = ${c.number}), terms = ${terms}::jsonb
                            WHERE rc.id = ${c.id}::uuid AND rc.record_id = ${recordId}::uuid`);
    }
  });
  await recheckRecord(s, recordId);
}

/** Mark details (type and wording) corrected after creation; the family carries the type, the record the wording. */
export async function updateMark(s: Session, recordId: string, p: { mark_type: "word" | "device" | "combined"; mark_text: I18nText }): Promise<void> {
  await withAccount(db(), ctx(s), async (tx) => {
    await tx.execute(sql`UPDATE core.record SET mark_text = ${JSON.stringify(p.mark_text)}::jsonb WHERE id = ${recordId}::uuid`);
    await tx.execute(sql`UPDATE core.mark_family f SET mark_type = ${p.mark_type}::core.mark_type, name = ${JSON.stringify(p.mark_text)}::jsonb
                          WHERE f.id = (SELECT mark_family_id FROM core.record WHERE id = ${recordId}::uuid)`);
  });
}

/** A user-entered deadline for a clock the profile could not supply (item 44). */
export async function enterDeadline(s: Session, timerId: string, dueDate: string, timezone: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    UPDATE core.timer SET due_date = ${dueDate}::date, due_at = core.fn_due_at(${dueDate}::date, ${timezone}), awaiting_user_entry = false, source = 'user_entered'
     WHERE id = ${timerId}::uuid AND awaiting_user_entry`));
}

export async function addDocument(s: Session, recordId: string, doc: { doc_type: string; object_key: string; file_name: string; content_type: string; size: number; sha256: string; valid_until?: string | null;
  /** where the file came from when no person chose it from their own files ("registry_bulletin": the picture the registry printed, taken as the mark's image) */
  source?: string }): Promise<string> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    INSERT INTO core.document (record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, valid_until, uploaded_by_user_id, uploaded_by_account_id, extracted, serial_no)
    VALUES (${recordId}::uuid, ${doc.doc_type}, ${doc.object_key}, ${doc.file_name}, ${doc.content_type}, ${doc.size}, decode(${doc.sha256}, 'hex'), ${doc.valid_until ?? null}::date, ${s.userId}::uuid, ${s.accountId}::uuid,
            ${doc.source ? JSON.stringify({ source: doc.source }) : null}::jsonb,
            core.fn_next_doc_serial(${recordId}::uuid, ${doc.doc_type}))
    RETURNING id`));
  return String(rows(r)[0]!.id);
}

/** The mark's representation (item 37): one document, replaceable; the previous one stays in the vault as history. */
export async function setMarkImage(s: Session, recordId: string, documentId: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`UPDATE core.record SET mark_image_doc_id = ${documentId}::uuid WHERE id = ${recordId}::uuid`));
}

/** Marks one advisory warning as confirmed by the user; the entry stays in the record's warnings with the note (audited by the database). */
export async function confirmWarning(s: Session, recordId: string, code: string, field: string, note: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    UPDATE core.record SET warnings = (
      SELECT coalesce(jsonb_agg(CASE WHEN w->>'code' = ${code}::text AND w->>'field' = ${field}::text
                                     THEN w || jsonb_build_object('confirmed_at', now(), 'confirmed_note', ${note}::text) ELSE w END), '[]'::jsonb)
        FROM jsonb_array_elements(coalesce(warnings, '[]'::jsonb)) w)
     WHERE id = ${recordId}::uuid`));
}

export async function getDocument(s: Session, id: string): Promise<{ object_key: string; file_name: string; content_type: string | null } | null> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT object_key, file_name, content_type FROM core.document WHERE id = ${id}::uuid`));
  const x = rows(r)[0];
  return x ? { object_key: String(x.object_key), file_name: String(x.file_name), content_type: (x.content_type as string | null) ?? null } : null;
}

export async function recordNumbers(s: Session, recordId: string): Promise<{ registration_no: string | null; application_no: string | null } | null> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT registration_no, application_no FROM core.record WHERE id = ${recordId}::uuid`));
  const x = rows(r)[0];
  return x ? { registration_no: (x.registration_no as string | null) ?? null, application_no: (x.application_no as string | null) ?? null } : null;
}

// ---------------------------------------------------------------- dashboard (Owner 3.2 / Agency 3.2)
export interface DashboardData {
  stageCounts: Record<string, number>;
  nextDates: Array<{ timer_id: string; record_id: string; timer_type: string; due_date: string | null; days_remaining: number | null; mark_text: I18nText | null; registry_code: string; awaiting_user_entry: boolean; with_agency: I18nText | null; client: I18nText | null; stage: string | null }>;
  newAlerts: number;
  pending: { quotes_received: number; appointments_requested: number; unpaid_records: number; awaiting_deadlines: number; suggestions: number };
}

export async function dashboard(s: Session): Promise<DashboardData> {
  return withAccount(db(), ctx(s), async (tx) => {
    // each part's time, logged when the whole is slow (Founder, 16 Dec 2026): parts only, no account and no trademark
    const ms: Record<string, number> = {}; let at = Date.now();
    const lap = (part: string) => { ms[part] = Date.now() - at; at = Date.now(); };
    // a mark not yet activated shows its name only (Founder ruling 27 Nov 2026): it is left out of the stage counts and the dates
    const counts = rows(await tx.execute(sql`SELECT r.stage, count(*)::int AS n FROM core.record r WHERE r.activated_at IS NOT NULL OR r.terminal GROUP BY r.stage`)); lap("counts");
    const next = rows(await tx.execute(sql`
      SELECT n.timer_id, n.record_id, n.timer_type, n.due_date, n.days_remaining, n.mark_text, n.registry_code, n.awaiting_user_entry,
             (SELECT v.stage FROM core.v_record_state v WHERE v.record_id = n.record_id) AS stage,
             (SELECT name FROM core.account WHERE id = n.holding_agency_id AND n.holding_agency_id <> ${s.accountId}::uuid) AS with_agency,
             COALESCE((SELECT o.name FROM core.record r JOIN core.mark_family f ON f.id = r.mark_family_id JOIN core.account o ON o.id = f.owner_account_id
               WHERE r.id = n.record_id AND f.owner_account_id <> ${s.accountId}::uuid),
              (SELECT jsonb_build_object('en', c.name) FROM core.record r JOIN core.mark_family f ON f.id = r.mark_family_id JOIN core.client c ON c.id = f.client_id WHERE r.id = n.record_id)) AS client
        FROM (SELECT DISTINCT ON (d.record_id) d.* FROM core.v_next_dates d JOIN core.record ra ON ra.id = d.record_id AND ra.activated_at IS NOT NULL
               WHERE d.due_date IS NOT NULL OR d.awaiting_user_entry
              ORDER BY d.record_id, d.awaiting_user_entry DESC, d.due_date NULLS LAST) n
       ORDER BY n.awaiting_user_entry DESC, n.due_date NULLS LAST LIMIT 7`)); lap("next");
    const alerts = rows(await tx.execute(sql`SELECT count(*)::int AS n FROM watch.alert WHERE status = 'new'`))[0]; lap("alerts");
    const pending = rows(await tx.execute(sql`
      SELECT (SELECT count(*)::int FROM core.quote q JOIN core.quote_request qr ON qr.id = q.quote_request_id WHERE qr.owner_account_id = ${s.accountId}::uuid AND q.status = 'sent') AS quotes_received,
             (SELECT count(*)::int FROM core.appointment WHERE status = 'requested'
                AND requested_by <> (CASE WHEN agency_account_id = ${s.accountId}::uuid THEN 'agency' ELSE 'owner' END)::core.party_side) AS appointments_requested,
             (SELECT count(*)::int FROM core.v_record_state WHERE paid_state = 'read_only_unpaid') AS unpaid_records,
             (SELECT count(*)::int FROM core.v_record_state v JOIN core.record ra ON ra.id = v.record_id AND ra.activated_at IS NOT NULL WHERE v.awaiting_deadline_entry) AS awaiting_deadlines,
             (SELECT count(*)::int FROM core.v_record_state WHERE has_suggestions) AS suggestions`))[0]!; lap("pending");
    if (Object.values(ms).reduce((a, b) => a + b, 0) > 1500) console.log(JSON.stringify({ level: "warn", at: "dashboard.main", ms }));
    const stageCounts: Record<string, number> = {};
    for (const c of counts) stageCounts[String(c.stage)] = Number(c.n);
    return { stageCounts, nextDates: next as unknown as DashboardData["nextDates"], newAlerts: Number(alerts?.n ?? 0), pending: pending as unknown as DashboardData["pending"] };
  });
}

export type { Db };

/**
 * The account's administrator removes a trademark that was never activated (Founder ruling 28 Nov 2026; migration 0110).
 * It leaves every page and its number is free again; the row and its audit history are kept. The database decides who and which.
 */
/** Whether this environment offers "Clear my test data" (staging; never set on production). */
export const testClearOn = (): boolean => process.env.TEST_DATA_CLEAR === "on";
/**
 * Test environments only (Founder ruling 29 Nov 2026; migration 0114): the account's administrator removes all of the
 * account's trademarks at once, active ones included. The database refuses unless this transaction says it is a
 * test environment, and the application says so only where TEST_DATA_CLEAR=on.
 */
export async function clearTestData(s: Session): Promise<number> {
  if (!testClearOn()) throw new Error("not a test environment");
  return withAccount(db(), ctx(s), async (tx) => {
    await tx.execute(sql`SELECT set_config('meesam.test_clear', 'on', true)`);
    return Number(rows(await tx.execute(sql`SELECT core.fn_test_data_clear() AS n`))[0]?.n ?? 0);
  });
}

export async function removeRecord(s: Session, recordId: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_record_remove(${recordId}::uuid)`));
}

/** An administrator removes a document from a record (migration 0033): kept and audited, no longer listed. Returns the record id. */
export async function removeDocument(s: Session, documentId: string): Promise<string> {
  return String(rows(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_document_remove(${documentId}::uuid) AS id`)))[0]!.id);
}
