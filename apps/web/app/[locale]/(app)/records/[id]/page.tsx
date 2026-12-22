import Link from "next/link";
import { tzLabel } from "@/lib/tz";
import { notFound, redirect } from "next/navigation";
import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { formatDate, formatDateTime, formatTime, isLocale, pickText, translator } from "@meesam/i18n";
import { db } from "@/lib/db";
import { getSession } from "@/lib/session";
import { recordPublicationPages } from "@/lib/publications";
import { calendarMine } from "@/lib/calendar";
import { holdingAgencies, listMessages, markThreadRead, unreadOnRecord } from "@/lib/messages";
import { OtherAccount } from "@/components/OtherAccount";
import { LocalTime } from "@/components/LocalTime";
import { cookies } from "next/headers";
import { PassTo } from "@/components/PassTo";
import { canTakeBack, latestPass } from "@/lib/pass";
import { listInstructionInvites, listInstructions, namedOffices } from "@/lib/instructions";
import { assignableUsers, timerAcks } from "@/lib/timerAcks";
import { listDirectory } from "@/lib/appointments";
import { appUrl } from "@/lib/mail";
import { timerLabel } from "@/lib/timers";
import { getRecord } from "@/lib/records";
import { GOODS_LANGS, otherMatches, recordNews, recordWatch } from "@/lib/alerts";
import { GoodsOfficial } from "@/components/GoodsOfficial";
import { countSameMarks } from "@/lib/sameMark";
import { listPrintFixes, recordMarkEmail, goodsSource, ownGoodsOfficial, recordPublishedGoods } from "@/lib/printFix";
import { goodsDiffer, goodsDiff } from "@/lib/goodsCompare";
import { publishedPictureKey } from "@/lib/intake";
import { bestMarkImage } from "@/lib/markImage";
import { DOC_TYPES } from "@/lib/upload";
import { Field } from "@/components/Field";
import { Btn, Due, Empty, MarkName, Panel, Table } from "@/components/ms";
import { PrintButton } from "@/components/PrintButton";
import { COUNTRIES } from "@/components/countries";
import { FileDrop, ImageDrop } from "@/components/FileDrop";

export const dynamic = "force-dynamic";

/** The nine stages of item 42, in order; 6, 8 and 9 run beside a registered mark (event stages). */
const STAGES = [
  "pre_filing", "filing_examination", "acceptance_publication_opposition", "appeals", "registration",
  "post_registration_recordals", "renewal_grace_expiry", "challenges", "enforcement",
] as const;
const EVENT_STAGES: Record<number, string> = { 6: "recordal", 8: "challenged", 9: "enforcement" };
const TABS = ["overview", "request", "mark", "certificate", "documents", "timeline", "messages", "agencies", "watch", "fee"] as const;
const TABLE_NAMES: Record<string, true> = { appointment_record: true, alert: true, record: true, record_class: true, record_event: true, document: true, timer: true, record_image: true, timer_ack: true, certificate_reading: true, certificate_correction: true, cross_border_instruction: true, instruction_invite: true };
/** the record's own fields a Timeline line names when they changed (Founder, 12 Dec 2026: "Timeline doesn't show which file") */
const EDIT_FIELDS = ["application_no", "registration_no", "filing_date", "registration_date", "expiry_date", "stage", "activation_requested_at", "activated_at", "mark_image_doc_id", "warnings", "priority_claimed", "registry_checked_at", "poa_state"] as const;
/** of those, the ones whose old and new value are shown */
const EDIT_VALUES = new Set<string>(["application_no", "registration_no", "filing_date", "registration_date", "expiry_date"]);
const ALERT_LINES = new Set(["new", "reviewing", "dismissed", "relevant", "actioned"]);
const EVENTS = ["accepted", "office_action", "response_filed", "published", "opposed", "appealed", "registered", "declaration_of_use", "recordal", "renewed", "challenged", "enforcement", "refused", "withdrawn", "cancelled", "expired"];

/** Trademark record (Owner 3.4 / Agency 3.4; Pilot Prototype screen 4), laid out per item 37 as amended by item 42. */
export default async function RecordPage({ params, searchParams }: { params: Promise<{ locale: string; id: string }>; searchParams: Promise<{ tab?: string; error?: string; saved?: string; created?: string; for?: string; gl?: string }> }) {
  const { locale, id } = await params;
  const { tab: tabRaw, error, saved, created, for: forAccount, gl: glRaw } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  // a link from an e-mail names the account it was sent to; if another account is signed in here, say so
  if (forAccount && forAccount !== session.accountId) return <OtherAccount locale={locale} name={pickText(session.accountName, locale) || session.userName} email={session.email} />;
  const first = await getRecord(session, id);
  if (!first) notFound();
  // no image yet: Meesam takes the best picture it can find by itself, from the certificate or the bulletin (Founder ruling 11 Dec 2026)
  const took = first.can_edit && !first.mark_image_doc_id && !first.terminal ? await bestMarkImage(session, id).catch(() => null) : null;
  const r = took ? ((await getRecord(session, id)) ?? first) : first;
  const t = translator(locale);
  // before activation only the mark's name is shown, with the three tabs activation needs (Founder ruling 27 Nov 2026)
  const inactive = !r.activated_at && !r.terminal;
  // A trademark that is not active shows its name, number and client only. One thing more for the agency that entered it
  // (Founder, 15 Dec 2026: "what if the agent want to send it to the owner to activate and pay?"): the owner pass, and
  // taking a passed trademark back, so the Agencies tab is offered to the agency with those two panels and nothing else.
  const passWhileInactive = inactive && session.accountKind === "agency_office" && (session.role === "agency_admin" || session.role === "agent");
  const tabs: readonly (typeof TABS)[number][] = inactive ? (passWhileInactive ? ["mark", "certificate", "documents", "agencies"] : ["mark", "certificate", "documents"]) : TABS;
  const tab: (typeof TABS)[number] = (tabs as readonly string[]).includes(tabRaw ?? "") ? (tabRaw as (typeof TABS)[number]) : inactive ? "mark" : "overview";
  // the thread with the other side (owner ↔ holding agency); opening the tab marks it read
  const messages = await listMessages(session, id);
  const unread = tab === "messages" ? 0 : await unreadOnRecord(session, id);
  const watch = tab === "watch" ? await recordWatch(session, id) : null;
  const others = tab === "watch" ? await otherMatches(session, id) : [];
  // the registry's notices about this trademark sit on the Overview (Founder, 13 Dec 2026: "Yes show it on the mark's Overview"), one place only
  const news = tab === "overview" ? await recordNews(session, id) : [];
  // the other numbers the registry printed for this same mark and applicant, not in the account yet (migration 0165)
  const pubPages = tab === "documents" && !inactive ? await recordPublicationPages(session, id).catch(() => []) : [];
  const sameMarks = tab === "mark" || tab === "overview" ? await countSameMarks(session, id) : 0;
  // a "?" the registry printed inside an Arabic word: Meesam's reading, for the holder to approve (Founder, 7 Dec 2026)
  const printFixes = tab === "mark" || tab === "overview" ? (await listPrintFixes(session, id)).filter((f) => f.answer === null) : [];
  const printedEmail = tab === "mark" ? await recordMarkEmail(session, id) : null;
  // the goods and services the registry published for this trademark, readable in the official list's other languages (migration 0190)
  const gl = (GOODS_LANGS as readonly string[]).includes(glRaw ?? "") ? glRaw : undefined;
  // the record's own goods in the official list's wording of the language chosen (Founder, 11 Dec 2026: the buttons were looked for beside the goods read from the certificate)
  const ownGoods: Awaited<ReturnType<typeof ownGoodsOfficial>> = tab === "mark" && gl ? await ownGoodsOfficial(session, r.classes.map((c) => ({ id: c.id, number: c.number, goods: c.terms?.map((x) => x.ar ?? x.en ?? "").filter(Boolean).join("; ") ?? "" })), gl) : {};
  // today's whole class heading is no longer shown under the table (Founder, 14 Dec 2026: "remove this also"); each item's own official wording is in the table
  const glSource = tab === "mark" && gl ? await goodsSource(session, gl) : null;
  if (tab === "messages" && messages.some((m) => !m.mine)) await markThreadRead(session, id);
  // the agencies on the thread: those holding the record under an appointment, and an office the owner instructed itself
  const parties = await holdingAgencies(session, id);
  const canWrite = session.role !== "viewer" && parties.length > 0;
  const agencies = session.accountKind !== "agency_office" ? parties : [];
  const manyAgencies = agencies.length > 1;
  // owner pass: an agency holding the record itself (entered for a client who is not yet its owner here) may issue one
  const agencyHolds = session.accountKind === "agency_office" && !r.client;
  const canIssuePass = agencyHolds && (session.role === "agency_admin" || session.role === "agent");
  const pass = agencyHolds && tab === "agencies" ? await latestPass(session, id) : null;
  const passCode = agencyHolds && tab === "agencies" ? (await cookies()).get(`ms_pass_${id}`)?.value ?? null : null;
  // a record handed over by a pass can be taken back by the agency that issued it, while it still manages the record
  const takeBackOk = session.accountKind === "agency_office" && Boolean(r.client) && tab === "agencies" && (session.role === "agency_admin" || session.role === "agent") ? await canTakeBack(session, id) : false;
  const passLive = pass && !pass.redeemed_at && new Date(String(pass.expires_at)).getTime() > Date.now();
  // cross-border instructions on this record: the office holding it instructs another office; the instructed office sees who instructed it
  const isAgency = session.accountKind === "agency_office";
  const instructions = tab === "agencies" ? await listInstructions(session, id) : [];
  const instrInvites = tab === "agencies" ? await listInstructionInvites(session, id) : [];
  // Founder ruling 19 Nov 2026: the owner of the trademark can send an instruction too
  const canInstruct = r.holds && (isAgency ? session.role === "agency_admin" || session.role === "agent" : session.role !== "viewer");
  const instrAdmin = session.role === (isAgency ? "agency_admin" : "company_admin");
  const canName = isAgency && (session.role === "agency_admin" || session.role === "agent");
  // for the owner: offices its agency chose to name on this trademark (item 26: hidden unless named)
  const named = !isAgency && tab === "agencies" ? await namedOffices(session, id) : [];
  const docsFor = (type: string) => r.documents.filter((d) => d.id !== r.mark_image_doc_id).sort((a, b) => Number(b.doc_type === type) - Number(a.doc_type === type));
  const firstOf = (type: string) => r.documents.find((d) => d.doc_type === type)?.id ?? "";
  const offices = canInstruct && tab === "agencies" ? await listDirectory(session) : [];
  const title = pickText(r.mark_text, locale) || r.registration_no || r.application_no || t("record.untitled");
  const poaRelevant = Boolean(r.holding_agency || r.agent_of_record);
  // removing a document: administrators of an account that may edit the record (migration 0033)
  // activation (migrations 0104, 0105): asked for once the mark has its image and, if registered, its certificate
  // the registry printed a picture for this number and the mark has no image yet (migration 0126)
  const bulletinPicture = r.can_edit && !r.mark_image_doc_id ? Boolean(await publishedPictureKey(session, id).catch(() => null)) : false;
  const act = r.activation ?? { has_image: false, needs_certificate: false, has_certificate: false, ready: false, certificate_state: null, certificate_expiry: null, record_expiry: null, certificate_filing: null, record_filing: null, expiry_agrees: null, filing_agrees: null, certificate_number: null, number_agrees: null, certificate_office: null, record_office: null, office_agrees: null, certificate_classes: null, record_classes: null, classes_agree: null, certificate_name: null, name_agrees: null, number_taken: null, certificate_confirmed: null, corrections_open: null };
  const canActivate = r.holds && session.role !== "viewer";
  const canRemoveDocs = r.can_edit && (session.role === "company_admin" || session.role === "agency_admin");
  const openTimers = r.timers.filter((x) => x.state === "open");
  // acknowledge / assign (4.11): each account keeps its own, on hard deadlines (not on a window opening or a reminder)
  const acks = new Map((await timerAcks(session, id)).map((k) => [k.timer_id, k]));
  const canAck = session.role !== "viewer";
  const team = canAck ? await assignableUsers(session) : [];
  const openWarnings = (r.warnings ?? []).filter((w) => !w.confirmed_at);
  // what the record owes today, from the price list in force (Price List v1.0; migration 0059)
  const price = r.paid_state !== "paid"
    ? ((await withAccount(db(), { accountId: session.accountId, userId: session.userId }, (tx) =>
        tx.execute(sql`SELECT * FROM core.fn_record_due(${id}::uuid, current_date, false)`))) as unknown as Array<{
          case: string; years_remaining: number; list_amount: string; amount: string; introductory: boolean; credit: string; due: string; vat: string; total: string; vat_inclusive: boolean }>)[0] ?? null
    : null;
  // what the registry published for this trademark, matched by number and never merged (ruling R5, 21 Nov 2026; migration 0061)
  const shows = ((await withAccount(db(), { accountId: session.accountId, userId: session.userId }, (tx) =>
    tx.execute(sql`SELECT publication_date::text, issue_no, application_no, mark_text, classes, applicant_name, agent_name, page, differences FROM core.fn_registry_shows(${id}::uuid)`))) as unknown as Array<{
      publication_date: string; issue_no: string; application_no: string | null; mark_text: Record<string, string> | null; classes: number[] | null; applicant_name: string | null; agent_name: string | null; page: number | null;
      differences: Array<{ field: "mark_text" | "classes"; lang?: string; record: string | number[]; registry: string | number[] }> }>)[0] ?? null;
  // a short note where the goods the registry published differ from the record's (Founder, 14 Dec 2026: "With the note"); never a change
  const ownGoodsText = r.classes.map((c) => c.terms?.map((x) => x.ar ?? x.en ?? "").filter(Boolean).join("; ") ?? "").filter(Boolean).join("; ");
  const pubGoods = (tab === "overview" || tab === "mark") && shows && ownGoodsText ? await recordPublishedGoods(session, id, null) : null;
  const goodsNote = tab === "overview" && goodsDiffer(ownGoodsText, pubGoods?.goods);
  // the two wordings side by side on Mark and classes, where "Compare them" leads (Founder, 21 Dec 2026: "I couldn't found what is wrong")
  const goodsCompare = tab === "mark" && pubGoods?.goods && goodsDiffer(ownGoodsText, pubGoods.goods) ? { published: pubGoods.goods, ...goodsDiff(ownGoodsText, pubGoods.goods) } : null;
  const tz = r.rules?.calendar.timezone ?? "UTC";
  const href = (x: string) => `/${locale}/records/${id}?tab=${x}`;
  const dateOrDash = (v: string | null | undefined) => (v ? formatDate(v, locale) : "—");
  const fmt = (v: string) => formatDate(v, locale);
  const calMine = await calendarMine(session);
  const webCal = calMine.kind === "google" || calMine.kind === "outlook_com" || calMine.kind === "office365";

  // stage bar state
  const current = (STAGES as readonly string[]).indexOf(r.stage) + 1; // 1..9
  const eventTypes = new Set(r.events.map((e) => e.event_type));
  const eventsOn = new Set<number>([6, 8, 9].filter((n) => eventTypes.has(EVENT_STAGES[n] ?? "")));
  const skipped = new Set<number>(current >= 5 && !eventTypes.has("appealed") ? [4] : []);
  const statusGroup = r.terminal ? "terminal" : r.awaiting_deadline_entry || r.has_suggestions ? "user" : "progress";
  const stageLabel = (n: number) => t(`stages.${STAGES[n - 1]}`);

  // timeline items: events plus audited edits, newest first
  // what a Timeline line says of an edit: for a document its file and whether it was added or removed; for the record the fields that changed
  const editLine = (e: (typeof r.edits)[number]): string => {
    const before = e.changed?.before ?? null, after = e.changed?.after ?? null;
    const plain = t("record.editOf", { table: TABLE_NAMES[e.table_name] ? t(`record.tables.${e.table_name}`) : e.table_name });
    if (e.table_name === "document") {
      const name = String((after ?? before)?.file_name ?? "").trim();
      if (!name) return plain;
      const type = String((after ?? before)?.doc_type ?? "");
      const what = !before ? "added" : after && after.removed_at && !before.removed_at ? "removed" : !after ? "removed" : "changed";
      return t(`record.editDoc.${what}`, { name, type });
    }
    if (e.table_name === "record" && before && after) {
      const same = (x: unknown, y: unknown) => JSON.stringify(x ?? null) === JSON.stringify(y ?? null);
      const show = (v: unknown) => (v == null || v === "" ? "—" : /^\d{4}-\d{2}-\d{2}/.test(String(v)) ? formatDate(String(v).slice(0, 10), locale) : String(v));
      const fields = EDIT_FIELDS.filter((f) => !same(before[f], after[f]));
      if (fields.length) return `${plain}: ${fields.map((f) => (EDIT_VALUES.has(f) ? `${t(`record.editField.${f}`)} ${show(before[f])} → ${show(after[f])}` : t(`record.editField.${f}`))).join("; ")}`;
    }
    // lines that read as what happened, not as the name of a table (Founder, 14 Dec 2026: the Timeline "does not show what")
    // a cross-border instruction, and an invitation to an office that is not on Meesam yet (plan row 136; migration 0239)
    if (e.table_name === "cross_border_instruction") {
      if (!before) return t("record.editInstruction.sent");
      const st = String(after?.status ?? "");
      if (after && st !== String(before.status ?? "")) { if (st === "active") return t("record.editInstruction.accepted"); if (st === "declined" || st === "ended") return t(`record.editInstruction.${st}`); }
    }
    if (e.table_name === "instruction_invite") {
      const st = String(after?.status ?? "");
      if (!before) return t("record.editInvite.invited");
      if (st === "withdrawn" || st === "ended" || st === "converted") return t(`record.editInvite.${st}`);
    }
    if (e.table_name === "appointment_record") return t(`record.editAgency.${after && !after.removed_at ? "added" : "removed"}`, { agency: e.agency ? pickText(e.agency, locale) : "" });
    if (e.table_name === "alert" && after?.status && ALERT_LINES.has(String(after.status))) return t(`record.editAlert.${String(after.status)}`);
    if (e.table_name === "timer") {
      const row = after ?? before;
      const name = row?.timer_type ? timerLabel(t, String(row.timer_type)) : "";
      const due = row?.due_date ? formatDate(String(row.due_date).slice(0, 10), locale) : "—";
      if (name) return t(`record.editTimer.${!before ? "set" : after && String(before.due_date ?? "") !== String(after.due_date ?? "") ? "moved" : "updated"}`, { name, date: due });
    }
    return plain;
  };
  const tl = [
    ...r.events.map((e) => ({ key: `e${e.id}`, date: e.event_date, sort: e.created_at, event: t(`events.${e.event_type}`) + (e.registry_status ? ` — ${e.registry_status}` : ""), by: e.created_by_account ? pickText(e.created_by_account, locale) : e.created_through ? t("record.handledThrough", { agency: pickText(e.created_through, locale) }) : "Meesam", stage: true, pending: e.source === "suggested" && !e.confirmed_at })),
    // a recorded event is its own line; the edit that created it would only repeat it
    ...r.edits.filter((e) => !(e.table_name === "record_event" && !e.changed?.before)).map((e) => ({ key: `x${e.id}`, date: e.created_at.slice(0, 10), sort: e.created_at, event: editLine(e), by: e.account ? pickText(e.account, locale) : e.through ? t("record.handledThrough", { agency: pickText(e.through, locale) }) : e.table_name === "instruction_invite" ? "Meesam" : "—", stage: false, pending: false })),
    ...messages.map((m) => ({ key: `m${m.id}`, date: String(m.created_at).slice(0, 10), sort: String(m.created_at), event: `${t("record.messages.entry")}: ${m.body.length > 140 ? `${m.body.slice(0, 140)}…` : m.body}`, by: Object.values(m.author_account ?? {}).includes(m.author_name) ? pickText(m.author_account, locale) || m.author_name : `${m.author_name} · ${pickText(m.author_account, locale)}`, stage: false, pending: false })),
  ].sort((a, b) => (a.sort < b.sort ? 1 : -1));
  const Timeline = ({ items }: { items: typeof tl }) => (
    <ol className="ms-timeline">
      {items.map((it, i) => (
        <li key={it.key} className={`ms-tl${it.stage ? " is-stage" : ""}${i === 0 ? " is-latest" : ""}`}>
          <span className="ms-tl__date num">{fmt(it.date)}
            {(() => {
              // the moment the entry was recorded on Meesam; a stage event carries the registry's own date, which can be an earlier day
              const at = new Date(String(it.sort));
              if (Number.isNaN(at.getTime())) return null;
              const iso = at.toISOString();
              return String(it.date).slice(0, 10) === iso.slice(0, 10)
                ? <span className="ms-tl__time"><LocalTime iso={iso} locale={locale} fallback={formatTime(at, locale)} timeOnly /></span>
                : <span className="ms-tl__time">{t("record.recorded")} <LocalTime iso={iso} locale={locale} fallback={formatDateTime(at, locale)} /></span>;
            })()}
          </span>
          <span className="ms-tl__rail"><span className="ms-tl__dot" /></span>
          <div><div className="ms-tl__event">{it.event}{it.pending ? <> <span className="ms-tag">{t("record.flags.suggestion")}</span></> : null}</div><div className="ms-tl__by">{it.by}</div></div>
        </li>
      ))}
    </ol>
  );

  /** Open advisory checks, each with its two ways out: fix the value, or confirm it is correct (4.7 step 7). */
  const CERT_FIELDS = new Set(["application_no", "filing_date", "registration_no", "registration_date", "expiry_date"]);
  const warnFor = (field: string) => { const w = openWarnings.find((x) => x.field === field); return w ? t(`checks.${w.code}`, w.params ?? {}) : undefined; };
  const Checks = ({ onCertificate }: { onCertificate: boolean }) => (
    <div className="ms-note ms-note--warn checks-note" id="checks">
      <div style={{ flex: 1 }}>
        <div className="ms-note__t">{t("record.flags.warningsN", { n: openWarnings.length })}</div>
        <div className="ms-cap">{t("record.checksSub")}</div>
        {openWarnings.map((w) => (
          <div key={`${w.code}:${w.field}`} className="ag-line" style={{ alignItems: "flex-start" }}>
            <span><b>{t(`intake.fields.${w.field}`)}</b> — {t(`checks.${w.code}`, w.params ?? {})}
              {!CERT_FIELDS.has(w.field) || !onCertificate ? <> · <Link className="ms-link" href={`${href(CERT_FIELDS.has(w.field) ? "certificate" : w.field === "classes" ? "mark" : "timeline")}#checks`}>{t("record.fixValue")}</Link></> : <> · <span className="ms-cap">{t("record.highlightedBelow")}</span></>}
            </span>
            {r.can_edit ? (
              <form method="post" action={`/api/records/${id}/checks`} className="inline">
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="code" value={w.code} /><input type="hidden" name="field" value={w.field} />
                <input name="note" placeholder={t("intake.review.confirmPlaceholder")} className="ms-input" style={{ width: 200 }} />
                <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("record.confirmCheck")}</button>
              </form>
            ) : null}
          </div>
        ))}
      </div>
    </div>
  );

  const nextChip = r.next_due_date
    ? <Due t={t} what={timerLabel(t, r.next_timer_type)} date={r.next_due_date} dateLabel={fmt(r.next_due_date)} />
    : <Due t={t} what={r.awaiting_deadline_entry ? t("record.flags.deadline") : "—"} date={null} awaiting />;

  const managedBy = r.holding_agency ? pickText(r.holding_agency, locale) : t("portfolio.self");

  return (
    <>
      <div className="ms-row" style={{ justifyContent: "space-between" }}>
        <Link href={`/${locale}/records`} className="ms-link">{t("record.backToPortfolio")}</Link>
        <span className="ms-row">
          {/* one main button per page (ruling 29 Nov 2026): the tab's own button is the main one, so this is the quiet way to the stage change */}
          {r.can_edit && !inactive ? <Btn href={`${href("timeline")}#stage-change`} quiet>{t("record.stageChange.title")}</Btn> : null}
        </span>
      </div>

      {created ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("record.created")}</div></div> : null}
      {saved === "fromCertificate" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("record.activation.filledFromCertificate")}</div></div> : null}
      {saved === "passRedeemed" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("pass.done", { agency: managedBy })}</div></div> : saved && saved !== "fromCertificate" && !saved.startsWith("misprint") && !saved.startsWith("pass") && !saved.startsWith("instr") && saved !== "message" && saved !== "docRemoved" && !saved.startsWith("timer") ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("common.saved")}</div></div> : null}
      {saved?.startsWith("misprint") ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`misprint.saved.${saved === "misprintRight" ? "right" : "notRight"}`)}</div></div> : null}
      {error && !error.startsWith("instr") ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`record.errors.${error}`)}</div></div> : null}
      {/* the image is the registry's own print, taken with the user's approval: it serves activation, and the holder is asked each time for a better one for the watch (Founder ruling 30 Nov 2026) */}
      {r.can_edit && r.mark_image_doc_id && r.documents.find((x) => x.id === r.mark_image_doc_id)?.source === "registry_bulletin" ? <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.bulletinImageTitle")}</div><div>{t("record.bulletinImageBody")} <Link href={href("mark")} className="ms-link">{t("record.tabs.mark")}</Link></div></div></div> : null}
      {r.can_edit && r.mark_image_doc_id && r.documents.find((x) => x.id === r.mark_image_doc_id)?.source === "certificate" ? <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.certificateImageTitle")}</div><div>{t("record.certificateImageBody")} <Link href={href("mark")} className="ms-link">{t("record.tabs.mark")}</Link></div></div></div> : null}
      {r.paid_state === "read_only_unpaid" ? <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.banners.unpaidTitle")}</div><div>{t("record.banners.unpaidBody")}</div></div></div> : null}
      {/* loaded in bulk and not active yet (Founder ruling 27 Nov 2026; migration 0104): what is missing, or the way to the basket */}
      {!r.activated_at && !r.terminal ? (
        <div id="activation" className={`ms-note ms-note--${r.activation_requested_at || act.ready ? "info" : "warn"}`}><div>
          <div className="ms-note__t">{t(r.activation_requested_at ? "record.activation.inBasketTitle" : act.ready ? "record.activation.readyTitle" : "record.activation.title")}</div>
          {/* the number became active on another holder's trademark (migration 0111): this copy cannot be activated */}
          {act.number_taken ? <div style={{ margin: "6px 0", fontWeight: 600, fontSize: "1.05em", lineHeight: 1.5 }}>{t(session.accountKind === "agency_office" ? "record.activation.numberTaken" : "record.activation.numberTakenOwner")}</div> : null}
          {/* no number yet (migration 0124): the mark is kept, and is activated once its application number is entered */}
          {act.has_number === false ? <div style={{ margin: "6px 0", fontWeight: 600, lineHeight: 1.5 }}>{t("record.activation.numberMissing")}</div> : null}
          {r.activation_requested_at ? (
            <form method="post" action="/api/basket" className="ms-row no-print">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="from" value="record" />
              <Link href={`/${locale}/basket`} className="ms-btn ms-btn--sm">{t("record.activation.openBasket")}</Link>
              {canActivate ? <button type="submit" name="action" value="withdraw" className="ms-btn ms-btn--quiet ms-btn--sm">{t("basket.takeOut")}</button> : null}
            </form>
          ) : act.ready ? (
            canActivate ? (
              <form method="post" action="/api/basket" className="ms-row no-print">
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="from" value="record" />
                <button type="submit" name="action" value="request" className="ms-btn ms-btn--sm">{t("record.activation.request")}</button>
              </form>
            ) : null
          ) : (
            <ul style={{ margin: "6px 0 8px", paddingInlineStart: 22, fontWeight: 600, fontSize: "1.05em", lineHeight: 1.5 }}>
              {act.has_image ? null : <li>{t("record.activation.needImage")} <Link href={href("mark")} className="ms-link">{t("record.tabs.mark")}</Link></li>}
              {act.certificate_state === "none" ? <li>{t("record.activation.needCertificate")} <Link href={href("documents")} className="ms-link">{t("record.tabs.documents")}</Link></li> : null}
              {act.certificate_state === "unclear" ? <li>{t("record.activation.certUnclear")} <Link href={href("documents")} className="ms-link">{t("record.tabs.documents")}</Link></li> : null}
              {act.certificate_state === "mismatch" && act.number_agrees === false ? <li>{t("record.activation.certNumberMismatch", { cert: act.certificate_number ?? "—", record: [r.application_no, r.registration_no].filter((v, i, all) => v && all.indexOf(v) === i).join(" / ") || "—" })} <Link href={href("documents")} className="ms-link">{t("record.tabs.documents")}</Link></li> : null}
              {act.certificate_state === "mismatch" && act.office_agrees === false ? <li>{t("record.activation.certOfficeMismatch", { cert: act.certificate_office ?? "—", record: act.record_office ?? "—" })} <Link href={href("documents")} className="ms-link">{t("record.tabs.documents")}</Link></li> : null}
              {act.certificate_state === "mismatch" && act.classes_agree === false ? <li>{t("record.activation.certClassesMismatch", { cert: (act.certificate_classes ?? []).join(", ") || "—", record: (act.record_classes ?? []).join(", ") || "—" })} <Link href={href("mark")} className="ms-link">{t("record.tabs.mark")}</Link></li> : null}
              {act.certificate_state === "mismatch" && act.filing_agrees === false ? <li>{t("record.activation.certFilingMismatch", { cert: dateOrDash(act.certificate_filing), record: act.record_filing ? fmt(act.record_filing) : t("record.activation.noDate") })} <Link href={href("certificate")} className="ms-link">{t("record.tabs.certificate")}</Link></li> : null}
              {act.certificate_state === "mismatch" && act.expiry_agrees !== true ? <li>{t("record.activation.certMismatch", { cert: dateOrDash(act.certificate_expiry), record: act.record_expiry ? fmt(act.record_expiry) : t("record.activation.noDate") })} <Link href={href("certificate")} className="ms-link">{t("record.tabs.certificate")}</Link>
                {r.certificate_source ? <div className="ms-cap" style={{ fontWeight: 400 }}>{t("record.activation.certSource")} <bdi>“{r.certificate_source}”</bdi></div> : null}</li> : null}
              {act.certificate_state === "match" && !act.certificate_confirmed && !act.corrections_open ? <li>{t("record.activation.needConfirm")}</li> : null}
              {act.corrections_open ? <li>{t("record.activation.correctionOpen")}</li> : null}
              {act.certificate_state === "unread" ? (
                <li>{t("record.activation.certUnread")}
                  {canActivate ? <form method="post" action={`/api/records/${id}/certificate/read`} className="inline no-print"><input type="hidden" name="locale" value={locale} /> <button type="submit" className="ms-btn ms-btn--quiet ms-btn--sm">{t("record.activation.readNow")}</button></form> : null}
                </li>
              ) : null}
            </ul>
          )}
          {/* what the certificate says, confirmed with a tick or corrected field by field (Founder rulings 28 Nov 2026; migration 0113) */}
          {r.certificate_read && act.needs_certificate ? (
            <div style={{ margin: "10px 0", padding: "10px 12px", border: "1px solid currentColor", borderRadius: 8 }}>
              <div style={{ fontWeight: 600, fontSize: "1.05em" }}>{t(act.certificate_confirmed ? "record.certConfirm.confirmedTitle" : "record.certConfirm.title")}</div>
              <dl className="ms-kv">
                <dt>{t("record.certConfirm.fields.mark_text_en")}</dt><dd dir="auto">{r.certificate_read.mark_text_en ?? "—"}</dd>
                <dt>{t("record.certConfirm.fields.mark_text_ar")}</dt><dd dir="auto">{r.certificate_read.mark_text_ar ?? "—"}</dd>
                <dt>{t("record.certConfirm.fields.classes")}</dt><dd className="num">{(r.certificate_read.classes ?? []).join(", ") || "—"}</dd>
                <dt>{t("record.certConfirm.fields.filing_date")}</dt><dd>{dateOrDash(r.certificate_read.filing_date)}</dd>
                <dt>{t("record.certConfirm.fields.registration_date")}</dt><dd>{dateOrDash(r.certificate_read.registration_date)}</dd>
                <dt>{t("record.certConfirm.fields.expiry_date")}</dt><dd>{dateOrDash(r.certificate_read.expiry_date)}</dd>
              </dl>
              {r.corrections.length ? (
                <ul style={{ margin: "6px 0", paddingInlineStart: 22 }}>
                  {r.corrections.map((c) => (
                    <li key={c.id}>{t(`record.certConfirm.fields.${c.field}`)}: <bdi>“{c.corrected_value}”</bdi> · <b>{t(`record.certConfirm.states.${c.state}`)}</b>
                      {c.state === "held" ? <span className="ms-cap"> {t("record.certConfirm.heldNote")}</span> : null}
                      {c.settled_note ? <span className="ms-cap"> · {c.settled_note}</span> : null}
                      {(c.state === "held" || c.state === "checking") && canActivate ? (
                        <form method="post" action={`/api/records/${id}/certificate/confirm`} className="inline no-print"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="correction_id" value={c.id} />
                          {" "}<button type="submit" name="action" value="withdraw" className="ms-btn ms-btn--quiet ms-btn--sm">{t("record.certConfirm.withdraw")}</button></form>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : null}
              {canActivate && !act.certificate_confirmed && act.certificate_state === "match" && !act.corrections_open ? (
                <form method="post" action={`/api/records/${id}/certificate/confirm`} className="ms-row no-print" style={{ margin: "8px 0" }}>
                  <input type="hidden" name="locale" value={locale} />
                  <label><input type="checkbox" name="confirm" value="yes" required /> {t("record.certConfirm.tick")}</label>
                  <button type="submit" name="action" value="confirm" className="ms-btn ms-btn--sm">{t("record.certConfirm.button")}</button>
                </form>
              ) : null}
              {canActivate ? (
                <details className="no-print"><summary className="ms-link">{t("record.certConfirm.wrong")}</summary>
                  <p className="ms-cap">{t("record.certConfirm.wrongHelp")}</p>
                  <form method="post" action={`/api/records/${id}/certificate/confirm`} className="ms-row">
                    <input type="hidden" name="locale" value={locale} />
                    <select name="field" className="ms-input" aria-label={t("record.certConfirm.field")} required>
                      {(["mark_text_en", "mark_text_ar", "classes", "filing_date", "registration_date", "expiry_date"] as const).map((f) => <option key={f} value={f}>{t(`record.certConfirm.fields.${f}`)}</option>)}
                    </select>
                    <input name="value" className="ms-input" maxLength={300} required aria-label={t("record.certConfirm.value")} placeholder={t("record.certConfirm.value")} dir="auto" />
                    <button type="submit" name="action" value="correct" className="ms-btn ms-btn--quiet ms-btn--sm">{t("record.certConfirm.send")}</button>
                  </form>
                </details>
              ) : null}
            </div>
          ) : null}
          {/* the mark's name on the certificate differs: a note, never a bar (migration 0112) */}
          {act.name_agrees === false ? <div style={{ margin: "6px 0", fontWeight: 600 }}>{t("record.activation.certNameNote", { cert: act.certificate_name ?? "—", record: pickText(r.mark_text, locale) || "—" })}</div> : null}
          <div className="ms-cap">{t("record.activation.body")}</div>
        </div></div>
      ) : null}
      {r.terminal ? <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.banners.closedTitle")}{r.status_label ? ` · ${pickText(r.status_label, locale)}` : ""}</div><div>{t("record.banners.closedBody")}</div></div></div> : null}

      {r.stage === "pre_filing" && r.filing_request && !r.terminal ? (
        <div className="ms-note ms-note--info no-print">
          <div><div className="ms-note__t">{t("record.request.bannerTitle")}</div><div>{t("record.request.bannerBody")}</div></div>
          <span className="ms-row"><Btn href={href("request")} quiet sm>{t("record.tabs.request")}</Btn>{r.can_edit ? <Btn href={`${href("timeline")}#stage-change`} sm>{t("record.request.recordFiled")}</Btn> : null}</span>
        </div>
      ) : null}

      {inactive ? (
        <header className="ms-rh"><div className="ms-rh__top"><div className="ms-rh__id">
          {/* the number and the client tell two marks of one name apart (Founder ruling 28 Nov 2026) */}
          <div className="ms-rh__eyebrow">
            {r.registration_no ? <span>{t("intake.registrationNo")} <span className="num">{r.registration_no}</span></span> : r.application_no ? <span>{t("intake.applicationNo")} <span className="num">{r.application_no}</span></span> : null}
            {r.client ? <span>{pickText(r.client, locale)}</span> : r.client_label ? <span>{r.client_label}</span> : null}
          </div>
          <MarkName as="h1" runs={[r.mark_text?.ar, r.mark_text?.en]} />
        </div></div></header>
      ) : (
      <header className="ms-rh">
        <div className="ms-rh__top">
          <div className="ms-rh__id">
            <div className="ms-rh__eyebrow">
              <span>{pickText(r.registry_name, locale) || r.registry_code}</span>
              <span>{t(`intake.markTypes.${r.mark_type}`)}</span>
              {r.registration_no ? <span>{t("intake.registrationNo")} <span className="num">{r.registration_no}</span></span> : r.application_no ? <span>{t("intake.applicationNo")} <span className="num">{r.application_no}</span></span> : null}
              {r.classes.length ? <span>{t("intake.classes")} <span className="num">{r.classes.map((c) => c.number).join(", ")}</span></span> : null}
            </div>
            <MarkName as="h1" runs={[r.mark_text?.ar, r.mark_text?.en]} />
            <div className="ms-rh__stage">
              <span className="ms-rh__stagelabel"><span className="ms-sr">{t("record.stage")} </span><span className="ms-num">{current}</span>{stageLabel(current)}</span>
              <span className={`ms-status ms-status--${statusGroup}`} title={t(`record.statusGroup.${statusGroup}`)}><span className="ms-status__mark" aria-hidden="true" />{r.status_label ? pickText(r.status_label, locale) : t(`record.statusGroup.${statusGroup}`)}</span>
            </div>
          </div>
          <div className="ms-rh__due"><span className="ms-cap">{t("record.nextDate")}</span>{nextChip}</div>
        </div>

        <ol className="ms-stagebar" aria-label={`${t("record.stage")} ${current} / 9: ${stageLabel(current)}`}>
          {STAGES.map((s, i) => {
            const n = i + 1; const ev = n in EVENT_STAGES;
            let cls = "ms-stage";
            if (n === current) cls += ` is-current${r.terminal ? " is-terminal" : ""}`;
            else if (ev) cls += ` is-event${eventsOn.has(n) ? " is-on" : ""}`;
            else if (skipped.has(n)) cls += " is-skipped";
            else if (n < current) cls += " is-done";
            return (
              <li key={s} className={cls} aria-current={n === current ? "step" : undefined} title={`${n} · ${t(`stages.${s}`)}`}>
                <span className="ms-stage__bar" /><span className="ms-stage__meta"><span className="ms-stage__n">{n}</span><span className="ms-stage__label">{t(`stages.${s}`)}</span></span>
              </li>
            );
          })}
        </ol>
        <div className="ms-stagebar__legend ms-cap">{t("record.eventNote")}</div>

        <div className="ms-rh__bottom">
          <div className="ms-flags">
            <span className="ms-rh__flagslabel">{t("record.flagsLabel")}</span>
            {[6, 8, 9].map((n) => <span key={n} className={`ms-flag${eventsOn.has(n) ? " is-on" : ""}`}><span className="ms-flag__n">{n}</span>{t(`record.flagNames.${n}`)} <span className="ms-flag__state">{eventsOn.has(n) ? "" : `· ${t("record.none")}`}</span></span>)}
          </div>
          <div className="ms-flags">
            {poaRelevant && r.poa_state !== "present" ? <span className="flag flag-red">{t(`record.poa.${r.poa_state}`)}</span> : null}
            {openWarnings.length ? <Link href={`${href("certificate")}#checks`} className="flag flag-amber">{t("record.flags.warningsN", { n: openWarnings.length })}</Link> : null}
            {r.awaiting_deadline_entry ? <Link href={`${href("overview")}#next-dates`} className="flag flag-amber">{t("record.flags.deadline")}</Link> : null}
          </div>
        </div>
      </header>
      )}

      <nav className="tabs no-print">{tabs.filter((x) => x !== "request" || r.filing_request).map((x) => <Link key={x} href={href(x)} className={x === tab ? "active" : ""}>{x === "agencies" && session.accountKind === "agency_office" ? t("record.tabs.agenciesForAgency") : t(`record.tabs.${x}`)}{x === "documents" && r.documents.length ? <span className="ms-nav__n"> {r.documents.length}</span> : null}{x === "messages" && unread ? <span className="nav-badge"> {unread}</span> : x === "messages" && messages.length ? <span className="ms-nav__n"> {messages.length}</span> : null}</Link>)}</nav>

      {tab === "overview" && agencyHolds ? (
        <div className="ms-note ms-note--info"><div>
          <div className="ms-note__t">{t("record.pass.overviewTitle")}</div>
          <div>{t("record.pass.overviewBody")} <Link href={href("agencies")} className="ms-link">{t("record.pass.overviewLink")}</Link></div>
        </div></div>
      ) : null}
      {tab === "overview" && shows ? (
        <div className={`ms-note ${shows.differences.length || goodsNote ? "ms-note--warn" : "ms-note--info"}`} role="note">
          <div style={{ flex: 1 }}>
            <div className="ms-note__t">{t(shows.differences.length || goodsNote ? "record.registryShows.titleDiff" : "record.registryShows.titleSame")}</div>
            <div className="ms-cap">{t("record.registryShows.source", { issue: shows.issue_no, date: fmt(shows.publication_date) })}{shows.page ? <> · {t("record.registryShows.page", { n: shows.page })}</> : null}</div>
            {shows.differences.map((d, i) => (
              <div key={i} className="ag-line" style={{ alignItems: "flex-start" }}>
                <span><b>{t(`record.registryShows.field.${d.field}`)}</b> — {t("record.registryShows.line", { registry: Array.isArray(d.registry) ? d.registry.join(", ") : d.registry, record: Array.isArray(d.record) ? d.record.join(", ") : d.record })}</span>
              </div>
            ))}
            {goodsNote ? <div className="ag-line" style={{ alignItems: "flex-start" }}><span><b>{t("record.registryShows.field.goods")}</b> — {t("record.registryShows.goodsLine")} <Link className="ms-link" href={`/${locale}/records/${id}?tab=mark#compare-goods`}>{t("record.registryShows.goodsLink")}</Link></span></div> : null}
            {shows.applicant_name ? <div className="ms-cap">{t("record.registryShows.applicant", { name: shows.applicant_name })}{shows.agent_name ? <> · {t("record.registryShows.agent", { name: shows.agent_name })}</> : null}</div> : null}
            <div className="ms-cap">{t("record.registryShows.advice")}</div>
          </div>
        </div>
      ) : null}
      {tab === "overview" ? (
        <div className="ms-grid2">
          <div className="ms-stack">
            <Panel title={t("record.keyFacts")}>
              <dl className="ms-kv">
                <dt>{t("portfolio.cols.managedBy")}</dt><dd>{managedBy}</dd>
                <dt>{t("record.agentOfRecord")}</dt><dd>{r.agent_of_record ? pickText(r.agent_of_record, locale) : t("record.noAgentOfRecord")}</dd>
                <dt>{t("record.fee.state")}</dt><dd><span className={`ms-price__state ms-price__state--${r.paid_state === "paid" ? "paid" : r.paid_state === "read_only_unpaid" ? "due" : r.paid_state === "free_loaded" ? "loaded" : "free"}`}>{t(`record.paid.${r.paid_state}`)}</span></dd>
                <dt>{t("record.verifiedWithRegistry")}</dt>
                <dd>
                  {r.registry_checked_at
                    ? <span>{t("record.registryCheckedBy", { name: r.registry_checked_by?.user ?? "", account: pickText(r.registry_checked_by?.account ?? null, locale), date: fmt(String(r.registry_checked_at).slice(0, 10)) })}</span>
                    : <span className="ms-cap">{t("record.notYetChecked")}</span>}
                  {r.can_edit && session.role !== "viewer" ? (
                    <form method="post" action={`/api/records/${id}/registry-check`} className="inline">
                      <input type="hidden" name="locale" value={locale} /><input type="hidden" name="checked" value={r.registry_checked_at ? "0" : "1"} />
                      <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet" title={t("record.registryCheckHint")}>{r.registry_checked_at ? t("record.registryCheckWithdraw") : t("record.registryCheckDo")}</button>
                    </form>
                  ) : null}
                  <div className="ms-cap">{t("record.registryCheckHint")}</div>
                </dd>
                <dt>{t("record.madrid.title")}</dt><dd><span className="ms-cap">{r.is_madrid ? JSON.stringify(r.madrid) : t("record.madrid.none")}</span></dd>
              </dl>
            </Panel>
            <Panel title={t("record.nextDates")} sub={t("record.nextDatesSub", { tz: tzLabel(tz, locale) })}>
              <div id="next-dates" />
              {saved?.startsWith("timer") ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`record.ack.saved.${saved}`)}</div></div> : null}
              {openTimers.length === 0 ? <p className="ms-sub">{t("dashboard.none")}</p> : (
                <div>
                  {/* the calendar, one arrangement (migration 0211; Founder, 13 Dec 2026): the feed is the way in, the file a copy */}
                  {openTimers.some((x) => x.due_date && !x.awaiting_user_entry) ? (
                    <div className={`ms-note ${calMine.created_at && !calMine.stale ? "ms-note--ok" : "ms-note--warn"}`}>
                      <div className="ms-note__t">
                        {calMine.created_at
                          ? calMine.stale ? t("calendar.stale") : calMine.last_read_at ? t("calendar.inFeed", { date: fmt(calMine.last_read_at) }) : t("calendar.inFeedNew")
                          : t("calendar.feedOff")}
                      </div>
                      <p className="ms-row" style={{ gap: 12, flexWrap: "wrap", alignItems: "center" }}>
                        {!calMine.created_at || calMine.stale ? <Link href={`/${locale}/settings#calendar`} className="ms-btn ms-btn--sm">{t(calMine.created_at ? "calendar.openSettings" : "calendar.putAll")}</Link> : null}
                        <a href={`/api/calendar/record/${id}?locale=${locale}`} className="ms-link ms-cap">{t("calendar.asFile")}</a>
                      </p>
                    </div>
                  ) : null}
                  {openTimers.map((x) => (
                    <div key={x.id} className="ag-line">
                      {x.awaiting_user_entry ? (
                        <>
                          <Due t={t} what={timerLabel(t, x.timer_type)} date={null} awaiting />
                          {r.can_edit ? (
                            <form method="post" action={`/api/records/${id}/timers`} className="inline">
                              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="timer_id" value={x.id} />
                              <span className="ms-cap">{t("record.enterDeadline")}</span> <input type="date" max="9999-12-31" name="due_date" required dir="ltr" className="ms-input" style={{ width: "auto" }} /> <button className="ms-btn ms-btn--sm" type="submit">{t("common.save")}</button>
                            </form>
                          ) : null}
                        </>
                      ) : <><Due t={t} what={timerLabel(t, x.timer_type)} date={x.due_date} dateLabel={fmt(x.due_date!)} />
                          <a href={`/api/calendar/timer/${x.id}?locale=${locale}`} {...(webCal ? { target: "_blank", rel: "noopener noreferrer" } : {})} className="ms-link ms-cap">{t("calendar.add")}</a>
                          {x.family === "statutory" && x.timer_type !== "renewal_window" ? (() => {
                            const k = acks.get(x.id);
                            return (
                              <span className="ms-row ack-row">
                                {k?.acknowledged_at ? <span className="ms-cap">{t("record.ack.done", { name: k.acknowledged_by ?? "—", date: fmt(String(k.acknowledged_at)) })}</span>
                                  : canAck ? <form method="post" action={`/api/records/${id}/timers`} className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="timer_id" value={x.id} /><button type="submit" name="action" value="ack" className="ms-btn ms-btn--sm ms-btn--quiet">{t("record.ack.button")}</button></form>
                                  : <span className="ms-cap">{t("record.ack.none")}</span>}
                                {canAck && team.length > 1 ? (
                                  <form method="post" action={`/api/records/${id}/timers`} className="inline">
                                    <input type="hidden" name="locale" value={locale} /><input type="hidden" name="timer_id" value={x.id} />
                                    <select name="user_id" className="ms-input ms-input--sm" defaultValue={k?.assigned_user_id ?? ""} aria-label={t("record.ack.assignTo")}><option value="">{t("record.ack.nobody")}</option>{team.map((u) => <option key={u.id} value={u.id}>{u.name}</option>)}</select>
                                    <button type="submit" name="action" value="assign" className="ms-btn ms-btn--sm ms-btn--quiet">{t("record.ack.assign")}</button>
                                  </form>
                                ) : k?.assigned_to ? <span className="ms-cap">{t("record.ack.assigned", { name: k.assigned_to })}</span> : null}
                              </span>
                            );
                          })() : null}</>}
                    </div>
                  ))}
                </div>
              )}
            </Panel>
          </div>
          <div className="ms-stack">
            {poaRelevant && r.poa_state !== "present" ? <div className="ms-note ms-note--danger"><div><div className="ms-note__t">{t(`record.poa.${r.poa_state}`)}</div><div>{t("record.poaBody")}</div></div></div> : null}
            {openWarnings.length ? <Checks onCertificate={false} /> : null}
            <Panel title={t("record.recentActivity")} actions={<Link href={href("timeline")} className="ms-link">{t("record.fullTimeline")}</Link>}>
              <Timeline items={tl.slice(0, 3)} />
            </Panel>
          </div>
        </div>
      ) : null}

      {tab === "request" && r.filing_request ? (() => {
        const q = r.filing_request as { applicant?: Record<string, string | null>; route?: Record<string, string | null>; mark?: Record<string, string | null>; priority?: Record<string, string | null> | null; declarations?: { accuracy?: boolean }; accepted_at?: string };
        const country = (code?: string | null) => { const c = COUNTRIES.find((x) => x.code === code); return c ? (locale === "ar" ? c.ar : c.en) : code ?? "—"; };
        const v = (x?: string | null) => x || "—";
        return (
          <Panel title={t("record.request.title")} sub={t("record.request.sub")} actions={<PrintButton label={t("record.request.print")} />} className="print-area">
            <h3 className="ms-cap">{t("filing.steps.1")}</h3>
            <dl className="ms-kv">
              <dt>{t("filing.applicantNameAr")}</dt><dd lang="ar" dir="rtl">{v(q.applicant?.name_ar)}</dd>
              <dt>{t("filing.applicantNameEn")}</dt><dd>{v(q.applicant?.name_en)}</dd>
              <dt>{t("filing.legalForm")}</dt><dd>{v(q.applicant?.legal_form)}</dd>
              <dt>{t("filing.nationality")}</dt><dd>{country(q.applicant?.nationality)}</dd>
              <dt>{t("filing.address")}</dt><dd>{v(q.applicant?.address)}</dd>
              <dt>{t("filing.email")}</dt><dd className="num">{v(q.applicant?.email)}</dd>
              <dt>{t("filing.phone")}</dt><dd className="num">{v(q.applicant?.phone)}</dd>
            </dl>
            <h3 className="ms-cap">{t("filing.steps.2")}</h3>
            <dl className="ms-kv">
              <dt>{t("intake.registry")}</dt><dd>{pickText(r.registry_name, locale) || r.registry_code}</dd>
              <dt>{t("filing.whoFiles")}</dt><dd>{q.route?.who === "agency" ? `${t("filing.routeAgency")}${r.agent_of_record ? ` — ${pickText(r.agent_of_record, locale)}` : q.route?.agency_named ? ` — ${q.route.agency_named}` : ""}` : t("filing.routeSelf")}</dd>
            </dl>
            <h3 className="ms-cap">{t("filing.steps.3")}</h3>
            <dl className="ms-kv">
              <dt>{t("intake.markType")}</dt><dd>{t(`intake.markTypes.${r.mark_type}`)}</dd>
              <dt>{t("intake.markTextAr")}</dt><dd lang="ar" dir="rtl">{v(r.mark_text?.ar)}</dd>
              <dt>{t("intake.markTextEn")}</dt><dd>{v(r.mark_text?.en)}</dd>
              <dt>{t("filing.transliteration")}</dt><dd>{v(q.mark?.transliteration)}</dd>
              <dt>{t("filing.translation")}</dt><dd>{v(q.mark?.translation)}</dd>
              <dt>{t("filing.colourClaim")}</dt><dd>{v(q.mark?.colour_claim)}</dd>
              <dt>{t("filing.description")}</dt><dd>{v(q.mark?.description)}</dd>
            </dl>
            {r.mark_image_doc_id ? <figure className="mark-image" style={{ display: "inline-block" }}><img src={`/api/documents/${r.mark_image_doc_id}?inline=1`} alt={title} style={{ maxHeight: 200 }} /></figure> : null}
            <h3 className="ms-cap">{t("filing.steps.4")}</h3>
            {r.classes.map((c) => (
              <div key={c.id} className="ag-line" style={{ alignItems: "flex-start" }}>
                <div><b><span className="num">{c.number}</span> · {pickText(c.heading, locale)}</b><div className="ms-cap">{c.terms?.length ? c.terms.map((x) => pickText(x, locale)).join("; ") : t("filing.headingUsed")}</div></div>
              </div>
            ))}
            <h3 className="ms-cap">{t("filing.steps.5")}</h3>
            <p>{q.priority ? `${country(q.priority.country)} · ${v(q.priority.number)} · ${q.priority.date ? fmt(q.priority.date) : "—"}` : t("filing.priorityNo")}</p>
            <h3 className="ms-cap">{t("filing.steps.6")}</h3>
            <p>{r.documents.filter((x) => x.id !== r.mark_image_doc_id).map((x) => `${x.doc_type} — ${x.file_name}`).join("; ") || t("dashboard.none")}</p>
            <p className="ms-cap">{q.accepted_at ? t("record.request.acceptedOn", { date: fmt(q.accepted_at.slice(0, 10)) }) : ""} · {t("filing.notDone")}</p>
          </Panel>
        );
      })() : null}

      {/* the goods as published are no longer repeated here (Founder, 14 Dec 2026: "remove this one"); the mark's goods are shown once, under "Classes and goods"; the published page itself is with the Documents (migration 0212) */}
      {printedEmail ? <p className="ms-cap no-print">{t("markEmail.record")}: <bdi dir="ltr">{printedEmail}</bdi></p> : null}
      {printFixes.map((f) => (
        <div key={f.fix_id} className="ms-note ms-note--warn no-print" role="status"><div>
          <div className="ms-note__t">{t(`misprint.title.${f.field}`, { issue: f.issue_no, date: fmt(f.publication_date) })}</div>
          <div>{t("misprint.printed")}: <bdi>{f.printed}</bdi></div>
          <div>{t(f.in_use ? "misprint.readingInUse" : "misprint.reading")}: <b><bdi>{f.reading}</bdi></b></div>
          <div className="ms-cap">{t(f.in_use ? "misprint.keptInUse" : "misprint.kept")}</div>
          {session.role !== "viewer" ? (
            <form method="post" action="/api/records/misprint" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap", marginBlockStart: 8 }}>
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="record" value={id} /><input type="hidden" name="fix" value={f.fix_id} />
              <div><button type="submit" name="answer" value="right" className="ms-btn ms-btn--sm">{t("misprint.right")}</button></div>
              <label className="ms-field"><span className="ms-field__l">{t("misprint.should")}</span><input className="ms-input" name="note" dir="auto" maxLength={600} /></label>
              <div><button type="submit" name="answer" value="not_right" className="ms-btn ms-btn--sm ms-btn--quiet">{t("misprint.notRight")}</button></div>
            </form>
          ) : null}
        </div></div>
      ))}
      {sameMarks > 0 && (tab === "mark" || tab === "overview") ? (
        <div className="ms-note ms-note--info no-print" role="status"><div>
          <div className="ms-note__t">{t("sameMark.onRecord", { n: sameMarks })}</div>
          <div><Link href={`/${locale}/records/same-mark?record=${id}`} className="ms-link">{t("sameMark.open")}</Link></div>
        </div></div>
      ) : null}
      {tab === "mark" ? (
        <>
          <div className="ms-grid2">
            <Panel title={t("record.mark")}>
              <div className="ms-row" style={{ gap: 20, alignItems: "flex-start" }}>
                {r.can_edit ? (
                  <div>
                    <ImageDrop action={`/api/records/${id}/image`} locale={locale} accept=".png,.jpg,.jpeg,.webp" busyHint={t("common.dropBusy")} hint={t(r.mark_image_doc_id ? "record.imageDropReplace" : "record.imageDrop")}>
                      {r.mark_image_doc_id ? <img src={`/api/documents/${r.mark_image_doc_id}?inline=1`} alt={title} /> : null}
                    </ImageDrop>
                    {inactive && !r.mark_image_doc_id ? <div className="ms-cap" style={{ fontWeight: 600, marginBlock: 6 }}>{t("record.activation.imageNeeded")}</div> : null}
                    {/* no image yet and the registry printed one for this number: take it, or add a better one above (Founder, 30 Nov 2026) */}
                    {!r.mark_image_doc_id && bulletinPicture ? (
                      <form method="post" action={`/api/records/${id}/image`} className="ms-stack" style={{ gap: 6, maxWidth: 220, marginBlock: 8 }}>
                        <input type="hidden" name="locale" value={locale} /><input type="hidden" name="from" value="bulletin" />
                        <img src={`/api/records/${id}/image`} alt={title} style={{ maxWidth: "100%", maxHeight: 140, objectFit: "contain", border: "1px solid var(--line-strong)", borderRadius: 6, background: "#fff" }} />
                        <span className="ms-cap">{t("record.bulletinPicture")}</span>
                        <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("record.useBulletinPicture")}</button>
                      </form>
                    ) : null}
                    <div className="ms-cap" style={{ maxWidth: 220 }}>{t("record.imageHint")}{r.mark_image_doc_id ? <> · <a href={`/api/documents/${r.mark_image_doc_id}`} className="ms-link">{t("record.downloadOriginal")}</a></> : null}</div>
                  </div>
                ) : r.mark_image_doc_id ? <a href={`/api/documents/${r.mark_image_doc_id}`} className="mark-image" style={{ width: 200 }}><img src={`/api/documents/${r.mark_image_doc_id}?inline=1`} alt={title} style={{ maxWidth: "100%", maxHeight: 160 }} /></a> : null}
                <div className="ms-stack" style={{ gap: 6 }}>
                  <MarkName as="div" runs={[r.mark_text?.ar, r.mark_text?.en]} />
                  <dl className="ms-kv">
                    <dt>{t("intake.markType")}</dt><dd>{t(`intake.markTypes.${r.mark_type}`)}</dd>
                    {r.mark_text?.en ? <><dt>{t("record.transliteration")}</dt><dd><bdi dir="ltr">{r.mark_text.en}</bdi></dd></> : null}
                  </dl>
                </div>
              </div>
            </Panel>
            <Panel title={t("record.classesTitle")} sub={r.can_edit ? t("record.classesEditSub") : undefined}>
              {r.classes.some((c) => c.terms?.length) ? (
                <div className="gl-row no-print" id="own-goods">
                  <span className="ms-cap">{t("goodsOfficial.readIn")}</span>
                  <Link href={`/${locale}/records/${id}?tab=mark#own-goods`} scroll={false} className={gl ? "gl-btn" : "gl-btn gl-btn--on"} aria-current={gl ? undefined : "true"}>{t("goodsOfficial.asFiled")}</Link>
                  {GOODS_LANGS.map((l) => <Link key={l} href={`/${locale}/records/${id}?tab=mark&gl=${l}#own-goods`} scroll={false} className={l === gl ? "gl-btn gl-btn--on" : "gl-btn"} aria-current={l === gl ? "true" : undefined} title={t(`goodsOfficial.lang.${l}`)}>{l.toUpperCase()}</Link>)}
                </div>
              ) : null}
              {gl ? r.classes.map((c) => ownGoods[c.id]?.length ? <div key={c.id}><div className="ms-cap"><b>{t("record.classNumber")} <span className="num">{c.number}</span></b></div><GoodsOfficial source={glSource} items={ownGoods[c.id]!} lang={gl} t={t} classNumber={c.number} own /></div> : null) : null}
              {r.can_edit ? (
                <form method="post" action={`/api/records/${id}/classes`} className="form">
                  <input type="hidden" name="locale" value={locale} />
                  {r.classes.map((c) => {
                    const goods = c.terms?.map((x) => x.ar ?? x.en ?? "").filter(Boolean).join("; ") ?? "";
                    return (
                      <div key={c.id} className="class-edit">
                        <input type="hidden" name="class_id" value={c.id} />
                        <label className="field"><span className="field-label">{t("record.classNumber")}</span>
                          <input name={`number:${c.id}`} type="number" min={1} max={45} required defaultValue={c.number} dir="ltr" className="num" /></label>
                        <label className="field"><span className="field-label">{t("intake.goods")}</span>
                          <textarea name={`goods:${c.id}`} className="grow-text" rows={Math.min(16, Math.max(3, Math.ceil((goods ?? "").length / 45)))} defaultValue={goods} dir="auto" />
                          <span className="field-hint">{pickText(c.heading, locale)}</span></label>
                      </div>
                    );
                  })}
                  <div className="actions"><span className="muted small">{t("record.classesNoAdd")}</span><button className="ms-btn" type="submit">{t("common.save")}</button></div>
                </form>
              ) : r.classes.map((c) => (
                <div key={c.id} className="ag-line" style={{ alignItems: "flex-start" }}>
                  <div><b><span className="num">{c.number}</span> · {pickText(c.heading, locale)}</b>{c.terms?.length ? <div className="ms-cap">{c.terms.map((x) => pickText(x, locale)).join("; ")}</div> : null}</div>
                </div>
              ))}
              {goodsCompare && shows ? (
                <div className="warnings" id="compare-goods" style={{ marginTop: 16 }}>
                  <div className="warning">
                    <strong>{t("record.goodsCompare.title")}</strong>
                    <span className="ms-cap">{t("record.registryShows.source", { issue: shows.issue_no, date: fmt(shows.publication_date) })}{shows.page ? <> · {t("record.registryShows.page", { n: shows.page })}</> : null}</span>
                    <div><b>{t("record.goodsCompare.published")}</b><div dir="auto">{goodsCompare.published}</div></div>
                    <div><b>{t("record.goodsCompare.yours")}</b><div dir="auto">{ownGoodsText}</div></div>
                    {goodsCompare.onlyPublished.length ? <div><b>{t("record.goodsCompare.onlyPublished")}</b><ul>{goodsCompare.onlyPublished.map((x, i) => <li key={i} dir="auto">{x}</li>)}</ul></div> : null}
                    {goodsCompare.onlyRecord.length ? <div><b>{t("record.goodsCompare.onlyRecord")}</b><ul>{goodsCompare.onlyRecord.map((x, i) => <li key={i} dir="auto">{x}</li>)}</ul></div> : null}
                    <span className="ms-cap">{t("record.registryShows.advice")}</span>
                  </div>
                </div>
              ) : null}
            </Panel>
          </div>
          {r.can_edit ? (
            <Panel title={t("record.editMark")} sub={t("record.editMarkSub")}>
              <form method="post" action={`/api/records/${id}/mark`} className="form">
                <input type="hidden" name="locale" value={locale} />
                <fieldset className="field">
                  <legend className="field-label">{t("intake.markType")}</legend>
                  <div className="grid-3">
                    {(["word", "device", "combined"] as const).map((m) => (
                      <label key={m} className="choice-row"><input type="radio" name="mark_type" value={m} required defaultChecked={r.mark_type === m} /> <span>{t(`intake.markTypes.${m}`)}</span></label>
                    ))}
                  </div>
                </fieldset>
                <div className="grid-2">
                  <Field label={t("intake.markTextAr")} name="mark_text_ar" required={false}><input id="mark_text_ar" name="mark_text_ar" dir="rtl" lang="ar" defaultValue={r.mark_text?.ar ?? ""} /></Field>
                  <Field label={t("intake.markTextEn")} name="mark_text_en" required={false}><input id="mark_text_en" name="mark_text_en" dir="ltr" lang="en" defaultValue={r.mark_text?.en ?? ""} /></Field>
                </div>
                <div className="actions"><span className="muted small">{t("record.certificateNote")}</span><button className="ms-btn" type="submit">{t("common.save")}</button></div>
              </form>
            </Panel>
          ) : null}
        </>
      ) : null}

      {tab === "certificate" ? (
        <Panel title={t("record.tabs.certificate")} sub={t("record.certificateNote")}>
          {openWarnings.length ? <Checks onCertificate /> : null}
          <form method="post" action={`/api/records/${id}/certificate`} className="form">
            <input type="hidden" name="locale" value={locale} />
            <div className="grid-2">
              <Field label={t("intake.applicationNo")} name="application_no" required={false} error={warnFor("application_no")}><input id="application_no" name="application_no" dir="ltr" defaultValue={r.application_no ?? ""} disabled={!r.can_edit} /></Field>
              <Field label={t("intake.filingDate")} name="filing_date" required={false} error={warnFor("filing_date")}><input id="filing_date" name="filing_date" type="date" max="9999-12-31" dir="ltr" defaultValue={r.filing_date ?? ""} disabled={!r.can_edit} /></Field>
              {/* a registry that keeps one number from filing to registration is not asked for a second one (the UAE; Founder, 14 Dec 2026); what the record holds is carried unchanged */}
              {r.rules?.numbers?.one_number ? <input type="hidden" name="registration_no" value={r.registration_no ?? ""} /> : (
              <Field label={t("intake.registrationNo")} name="registration_no" required={false} error={warnFor("registration_no")}><input id="registration_no" name="registration_no" dir="ltr" defaultValue={r.registration_no ?? ""} disabled={!r.can_edit} /></Field>
              )}
              <Field label={t("intake.registrationDate")} name="registration_date" required={false} error={warnFor("registration_date")}><input id="registration_date" name="registration_date" type="date" max="9999-12-31" dir="ltr" defaultValue={r.registration_date ?? ""} disabled={!r.can_edit} /></Field>
              <Field label={t("intake.expiryDate")} name="expiry_date" required={false} error={warnFor("expiry_date")}><input id="expiry_date" name="expiry_date" type="date" max="9999-12-31" dir="ltr" defaultValue={r.expiry_date ?? ""} disabled={!r.can_edit} /></Field>
            </div>
            <label className="check"><input type="checkbox" name="priority_claimed" value="1" defaultChecked={r.priority_claimed} disabled={!r.can_edit} /> {t("record.priorityClaimed")}</label>
            <p className="ms-cap">{t("record.priorityClaimedHint")}</p>
            {r.can_edit ? <div className="actions"><span /><button className="ms-btn" type="submit">{t("common.save")}</button></div> : <p className="ms-sub">{t("record.readOnly")}</p>}
          </form>
        </Panel>
      ) : null}

      {tab === "documents" ? (
        <Panel title={t("record.tabs.documents")}>
          {poaRelevant && r.poa_state !== "present" ? <div className="ms-note ms-note--danger"><div><div className="ms-note__t">{t(`record.poa.${r.poa_state}`)}</div>{r.can_edit ? <div>{t("record.poaHow")}</div> : null}</div></div> : null}
          {saved === "docRemoved" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("record.docRemoved")}</div></div> : null}
          {r.documents.length > 0 && !canRemoveDocs ? <p className="ms-cap">{t("record.removeAdminOnly")}</p> : null}
          {r.documents.length === 0 ? <Empty title={t("record.noDocuments")} body={t("record.noDocumentsBody")} /> : (
            <Table head={[t("intake.documents.type"), t("record.file"), t("record.vaultName"), t("record.validUntil"), t("record.added"), ...(canRemoveDocs ? [""] : [])]}>
              {r.documents.map((dd) => (
                <tr key={dd.id}><td><span className="ms-tag ms-tag--solid num">{dd.doc_type}</span> {t(`docTypes.${dd.doc_type}`)}</td>
                  <td><a href={`/api/documents/${dd.id}`} className="ms-link">{dd.file_name}</a></td>
                  <td className="ms-cap num">{dd.object_key.split("/").pop()}</td>
                  <td>{dd.valid_until ? fmt(dd.valid_until) : dd.read_expiry ? <>{fmt(dd.read_expiry)}<div className="ms-cap">{t("record.validFromCertificate")}</div></> : "—"}</td><td>{fmt(dd.created_at)}</td>
                  {canRemoveDocs ? <td>{dd.id === r.mark_image_doc_id ? null : (
                    <details className="inline"><summary className="ms-link">{t("record.docRemove")}</summary>
                      <form method="post" action={`/api/documents/${dd.id}`} className="inline">
                        <input type="hidden" name="locale" value={locale} /><input type="hidden" name="record_id" value={id} />
                        <button type="submit" name="action" value="remove" className="ms-btn ms-btn--sm ms-btn--danger">{t("record.docRemoveConfirm")}</button>
                      </form>
                    </details>)}</td> : null}</tr>
              ))}
            </Table>
          )}
          {/* the page the registry printed the mark on, kept by Meesam and shown here, not copied into the record (migration 0212; Founder, 13 Dec 2026) */}
          {pubPages.length ? (
            <>
              <h3 className="ms-cap" style={{ marginBlockStart: 16 }}>{t("record.pubPages.title")}</h3>
              <Table head={[t("intake.documents.type"), t("record.file"), t("news.source"), t("news.when")]}>
                {pubPages.map((pp) => (
                  <tr key={pp.mark_id}><td><span className="ms-tag ms-tag--solid num">PUB</span> {t("docTypes.PUB")}</td>
                    <td><a href={`/api/publications/page?mark=${pp.mark_id}&locale=${locale}`} target="_blank" rel="noopener noreferrer" className="ms-link">{t("record.pubPages.open")}</a></td>
                    <td className="ms-cap"><span className="num">{r.registry_code}</span>{pp.issue_no ? <> · {t("news.issue", { no: `\u2068${pp.issue_no}\u2069` })}</> : null}{pp.page ? <> · {t("news.page", { n: pp.page })}</> : null}</td>
                    <td>{pp.published_on ? fmt(pp.published_on) : "—"}</td></tr>
                ))}
              </Table>
              <p className="ms-cap">{t("record.pubPages.note")}</p>
            </>
          ) : null}
          {r.can_edit ? (
            <form method="post" action={`/api/records/${id}/documents`} encType="multipart/form-data" className="form upload-form">
              <input type="hidden" name="locale" value={locale} />
              <div className="grid-2">
                <Field label={t("intake.documents.type")} name="doc_type"><select id="doc_type" name="doc_type" defaultValue={poaRelevant && r.poa_state !== "present" ? "POA" : "ORC"}>{DOC_TYPES.map((c) => <option key={c} value={c}>{c} — {t(`docTypes.${c}`)}</option>)}</select></Field>
                <Field label={t("intake.documents.file")} name="file"><FileDrop kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} hint={t("common.dropHint")} id="file" name="file" accept=".pdf,.png,.jpg,.jpeg,.webp,.tif,.tiff" required /></Field>
                <Field label={t("record.validUntil")} name="valid_until" required={false} hint={t("record.validUntilHint")}><input id="valid_until" name="valid_until" type="date" max="9999-12-31" dir="ltr" /></Field>
              </div>
              <div className="actions"><span /><button className="ms-btn ms-btn--quiet" type="submit">{t("intake.documents.upload")}</button></div>
            </form>
          ) : null}
        </Panel>
      ) : null}

      {tab === "timeline" ? (
        <div className="ms-grid2">
          <Panel title={t("record.tabs.timeline")} sub={t("record.timelineSub")}>
            {tl.length ? <Timeline items={tl} /> : <p className="ms-sub">—</p>}
          </Panel>
          <Panel title={t("record.stageChange.title")}>
            <div id="stage-change" />
            {r.can_edit ? (
              <form method="post" action={`/api/records/${id}/events`} className="form">
                <input type="hidden" name="locale" value={locale} />
                <Field label={t("record.stageChange.event")} name="event_type"><select id="event_type" name="event_type" required>{(r.stage === "pre_filing" ? ["filed", "withdrawn"] : EVENTS).map((e) => <option key={e} value={e}>{t(`events.${e}`)}</option>)}</select></Field>
                <div className="grid-2">
                  <Field label={t("record.stageChange.date")} name="event_date"><input id="event_date" name="event_date" type="date" max="9999-12-31" required dir="ltr" /></Field>
                  <Field label={t("record.stageChange.number")} name="number" required={false}><input id="number" name="number" dir="ltr" /></Field>
                </div>
                <Field label={t("record.stageChange.registryStatus")} name="registry_status" required={false} hint={t("record.stageChange.registryStatusHint")}><input id="registry_status" name="registry_status" /></Field>
                {r.holding_agency ? <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.stageChange.agencyNotifiedTitle")}</div><div>{t("record.stageChange.agencyNotified", { name: managedBy })}</div></div></div> : <p className="ms-sub">{t("record.stageChange.note")}</p>}
                <div className="actions"><span /><button className="ms-btn" type="submit">{t("record.stageChange.save")}</button></div>
              </form>
            ) : <p className="ms-sub">{t("record.readOnly")}</p>}
          </Panel>
        </div>
      ) : null}

      {tab === "messages" ? (
        <Panel title={t("record.tabs.messages")} sub={parties.length || messages.length ? t("record.messages.sub", { other: manyAgencies ? agencies.map((a) => pickText(a.name, locale)).join(locale === "ar" ? "، " : ", ") : messages[0] ? pickText(messages[0].other_account, locale) : r.client ? pickText(r.client, locale) : managedBy }) : undefined}>
          {error === "messageEmpty" || error === "messageNoAgency" || error === "messagePick" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`record.messages.errors.${error}`)}</div></div> : null}
          {messages.length === 0 ? <p className="ms-sub">{parties.length ? t("record.messages.none") : t("record.messages.noAgency")}</p> : (
            <ol className="msg-list">
              {messages.map((m) => (
                <li key={m.id} className={`msg${m.mine ? " msg--mine" : ""}`}>
                  <div className="msg__meta">{Object.values(m.author_account ?? {}).includes(m.author_name) ? <b>{pickText(m.author_account, locale) || m.author_name}</b> : <><b><bdi>{m.author_name}</bdi></b> · <bdi>{pickText(m.author_account, locale)}</bdi></>}{manyAgencies && m.mine ? <> → {pickText(m.other_account, locale)}</> : null} · <LocalTime iso={new Date(String(m.created_at)).toISOString()} locale={locale} fallback={formatDateTime(String(m.created_at), locale)} /></div>
                  <div className="msg__body">{m.body}</div>
                </li>
              ))}
            </ol>
          )}
          {canWrite ? (
            <form method="post" action={`/api/records/${id}/messages`} className="form">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="mark" value={title} />
              {manyAgencies ? (
                <fieldset className="ms-field"><legend className="ms-field__l">{t("record.messages.sendTo")}</legend><input type="hidden" name="multi" value="1" />
                  <div className="record-picks">{agencies.map((a) => <label key={a.id} className="check"><input type="checkbox" name="agency" value={a.id} defaultChecked /> {pickText(a.name, locale)}</label>)}</div>
                </fieldset>
              ) : null}
              <label className="ms-field"><span className="ms-field__l">{t("record.messages.write")}</span><textarea name="body" rows={3} maxLength={4000} required className="ms-input" /></label>
              <div className="ms-row" style={{ justifyContent: "space-between" }}><span className="ms-cap">{t("record.messages.note")}</span><button type="submit" className="ms-btn">{t("record.messages.send")}</button></div>
            </form>
          ) : parties.length ? <p className="ms-cap">{t("record.messages.viewer")}</p> : null}
        </Panel>
      ) : null}

      {tab === "agencies" && !inactive && named.length ? (
        <Panel title={t("instructions.namedTitle")}>
          {named.map((n, k) => <p key={k} className="ms-sub">{t("instructions.namedLine", { office: pickText(n.office, locale), country: n.country ?? "", agency: pickText(n.through, locale) })}</p>)}
        </Panel>
      ) : null}

      {tab === "agencies" && !inactive && (canInstruct || instructions.length || instrInvites.length) ? (
        <Panel title={t("instructions.onRecord")} sub={r.holds ? t(isAgency ? "instructions.onRecordSub" : "instructions.onRecordSubOwner") : undefined}>
          {saved?.startsWith("instr") ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`instructions.saved.${saved}`)}</div></div> : null}
          {error?.startsWith("instr") ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`instructions.errors.${error}`)}</div></div> : null}
          {instructions.map((i) => (
            <div key={i.id} className="ag-line">
              <span><b>{pickText(i.other_name, locale)}</b> <span className="ms-cap">{t(`instructions.direction.${i.direction}`)} · {t(`instructions.status.${i.status === "active" && !i.in_force ? "notInForce" : i.status}`)} · {formatDate(i.accepted_at ?? i.created_at, locale)}{i.decline_note ? ` · “${i.decline_note}”` : ""}</span></span>
              <span className="ms-row">
              {i.legal_doc_name ? <a href={`/api/instructions/${i.id}/doc?which=legal`} className="ms-link">{t("instructions.legalDoc")}</a> : null}
              {i.poa_doc_name ? <a href={`/api/instructions/${i.id}/doc?which=poa`} className="ms-link">{t("instructions.poaDoc")}</a> : null}
              {i.direction === "sent" && !i.from_is_owner && (i.status === "active" || i.status === "requested") && canName ? (
                <form method="post" action="/api/instructions" className="inline">
                  <input type="hidden" name="locale" value={locale} /><input type="hidden" name="from" value="record" /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="instruction_id" value={i.id} />
                  <button type="submit" name="action" value={i.named_to_owner ? "unname" : "name"} className="ms-btn ms-btn--sm ms-btn--quiet" title={t("instructions.nameHint")}>{t(i.named_to_owner ? "instructions.unname" : "instructions.name")}</button>
                </form>
              ) : null}
              {(i.status === "active" || (i.status === "requested" && i.direction === "sent")) && instrAdmin ? (
                <form method="post" action="/api/instructions" className="inline">
                  <input type="hidden" name="locale" value={locale} /><input type="hidden" name="from" value="record" /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="instruction_id" value={i.id} />
                  <button type="submit" name="action" value="end" className="ms-btn ms-btn--sm ms-btn--quiet">{t(i.status === "requested" ? "instructions.withdraw" : "instructions.end")}</button>
                </form>
              ) : null}
              </span>
            </div>
          ))}
          {instrInvites.map((v) => (
            <div key={v.id} className="ag-line">
              <span><b dir="ltr">{v.email}</b> <span className="ms-cap">{t("instructions.invitedWaiting")} · {formatDate(v.created_at, locale)}{v.ends_at ? ` · ${t("instructions.inviteEnds", { date: formatDate(v.ends_at, locale) })}` : ""}</span>{v.poa_file || v.legal_file || v.message ? <span className="ms-cap"> · {t("instructions.inviteCarries", { list: [v.poa_file ? t("instructions.carriesPoa", { file: v.poa_file }) : "", v.legal_file ? t("instructions.carriesLegal", { file: v.legal_file }) : "", v.message ? t("instructions.carriesMessage") : ""].filter(Boolean).join(t("common.listSep")) })}</span> : <span className="ms-cap"> · {t("instructions.inviteCarriesNothing")}</span>}</span>
              <form method="post" action="/api/instructions" className="inline">
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="from" value="record" /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="invite_id" value={v.id} />
                <button type="submit" name="action" value="withdraw_invite" className="ms-btn ms-btn--sm ms-btn--quiet">{t("instructions.withdraw")}</button>
              </form>
            </div>
          ))}
          {canInstruct ? (
            <form method="post" action="/api/instructions" className="form">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="from" value="record" /><input type="hidden" name="record_id" value={id} /><input type="hidden" name="action" value="request" /><input type="hidden" name="mark" value={`${title} (${r.registry_code})`} />
              <div className="grid-2">
                <label className="ms-field"><span className="ms-field__l">{t("instructions.pickOffice")}</span>
                  <select name="account_id" className="ms-input" defaultValue=""><option value="">{t("instructions.pickNone")}</option>{offices.map((o) => <option key={o.id} value={o.id}>{`${pickText(o.name, locale)} · ${o.country}${o.city ? ` · ${o.city}` : ""}`}</option>)}</select></label>
                <label className="ms-field"><span className="ms-field__l">{t("instructions.orEmail")}</span><input name="email" type="email" dir="ltr" maxLength={254} autoComplete="off" className="ms-input" /></label>
              </div>
              <div className="grid-2">
                <label className="ms-field"><span className="ms-field__l">{t("instructions.attachLegal")}</span>
                  <select name="legal_doc" className="ms-input" defaultValue={firstOf("LGR")}><option value="">{t("instructions.attachNone")}</option>{docsFor("LGR").map((d) => <option key={d.id} value={d.id}>{`${d.doc_type} · ${d.file_name}`}</option>)}</select></label>
                <label className="ms-field"><span className="ms-field__l">{t("instructions.attachPoa")}</span>
                  <select name="poa_doc" className="ms-input" defaultValue={firstOf("POA")}><option value="">{t("instructions.attachNone")}</option>{docsFor("POA").map((d) => <option key={d.id} value={d.id}>{`${d.doc_type} · ${d.file_name}`}</option>)}</select></label>
              </div>
              <p className="ms-cap">{t("instructions.attachNote")}</p>
              <label className="ms-field"><span className="ms-field__l">{t("links.message")}</span><input name="message" className="ms-input" maxLength={1000} /></label>
              <div className="ms-row" style={{ justifyContent: "space-between" }}><span className="ms-cap">{t("instructions.sendNote")}</span><button type="submit" className="ms-btn">{t("instructions.send")}</button></div>
            </form>
          ) : null}
          {instructions.length ? <p><Link href={`/${locale}/instructions`} className="ms-link">{t("instructions.all")}</Link></p> : null}
        </Panel>
      ) : null}

      {tab === "agencies" && (takeBackOk || error === "passTakeBack") ? (
        <Panel title={t("record.pass.takeBackTitle")} sub={t("record.pass.takeBackSub", { owner: r.client ? pickText(r.client, locale) : "" })}>
          {error === "passTakeBack" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t("record.pass.errors.passTakeBack")}</div></div> : null}
          {takeBackOk ? (
            <form method="post" action={`/api/records/${id}/pass`} className="form">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="action" value="takeback" /><input type="hidden" name="mark" value={title} />
              <label className="check"><input type="checkbox" name="confirm" value="1" required /> {t("record.pass.takeBackConfirm", { owner: r.client ? pickText(r.client, locale) : "" })}</label>
              <div className="ms-row" style={{ justifyContent: "flex-end" }}><button type="submit" className="ms-btn ms-btn--danger">{t("record.pass.takeBack")}</button></div>
            </form>
          ) : null}
        </Panel>
      ) : null}

      {tab === "agencies" && agencyHolds ? (
        <Panel title={t("record.pass.title")} sub={t("record.pass.sub")}>
          {inactive ? <div className="ms-note ms-note--info"><div>{t("record.pass.inactiveNote")}</div></div> : null}
          {saved === "passTakenBack" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("record.pass.saved.passTakenBack")}</div></div> : null}
          {saved === "pass" || saved === "passSent" || saved === "passNoMail" ? <div className={`ms-note ms-note--${saved === "passNoMail" ? "warn" : "ok"}`} role="status"><div className="ms-note__t">{t(`record.pass.saved.${saved}`)}</div></div> : null}
          {error === "pass" || error === "passEmail" || error === "passConfirm" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`record.pass.errors.${error}`)}</div></div> : null}
          {passCode && passLive ? (
            <div className="pass-code"><span className="ms-cap">{t("record.pass.codeOnce")}</span><b className="num" dir="ltr">{passCode}</b><span className="ms-cap num" dir="ltr">{`${appUrl()}/${locale}/pass`}</span></div>
          ) : null}
          {pass ? (
            <dl className="ms-kv">
              <dt>{t("record.pass.state")}</dt><dd>{pass.redeemed_at ? t("record.pass.redeemed", { date: fmt(String(pass.redeemed_at).slice(0, 10)) }) : pass.declined_at ? t("record.pass.declined", { date: fmt(String(pass.declined_at).slice(0, 10)) }) : passLive ? t("record.pass.live", { date: fmt(String(pass.expires_at).slice(0, 10)) }) : t("record.pass.expired")}</dd>
              {pass.sent_to ? <><dt>{t("record.pass.sentTo")}</dt><dd dir="ltr">{pass.sent_to}</dd></> : null}
            </dl>
          ) : <p className="ms-sub">{t("record.pass.none")}</p>}
          {canIssuePass ? (
            <form method="post" action={`/api/records/${id}/pass`} className="form">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="mark" value={title} />
              <div className="grid-2">
                <label className="ms-field"><span className="ms-field__l">{t("record.pass.mailLanguage")}</span><select name="mail_locale" className="ms-input" defaultValue={locale}><option value="en">English</option><option value="ar">العربية</option></select></label>
                <PassTo action={`/api/records/${id}/pass`} locale={locale} mark={`${title} (${r.registry_code}${r.registration_no || r.application_no ? ` ${r.registration_no || r.application_no}` : ""})`} labels={{ email: t("record.pass.email"), checking: t("record.pass.toChecking"), client: t("record.pass.toClient"), clientSame: t("record.pass.toClientSame"), notClient: t("record.pass.toNotClient"), confirm: t("record.pass.toConfirm"), confirmOpen: t("record.pass.rules") }} />
              </div>
              <div className="ms-row" style={{ justifyContent: "space-between" }}><span className="ms-cap">{passLive ? t("record.pass.replaces") : ""}</span><button type="submit" className="ms-btn">{passLive ? t("record.pass.issueNew") : t("record.pass.issue")}</button></div>
            </form>
          ) : null}
        </Panel>
      ) : null}

      {tab === "agencies" && !inactive ? (
        <div className="ms-grid2">
          <Panel title={t("record.holdingAgency")}>
            {r.holding_agency ? (
              <dl className="ms-kv"><dt>{t("record.agency")}</dt><dd>{pickText(r.holding_agency, locale)}</dd><dt>{t("record.agentOfRecord")}</dt><dd>{r.agent_of_record ? pickText(r.agent_of_record, locale) : "—"}</dd><dt>{t("record.poaLabel")}</dt><dd>{t(`record.poa.${r.poa_state}`)}</dd></dl>
            ) : <div className="ms-note ms-note--info"><div className="ms-note__t">{t(agencyHolds ? "record.heldByYourOffice" : "record.noAgency")}</div></div>}
          </Panel>
          {/* an owner appoints an agency on the Agencies page, where the trademarks it manages are chosen: one place for one thing (the button here was a placeholder that did nothing; Founder, 14 Dec 2026, scenario 7 step 6) */}
          {isAgency ? null : (
            <Panel title={t("record.addAgency")}>
              <p className="ms-sub">{t("record.agenciesWhere")}</p>
              <div className="ms-row"><Link href={`/${locale}/agencies`} className="ms-btn ms-btn--sm">{t("record.agenciesOpen")}</Link></div>
            </Panel>
          )}
        </div>
      ) : null}

      {/* what the registry's bulletin said about this trademark (Founder ruling 29 Nov 2026; migration 0116): beside the record, with its source */}
      {tab === "overview" && news.length ? (
        <Panel title={t("news.title")} sub={t("news.sub")}>
          <Table head={[t("news.when"), t("news.what"), t("news.details"), t("news.source")]}>
            {news.map((x) => {
              const f = x.fields as Record<string, unknown>;
              const line = (k: string) => (typeof f[k] === "string" && f[k] ? <div key={k}><span className="ms-cap">{t(`news.fields.${k}`)}: </span><bdi>{k === "oppose_until" ? fmt(String(f[k])) : String(f[k])}</bdi></div> : null);
              return (
                <tr key={x.id}>
                  <td>{fmt(x.publication_date)}</td>
                  <td><b>{t(`news.parts.${x.part}`)}</b></td>
                  <td>{["change", "new_owner", "new_address", "licensee", "agent", "registration_no", "registered", "changed_on", "recorded_on", "classes", "applicant", "oppose_until"].map(line)}</td>
                  <td className="ms-cap"><span className="num">{x.registry_code}</span>{x.issue_no ? <> · {t("news.issue", { no: `\u2068${x.issue_no}\u2069` })}</> : null}{x.page ? <> · {t("news.page", { n: x.page })}</> : null}</td>
                </tr>
              );
            })}
          </Table>
        </Panel>
      ) : null}
      {tab === "watch" && watch ? (
        <div className="ms-grid2">
          <Panel title={t("record.watch.registries")} sub={t("record.watch.registriesSub")}>
            {watch.watched ? null : <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.watch.off")}</div><div>{t(r.terminal ? "record.watch.offClosed" : "record.watch.offUnpaid")}</div></div></div>}
            {saved === "watchAdded" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("record.watch.added")}</div></div> : null}
            <Table head={[t("record.watch.registry"), t("record.watch.kind"), ""]}>
              {watch.registries.filter((g) => g.kind).map((g) => (
                <tr key={g.registry_id}>
                  <td><span className="num">{g.code}</span> · {pickText(g.name, locale)}</td>
                  <td>{t(`record.watch.kinds.${g.kind}`)}</td>
                  <td>{g.kind === "watch_only" && r.can_edit ? <form method="post" action={`/api/records/${id}/watch`} className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry_id" value={g.registry_id} /><button type="submit" name="action" value="remove" className="ms-btn ms-btn--sm ms-btn--quiet">{t("record.watch.remove")}</button></form> : null}</td>
                </tr>
              ))}
            </Table>
            {r.can_edit && watch.registries.some((g) => !g.kind) ? (
              <form method="post" action={`/api/records/${id}/watch`} className="ms-row" style={{ alignItems: "flex-end", marginBlockStart: 12 }}>
                <input type="hidden" name="locale" value={locale} />
                <label className="ms-field"><span className="ms-field__l">{t("record.watch.addLabel")}</span>
                  <select className="ms-input" name="registry_id">{watch.registries.filter((g) => !g.kind).map((g) => <option key={g.registry_id} value={g.registry_id}>{`${g.code} · ${pickText(g.name, locale)}`}</option>)}</select>
                </label>
                <button type="submit" name="action" value="add" className="ms-btn ms-btn--sm">{t("record.watch.add")}</button>
              </form>
            ) : null}
            <p className="ms-cap">{t("record.watch.priceNote", { price: watch.watch_only_price ?? "—" })}</p>
            <div className="ms-cap">{t("record.watchClasses")}: {r.classes.map((c) => c.number).join(", ") || "—"}</div>
          </Panel>
          <Panel title={t("record.watchAlerts")}>
            {watch.alerts === 0 ? <p className="ms-sub">{t("record.watch.noAlerts")}</p>
              : <p><span className="num">{watch.open}</span> {t("record.watch.openAlerts", { total: watch.alerts })} <Link href={`/${locale}/alerts?record=${id}&view=all`}>{t("dashboard.alertsSee")}</Link></p>}
            <p className="ms-cap">{t("alerts.footnote")}</p>
          </Panel>
          {/* Low matches (40 to 59): listed here only, never an alert (Founder ruling 22 Nov 2026) */}
          <div style={{ gridColumn: "1 / -1" }}>
            <Panel title={`${t("record.watch.others")} · ${others.length}`} sub={t("record.watch.othersSub")}>
              {others.length === 0 ? <p className="ms-sub">{t("record.watch.noOthers")}</p> : (
                <Table head={[t("record.watch.oPublished"), t("record.watch.oMark"), t("record.watch.oClasses"), t("record.watch.oApplicant"), t("record.watch.oLikeness")]}>
                  {others.map((o, k) => (
                    <tr key={k}>
                      <td><span className="num">{o.registry_code}</span> · {o.issue_no}<div className="ms-cap">{formatDate(o.published_on, locale)}</div></td>
                      <td><MarkName size="sm" runs={[o.pub_text?.ar, o.pub_text?.en]} /><div className="ms-cap num" dir="ltr">{o.pub_no ?? ""}</div></td>
                      <td className="num">{o.pub_classes.join(", ") || "—"}<div className="ms-cap">{o.class_kind === "same" ? t("alerts.classShared") : t("alerts.classDifferent")}</div></td>
                      <td dir="auto">{o.applicant_name ?? "—"}</td>
                      <td className="num">{Math.round(o.score * 100)}%</td>
                    </tr>
                  ))}
                </Table>
              )}
            </Panel>
          </div>
        </div>
      ) : null}

      {tab === "fee" ? (
        <Panel title={t("record.fee.title")}>
          <dl className="ms-kv">
            <dt>{t("record.fee.basis")}</dt><dd>{t(`record.fee.basisText.${r.paid_state}`, { fee: price?.case === "filing" ? price.amount : "" })}</dd>
            {price && price.due != null ? <>
              {price.case !== "filing" ? <>
                <dt>{t("record.fee.yearsRemaining")}</dt><dd className="num">{price.years_remaining}</dd>
                <dt>{t("record.fee.price")}</dt><dd className="num">AED {price.list_amount}</dd>
                {price.introductory ? <><dt>{t("record.fee.introductory")}</dt><dd className="num">AED {price.amount}</dd></> : null}
                {Number(price.credit) > 0 ? <><dt>{t("record.fee.credit")}</dt><dd className="num">− AED {price.credit}</dd></> : null}
              </> : null}
              <dt>{t("record.fee.due")}</dt><dd className="num">AED {price.due}</dd>
              <dt>{t("record.fee.vat")}</dt><dd className="num">AED {price.vat}</dd>
              <dt>{t("record.fee.total")}</dt><dd className="num">{price.vat_inclusive ? <strong>AED {price.total}</strong> : <>AED {price.total}</>}</dd>
            </> : null}
            <dt>{t("record.fee.state")}</dt><dd><span className={`ms-price__state ms-price__state--${r.paid_state === "paid" ? "paid" : r.paid_state === "read_only_unpaid" ? "due" : r.paid_state === "free_loaded" ? "loaded" : "free"}`}>{t(`record.paid.${r.paid_state}`)}</span></dd>
          </dl>
          <div className="ms-note ms-note--info"><div><div className="ms-note__t">{t("record.fee.pilot")}</div><div>{t("record.fee.pilotNote")} {t("record.fee.payLater")}</div></div></div>
        </Panel>
      ) : null}
      {/* a mark that was never activated can be removed by the account's administrator (Founder ruling 28 Nov 2026; migration 0110) */}
      {inactive && r.own && (session.role === "company_admin" || session.role === "agency_admin") ? (
        <Panel title={t("record.remove.title")} sub={t("record.remove.body")}>
          <form method="post" action={`/api/records/${id}/remove`} className="form">
            <input type="hidden" name="locale" value={locale} />
            <label className="check"><input type="checkbox" name="confirm" value="1" required /> {t("record.remove.confirm", { name: r.mark_text?.en || r.mark_text?.ar || r.registration_no || r.application_no || "" })}</label>
            <div className="ms-row" style={{ justifyContent: "flex-end" }}><button type="submit" className="ms-btn ms-btn--quiet">{t("record.remove.button")}</button></div>
          </form>
        </Panel>
      ) : null}
    </>
  );
}
