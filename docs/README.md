# Specification documents of record

PDF exports of the Meesam documents as they stood on the date in each file name. The editable
masters are the Claude docs; after every lock or version bump the PDF here is replaced and the
change noted in the commit message. `CLAUDE.md` at the repository root says which document
governs which area of the code.

| Folder | Contents |
|---|---|
| `01-product/` | System Description v0.4; MSM-PRD-02 Watch System (v1.1 locked + v1.2 suggestions) and its Registry Profiles annex; Price List v1.0 (ruled 21 Nov 2026, the price list in force); Business Model; End-to-End Workflow; UAE Trademark Workflow (nine stages); Agency and Owner Services and Pages; Data Architecture v0.2; Marketing Strategy and Plan; Home Page Content; Migration and Deployment Plan v0.3 |
| `02-brand/` | Brand Concept v0.2; Brief for brand designers |
| `03-legal/` | Pilot legal pack v0.1 (eight drafts, pending lawyer review) |

Amendment recorded 14 Nov 2026: Data Architecture item 14.1 — PostgreSQL **18** (Railway's pgvector
template), superseding 16.

Implementation notes recorded 15 Nov 2026 (Step 3.1, migration `0001_core.sql`) — points where the
code takes the narrowest reading and awaits a ruling, or where the Data Architecture is to be amended
at its next version:
- Cross-border instruction: the instructed office reads and edits the record it was instructed on (Founder ruling
  18 Nov 2026, point 17; migration 0027). Earlier reading: read only.
- Quote requests gained a `quote_request_recipient` table (Inferred): the document records only
- Mark image: item 43 lists 14 document type codes and none for the mark representation; the image is filed as `OTH` and pointed at by `record.mark_image_doc_id` until ruled (a 15th code such as `IMG` would make vault listings clearer).
  `sent_to_count`, but routing a request to agencies and its row-level security need the recipients.
- `core.record_state` is a regular view with `security_invoker` (not a materialised view), so RLS applies to
  it; refresh semantics are live. To be reflected in Section 7 at the next version.
- Partitioned tables (`published_mark`, `candidate`, `audit_event`, `telemetry_event`) are referenced by id
  without a database foreign key, because PostgreSQL requires the partition key inside any referenced key.
- Unverified clocks create a timer row with `awaiting_user_entry = true` and no date (item 44: no default).
- Initial risk-band thresholds 0.85 / 0.70 / floor 0.55 are an engineering start, tuned from alert feedback.
- Nice class headings and terms are loaded from the official data files in Step 3.3; the migration seeds
  the 45 class numbers only.

Step 3.2 (sign-up, verification, login — 15 Nov 2026):
- `RULING NEEDED`: no document names the login mechanism. Implemented the narrowest standard: e-mail +
  password (scrypt), e-mail confirmation link (24 h), server-side sessions (30 days, httpOnly cookie),
  password reset link (1 h). Passwordless links, UAE Pass or a second factor would be additions.
- Verification states: `pending_email` → `pending_review` (after the link) → `verified` / `rejected`
  (staff or AI decision through `core.sp_review_account`). Until the System Admin screen exists (3.10),
  staff review is a procedure call. Directory listing stays impossible until verified (0001 check).
- Licence and registration documents are captured as references now; the upload lands with the vault (3.4).
- Country list on the forms is the registries' countries plus frequent applicant countries; the full
  ISO 3166 list in Arabic and English is a data file to load (`RULING NEEDED`: source of Arabic names).
- Login, register and reset handlers live under `/api/auth/*` so the Cloudflare rate-limit rule covers them;
  a database-side throttle (8 failures / 15 min per e-mail) is the second line.

Step 3.4 (existing-mark intake, record page, vault — 16 Nov 2026):
- Intake follows System Description 4.7 as six screens (who manages → registry and stage → mark and classes →
  numbers and dates → documents → review and accept); the seventh step, "record created", is the record page.
  Answers live in `core.intake_draft` until acceptance; documents uploaded during intake are stored at once.
- Advisory checks (`apps/web/lib/checks.ts`) warn and never block; a confirmed warning keeps the user's note
  and timestamp in `record.warnings`, unconfirmed ones show as a flag on the portfolio and the record.
- Vault keys follow item 43 (`regno_serial_DDMMYY_TYPE.ext`) inside a per-registry folder; a second document of
  the same type on the same day gets `_2` before the extension. Access to a document is checked by RLS, then a
  10-minute presigned link. `RULING NEEDED`: AI pre-fill from documents is Step 3.5 (document reader).
- Clocks already over when a mark is loaded with its history are closed as `met` (`RULING NEEDED`: a distinct
  historical state instead?). Only registries with `supported = true` (UAE) can be chosen.
- An agency adding a client's mark without an appointment owns the family until an owner pass is redeemed
  (`RULING NEEDED`: confirm against Section 4.4).

Founder feedback 16 Nov 2026 (recorded for Step 3.5, document reader):
- When certificate reading is active, the intake asks for the certificate **first** and the form is then filled
  with what the reader could not find — reverse of today's order (numbers before documents).
- The publication date is not asked for on a mark that is already registered; the check now applies only to
  marks at the published / fee-paid stages.

## Design transfer (16 Nov 2026)

The visual design comes from the Claude Design artifact "Meesam Pilot Prototype" (13 Nov 2026). Its
`ds/tokens.css` and `ds/bundle.css` are copied verbatim into `apps/web/app/ds/` (edit the prototype,
then copy — never hand-edit the copies). `apps/web/app/globals.css` maps the application's class names
onto those tokens; screens move to the `ms-*` components one by one (Pass 2), dashboard and record page first.
Light and dark follow the device (`prefers-color-scheme`), as in the prototype.

## Step 3.5 — document reader (17 Nov 2026)

Intake order is now: who manages it → **certificate and documents** → registry and stage → mark and classes →
numbers and dates → review (Founder ruling 16 Nov 2026; System Description 4.7 step 5). Each upload is read by
the configured AI provider (`apps/web/lib/extract.ts`: Anthropic Messages API, key `AI_PROVIDER_KEY`, model
`AI_MODEL`, default `claude-sonnet-4-5`). Read values fill only empty fields, carry the file and the passage
they came from, are tagged "Read by AI · review" on every step and listed with their source on the review step
(4.7 step 7). A value the user types replaces the read one and drops the source. On commit the uploads are
copied to their final vault names (item 43) and the extraction is kept on `core.document.extracted` with
status `accepted` (the account holder accepted it on review). Without `AI_PROVIDER_KEY` the flow is manual.

## Step 3 item 4 — filing request (17 Nov 2026)

"Request a new filing" (System Description Section 6): seven steps following the MoET form — applicant
(pre-filled from the account), registry and who files (the registry's own who-may-file rules shown from the
profile, never enforced), mark, classes and goods (class heading or goods per class), priority, declarations
and attachments, review with advisory checks. Accepting creates a record at stage 1 (pre-filing,
`entry_mode = new_filing`, free until certificate) with the request kept in `record.filing_request`; the record
page gets a printable "Filing request" tab. Recording the application number and filing date (stage change
"Filed") moves it to stage 2. Meesam does not file, sign, pay, advise or search (Section 6, Ruled).
Not yet built, by dependency on item 5 (Links): sending the request to an agency inside Meesam and the
cross-border variant; until then the request is printed and handed over.
The selectable list of goods per class (Section 6 group 4) is loaded (migration 0023, 18 Nov 2026).

## Step 5 — Links: appointments

Owners appoint a verified agency from the directory and choose the trademarks in scope; the agency
administrator accepts or declines; either side ends the appointment and access stops at once (System
Description 4.4 link 1, item 38). Every change goes through the checked functions of migration 0010.

- Ruled (Founder, 17 Nov 2026): before it accepts, an agency sees only how many trademarks are offered,
  not their names or numbers.
- The other side's active users (not Viewers) are told by e-mail when an appointment is requested, accepted,
  declined, ended or its trademarks change (migration 0013); a waiting request also shows on the dashboard
  and as a count on the Clients / Agencies menu item.
- Ruled (Founder, 18 Nov 2026): on an agency's dashboard and portfolio the column shows the client (the
  owner of the mark), not "Self"; an owner sees Self or the agency.
- Open: an agency inviting an owner needs an invite-by-e-mail flow (with Step 6 notifications); the power of
  attorney is not yet part of the appointment flow.

## Users and roles inside an account

The administrator of a company or agency account invites users by e-mail (link valid 7 days), sets roles,
suspends, reactivates and removes them (System Description Section 3; "Company accounts: invite users,
assign roles", Ruled). Owner-company roles: Company administrator, Trademark manager. Agency roles: Agency
administrator, Agent, Viewer (items 38 and 39). Migration 0011 closes the write path on `core.app_user`.

- A Viewer's writes are refused in the route guard (`requireVerified`); buttons are not yet hidden per role.
- Ruled (Founder, 18 Nov 2026): removing a user frees the e-mail address; the person can then be invited into
  another account or register one. The removed row is kept for history (migration 0012).
- Ruled (Founder, 18 Nov 2026): an Agent answers appointment requests, as the Agency administrator does.
  Ending an appointment stays with the administrator.
- Ruled (Founder, 18 Nov 2026): the Viewer role is removed for now (not offered on the Users screen); it may be
  added back later. This departs from item 38 of the System Description v0.4, which keeps a Viewer for
  agencies: the document needs the amendment. The database still carries the role.
- Two-factor sign-in is not built yet.

## Messages on a record

One thread per record between the owner and the holding agency, text only; each message also shows on the
record's timeline (item 39 (vi)). Posting goes through `fn_message_post` (migration 0014); messages cannot be
edited or deleted. The other side's active users (not Viewers) are told by e-mail; unread messages show on
the dashboard, the side navigation and the record's Messages tab. After an appointment ends the agency no
longer sees the thread (item 38); the owner keeps it.

- Ruled (Founder, 18 Nov 2026): where more than one agency manages a trademark, the owner ticks which of them
  receive a message (one or more); each agency keeps its own thread with the owner and never sees another's.
- Ruled (Founder, 18 Nov 2026): message times are shown in each reader's own time zone, with the zone named.

## Owner pass

An agency that entered a record for a client issues a pass on the record's Agencies tab: a 12-character code,
shown once and optionally e-mailed to the owner; single use, 30 days; a new pass stops the earlier one
(4.4 link 2, item 38). The owner opens `/pass`, logs in (or creates an owner account) and confirms; the
record is attached to the owner's account (migration 0015).

- Ruled (Founder, 18 Nov 2026: keep): on redemption the issuing agency goes on managing the record under an appointment in force
  (created by the redemption), which the owner can end. The other reading — the agency loses the record until
  the owner appoints it — would cut the agency off from a record it entered. Confirm.
- Ruled (Founder, 18 Nov 2026: keep): a pass is bound to one record; if the agency kept it in a family with other records, the
  record moves to a family of its own on redemption and the others stay with the agency.
- Ruled (Founder, 18 Nov 2026): an owner the agency named on the pass (the pass was e-mailed to that address) needs
  no staff review: the owner account, once its e-mail is confirmed, is verified by redeeming the pass
  (migration 0017). This amends the 7 Nov ruling that every owner registration is verified before the account
  is active. Ruled (Founder, 18 Nov 2026: keep): a pass handed over as a bare code (no address) still needs a verified account.
- Ruled (Founder, 18 Nov 2026): a pass the agency sent to an address is attached only by a user signed in with
  that address (migration 0018); another account sees why and can switch account. A pass issued without an
  address is a bare code any verified owner account holding it can use.
- Ruled (Founder, 18 Nov 2026): the side that issued the pass can take the record back, without the other side
  confirming, and the appointment ends automatically (migration 0019; Take back on the record's "Owner pass and
  agency" tab). Bounds taken as the narrowest reading: only while the agency still manages the record (after
  the owner ends the appointment the agency has no access, item 38); the record leaves the appointment, which
  ends when it covers nothing else. Ruled (Founder, 18 Nov 2026): taking back is possible for 30 days from the day the pass was used (migration 0020). Accepted: what happens to
  documents and data the owner added meanwhile (they stay on the record and go with it).
- After login the browser returns to a waiting pass only for the address it was sent to (or a bare code);
  another account logging in from the same browser is not taken to it.
- Sign-up: an individual owner gives the name once; it is also the user's name.
- Redemption during registration (item 39 (vii)): the pass page keeps the code in the browser while the person
  logs in, creates an owner account or switches from another account; the next login returns to the pass, and
  the owner's dashboard shows it waiting.

## Deadlines on a registered mark

- Founder report 18 Nov 2026: a mark added as registered showed "Priority document due". Migration 0016 closes
  the filing-stage deadlines once the mark is registered.
- Ruled (Founder, 18 Nov 2026): the priority-document clock opens only when the record says priority is claimed (profile `requires`, migration 0020). Before: the UAE profile opened it on every filing (6 months from filing, verified).
  It only matters where priority is claimed. Should the clock open only when the record says priority is claimed?

## Founder rulings of 18 Nov 2026 on the ruling list (22 points)

Built: 1 take-back within 30 days; 7 priority clock only where priority is claimed (Certificate information tab,
filing request); 8 message times in the reader's zone; 18 mark image is document type IMG (15th code;
CLAUDE.md rule 8 amended; files stored earlier keep `_OTH` in their vault name); 19 clocks closed by loading
history are `historical`, not `met` (migration 0021).

Kept as built: 2 the owner's additions go back with a record taken back; 3 no take-back once the owner ended
the appointment; 4 the agency goes on managing after a pass is used; 5 one pass, one trademark; 6 a bare-code
pass does not verify a new owner; 9 only the Agency administrator ends an appointment; 11 a missing power of
attorney is flagged, it does not block an appointment; 15 what the document reader read is stored on the
draft before acceptance.

Ruled, to build:
- 10: an agency invites an owner by e-mail: an existing owner account receives an appointment request, a new
  one a sign-up link.
- 12: two-factor sign-in with both methods (authenticator app and e-mail code), for staff and administrators.
- 13: staff use a separate staff login, not the login of an owner or agency account.
- 17: the instructed office in a cross-border instruction may edit the record, for updates in its own country
  (amends the read-only reading in 0001; applies when cross-border is built).

Ruled and built: 16 "Verified with registry" is self-declared by the owner or the managing agency (who and when
kept; withdrawn when certificate numbers or dates change; migration 0022).

Ruled and built: 21 the Nice list is loaded from WIPO's revision file ncl-20270101 (10,123 terms in force in
2026, 10,227 from 1 Jan 2027; English, French, Spanish; migration 0023) and offered as a search-and-add picker
on the filing request. No Arabic list is in the file: Arabic screens show the English terms.
Ruled: 20 country names: the English list is used; there is no Arabic version (Founder, 18 Nov 2026).
Ruled: 13 the first staff login is mohamed.buhannad@meesam.ae (to build with two-factor sign-in).

Open: 14 AI provider key (parked);
22 watch risk-band cut-offs (before the watch goes live).

System Description v0.4 now needs amending for: Viewer removed; owner named on a pass verified without review;
a removed user's e-mail freed; the pass rules (address-bound, take-back 30 days); IMG document type;
historical clock state; priority claim; cross-border edit right.

## Two-factor sign-in (ruling 12, 18 Nov 2026)

Both methods: a code from an authenticator app (TOTP, RFC 6238) and a code sent by e-mail (6 digits, 15 minutes,
one use, six wrong tries end the attempt). Required for account administrators (company and agency) and for
anyone holding a staff role; optional for other users, who switch it on under Account. Without an
authenticator app the code is e-mailed, so nobody is locked out on the first day. Migration 0024.

- The authenticator is set up by typing a key (or opening a link on the phone); a QR code to scan is not
  offered yet, because it needs a library that cannot be added from the build environment at present.
- The authenticator secret is stored in the database unreadable by the app role, but not encrypted with a
  separate key. `RULING NEEDED`: add a configuration key (`TWO_FACTOR_KEY`) to encrypt it before production?
- An invitation accepted from its e-mail link signs the new user in without a second step (the link is the proof).
- Not built: "remember this device", recovery codes.

## Separate staff login (ruling 13, 18 Nov 2026)

Staff are users of one internal staff account and never of an owner or agency account (migration 0025). A System
Administrator invites staff under System Admin → Staff; the person chooses a password from the e-mailed link and
must pass two-step sign-in at every login. The first staff login ruled: mohamed.buhannad@meesam.ae.

- Cut-over: the staff role granted earlier on a customer login keeps working until a System Administrator has
  activated a separate staff login; at that moment every staff role on a customer login is removed.
- A new environment (production): name the first administrator's address in `SYSTEM_ADMIN_EMAILS`, then ask for
  a password reset for that address on the login page; the invitation goes to that mailbox. The variable no
  longer gives a staff role to a customer login.
- A staff login has no customer dashboard: it lands in the System Admin and reaches only its own Account page.

## Agency invites an owner by e-mail (ruling 10, 18 Nov 2026)

- Migration 0026. On Clients the administrator or an agent enters the owner's e-mail address and an optional message.
  An address that belongs to an active user of a verified owner account produces an appointment request at once
  (from the agency; the owner chooses the trademarks when accepting). Any other address gets a waiting invitation and an
  e-mail with a link to create an owner account; the invitation becomes the same request when an owner account with that
  address is verified. One waiting invitation per office and address; the office can withdraw it.
- The office learns from the outcome whether the address already has an owner account (a request shows the account's
  name). This follows from the ruling as worded.
- Founder ruling 19 Nov 2026 (migration 0028): an owner who signs up from an agency's invitation needs no staff review.
  The account is verified when the owner confirms the invited e-mail address (method `agency_invite`); the System
  Administrators receive an e-mail saying the account was created from the invitation. An owner account already waiting
  for review is verified the same way when an agency invites its address.
- Founder ruling 19 Nov 2026: an owner with no trademarks yet accepts an agency's request with none and chooses the
  trademarks later on Agencies, after adding them. An owner who has trademarks still chooses at least one.
- Founder ruling 19 Nov 2026: 50 invitations per office in 24 hours is confirmed; may be reviewed later.
- Founder ruling 19 Nov 2026 (0029): when an invitation becomes a request the owner is e-mailed as well; the inviting
  office can switch that off on the invitation form ("Also e-mail the owner…", on by default). The invitation e-mail is
  written in the language the inviting user is working in, since the owner's language is not known yet.

## Cross-border instruction (ruling 17, 18 Nov 2026)

- Migration 0027, following the Data Architecture: an instruction is agency office → agency office on one record.
  An office that holds a record (its own, or under an accepted appointment) instructs another verified office, chosen
  from the directory or named by the e-mail of one of its users (a sister office that is not listed). The instructed
  office's Administrator accepts or declines; either Administrator ends it; the sender withdraws one still waiting.
- While the instruction is active the instructed office reads and edits that record (stages, certificate details,
  documents). The right lasts only while the instructing office itself still holds the record: when its appointment
  ends, the instructed office's access ends with it.
- Disclosure (item 26): the owner cannot read the instructed office or the instruction; a change made by the instructed
  office shows to the owner as "Handled through [instructing agency]". The two offices see each other; the instructed
  office sees the owner. The instructed office is not part of the owner's message thread and cannot issue a pass.
- Built 19 Nov (0032): the sender attaches the owner's legal request and the power of attorney from the record's
  documents; the instructed office opens those two before answering. "Name the correspondent to the owner" is a switch
  per instruction, off by default, set by the instructing agency (Administrator or Agent).
- Built 19 Nov (0034): instructing an office that is not on Meesam. The sender gives the office's e-mail; the address
  receives a link to create an agency account, and the instruction (with its message and documents) reaches the
  office once staff have verified the account. The invitation lapses if the sender no longer holds the trademark.
- Not built yet: the multi-country request (Owner 3.12, Agency 3.11 "Create": one request, several countries, one
  record per country; recommended after the pilot launch).
- Founder ruling 19 Nov 2026 (0029): an Agent, as well as the Administrator, accepts or declines an instruction.
  Ending or withdrawing stays with the Administrator.
- Founder ruling 19 Nov 2026 (0029): the owner of a trademark can send an instruction to an agency office too. The
  office the owner instructed is known to the owner and the two write to each other on the record's message thread.
  An office instructed by an agency stays hidden from the owner (item 26). This departs from the Data Architecture
  (instruction = office to office) and from the v0.4 System Description; both need the revision.
- Security correction in the same migration: the app role could write instruction rows directly (0001 policy) and
  could read `core.v_record_access` across tenants (identifiers only). Both closed.

## Owners need no staff approval (ruling 19 Nov 2026)

- Migrations 0030 and 0031. An owner account, individual or company, is verified when its e-mail address is confirmed.
  Staff approval remains for agency offices. This replaces System Description 4.2 "verification before activation"
  for owners; the document needs the revision.
- An owner that staff rejected earlier stays rejected; correcting details still goes to staff.
- `RULING NEEDED`: the Founder's wording is that staff approval is "only for agencies wanted to be listed in Meesam
  agencies list where official documents required and later verified by the AI system". Narrowest reading taken: every
  agency office still waits for staff approval before it can work. Should an agency that does not want to be listed
  work without approval, with approval gating only the directory listing? Founder, 19 Nov: keep as it is for the time
  being (every agency approved by staff); to be reviewed later.

## Removing a document (staging test, 19 Nov 2026)

- Migration 0033. An administrator of an account that may edit the record removes a document uploaded by mistake.
  Nothing is deleted: the row and the vault file stay, the removal is audited and shown on the timeline, and the
  document is no longer listed or downloadable. The mark's own image is replaced on the Mark tab, not removed.
- Founder ruling 19 Nov 2026: a document is removed by the Administrator in an agency or a company, and by the
  owner himself in an individual owner account. This is what 0033 does (an individual owner's login is the
  account's administrator).
- The Documents upload form now starts on "POA" when the record's power of attorney is missing or expired, and the
  notice says how to add it.

## Notifications and timers, first part (plan Step 3 item 6; System Description 4.11) — 19 Nov 2026

- Built (0035, worker): deadline reminders. The worker runs every hour: it works out the reminder points that fell due
  by each registry's own calendar day and writes one in-app notification per account and one e-mail per user, then sends
  the e-mails. Cadences are rows in `platform.reminder_cadence`: 30-day clocks at start, 10 days, 3 days and the due day;
  renewal at window open, 6/3/1 months (the registry profile's reminder clocks) and the expiry day; grace period 3 months,
  1 month and the day. Severity: Critical when the hard deadline is within 30 days (a calendar month counts as within),
  otherwise Important. Recipients: every active user of each account that reaches the record.
- No reminder is sent for a point that had already passed when the clock was created (loading an existing mark does
  not produce a burst of old reminders).
- Built (0036): calendar feed per user (Settings), by secret link shown once; "Add to calendar" on each open date.
- Worker variables needed for reminder e-mails: `EMAIL_PROVIDER_KEY`, `EMAIL_FROM`, `APP_URL` (and `EMAIL_STREAM` if
  set on web). Without the key the reminders stay queued and are sent once it is set.
- Fixed: the nightly housekeeping job re-queued itself while running, which its own dedupe key refused, so it ran only
  once per start. Recurring jobs are now queued by the worker's own schedule.
- Built 19 Nov (0037): per-user preferences on the Account page (Important reminders at once or in the daily summary;
  daily summary of the other side's changes on or off; Critical always at once) and the daily summary e-mail, sent
  once a day after `DIGEST_HOUR_UTC` (worker variable, default 4 = 08:00 Gulf time) and only when it has content.
- Built 19 Nov (0039): acknowledge and assign on every open hard deadline (per account, any user except a Viewer,
  audited and on the timeline; the assignee is e-mailed), and escalation: a hard deadline an account has not
  acknowledged is re-sent marked "unacknowledged" to its Administrator at 7 days and to every user at 3 days.
- Not built yet from 4.11: in-app
  notification centre (the dashboard's next dates are the in-app view for now); assignment of records to users;
  the monthly fee reminder while a penalty accrues; soft, milestone and vulnerability clocks; bounce flag;
  the import review summary (bulk import is not built).
- `RULING NEEDED`: cadence for hard deadlines the document does not list (priority document, and other registries'
  clocks): 1 month (3 and 1 for others), 10 days, 3 days and the due day are taken.

## To test with real agencies in the pilot (Founder, 19 Nov 2026)

Functions built and covered by automated tests, but not exercised on staging because the staging data does not
produce the situation. They are to be confirmed with real accounts and real dates during the pilot:

- Deadline reminder e-mails (0035): the hourly worker run, the reminder points (30-day clocks at start / 10 / 3 / due
  day; renewal at window open, 6 / 3 / 1 months and expiry day; grace period), the wording in both languages, and
  delivery to every active user of each account that reaches the trademark.
- The daily summary e-mail and the notification preferences (0037).
- Escalation of unacknowledged deadlines at 7 and 3 days (0039).

## Two-step sign-in can be switched off (ruling 19 Nov 2026)

- Migration 0038. Every customer user has an on/off switch on the Account page. Default where no choice was made:
  on for the administrators of company and agency accounts, off for other users. This relaxes ruling 12 of 18 Nov
  (two-step sign-in required for administrators): it is now their choice.
- Staff logins have no switch and stay on, because a staff role reaches every account. `RULING NEEDED` if the Founder
  wants the switch for staff as well.
- Before production: consider requiring the password again to switch it off, and telling the account by e-mail.

## Bulk import (plan Step 3 item 4; System Description 4.7 "Portfolio import") — 19 Nov 2026

- Built: Portfolio → Bulk import. A spreadsheet saved as CSV is staged (`platform.import_batch` / `import_row`), its
  columns are matched to Meesam's fields (suggested from the header names, English or Arabic), each row is checked,
  and the readable rows are loaded by the same code as "Add existing trademark" (`insertLoadedRecord`), with
  `entry_mode = bulk_import`. Up to 500 rows and 2 MB per file. A template is offered.
- Advisory checks do not block a row (Ruled 10 Nov): it is loaded and keeps its warnings. Left out: rows that cannot
  be read (no known registry; nothing to identify the mark) and duplicates (same registry and application or
  registration number already in the portfolio or earlier in the file).
- The import ends with the summary of item 44: trademarks loaded, checks to review, open dates computed, dates overdue,
  dates due within 90 days. No reminders are sent about dates already past (0035).
- Loaded marks are `free_loaded`, following item 45 (existing marks are loaded free; the fee is due when the watch is
  switched on). The Data Architecture text (Section 9 item 2) still says `read_only_unpaid`; item 45 is later and wins.
  To correct in the Data Architecture revision.
- An agency's imported marks are held by the agency's own account, as with a single added mark; the owner pass moves
  each one to its owner.
- Not built: reading .xlsx directly (no spreadsheet library in the build; the page tells the user to save as CSV);
  documents per row; choosing the client per row; the free retrospective conflict report on import (needs the watch).

## Legal pages and sign-up consent (built 19 Nov 2026)

- The five public legal texts (Terms of Use, Privacy Policy, Cookie Notice, Acceptable Use Policy, AI and Watch Notice) are shown at `/{locale}/legal/{slug}` word for word from `03-legal/*.pdf` (converted by `infra/tools/legal2md.py`; "Notes for review" left out). They are v0.1 drafts: the page carries a "Draft, not yet in force" banner, the square-bracket blanks are shown as written, and the Arabic site shows the English text until the Arabic legal text exists.
- Sign-up and invitation acceptance require a tick box; what was accepted, which version and when is kept in `core.legal_acceptance` (migration 0040). Users who signed up before this have no row.
- Discrepancy for the Founder: Terms of Use 4.4 ("An owner account becomes active only after we verify the registration") no longer matches the ruling of 19 Nov 2026 (owners need no staff approval). The text is shown as written; the document needs a revision.
- Cookie Notice blanks: the build sets only strictly necessary cookies (`msm_session`, `ms_2fa`, `ms_pass_<id>`, `ms_pass_hold`, `ms_cal`, `ms_cookie_ok`); the page lists them under the draft text. No consent tool is needed until a non-essential cookie is added.
- RULING NEEDED: when the final legal versions are published, should existing users be asked to accept again at next login? (The consent note tells them they will be.)

## Public home page (built 19 Nov 2026)

- `/{locale}` now carries the nine blocks of Home Page Content v0.1 with the Section 3 copy as written (Arabic retyped from the PDF pages, since text extraction corrupts it). Block 7 shows the principle only, no figures (ruling of 10 Nov 2026).
- Held back, RULING NEEDED: the "See pricing" link (no public Pricing page yet; pricing is under review); the footer links Help, Feedback and suggestions, Contact (no public destination yet).
- Discrepancies for the Founder: (1) three Arabic stage names differ between the Home Page Content document (الطعون / القيود اللاحقة للتسجيل / الطعن في التسجيل) and the product screens (التظلّمات / التأشيرات بعد التسجيل / الطعون في التسجيل); the home page follows the document, the product is unchanged. (2) The document spells the company زيونكس, the product footer زيونيكس. (3) The document still says "ten-stage bar" in two places; nine are shown.
- Not in the document, written for the page: the Arabic section headings, the labels on the record-card illustration ("Watch active", "Stage 3 of 9"), and the sample mark name (Meesam's own).
- The site still opens in English by default on every domain (`DEFAULT_LOCALE`); the document asks for Arabic by default on the .ae and Arabic domains.

## Watch, stage 1: Fetch, and the Watch Operations Console (plan Step 3 item 8; MSM-PRD-02 Sections 3, 4, 9A) — 19 Nov 2026

- The worker job `watch.fetch` polls every source that is active, not paused and has a location in its catalogue row. It reads the page, lists the issues, downloads those whose opposition window is still open (period from the registry profile, last day to 23:59 registry time), checks the file (kind, size, date not in the future), stores it once in the publications bucket (`REG/stream/issue_checksum.ext`) and records the run. Nothing is uploaded by a person anywhere.
- Failure: retry after 5, 15 and 30 minutes; after three failures in a row the source shows "Failing" and a "source broken" incident opens with the earliest window at risk. The lead closes the incident once the source works.
- Observed 19 Nov 2026 (differs from the Watch document and the annex, which say "PDF, links on the page"): MoET publishes each issue as ONE `.rar` archive on its publications page, newest first, with number and date in the link text; issue 354 is dated 17 Nov 2026 and 353 is dated 3 Nov 2026. The archive holds the issue's PDFs, so the Madrid stream is read from the same file. The catalogue row carries this as data.
- Console (`/{locale}/ops`, staff roles watch_lead and publication_reviewer; a separate area from System Admin): Registries, Release calendar, Publications inbox, Fetcher incidents. Lead actions: pause, resume, poll now, close incident; all audited. System Admin → Staff can now give a staff member a second role.
- Not built yet: unpacking the archive and Extract (needs the AI provider key), Verify, Normalise, Compare, Alert, Learn; recovery steps 2 to 4 (other fetcher types, AI re-discovery, secondary sources); e-mail to the lead on an incident; editing the catalogue, the profile values and the release calendar from the console; Issue detail, Reviewer queue, Watch health, Retrospective, Learning releases, Audit pages; fetcher types other than the page crawler (USPTO pattern fetcher next).
- RULING NEEDED: the location stored for MoET is the page address that was reachable on 19 Nov 2026; confirm with MoET that this is the stable publications page.
- RULING NEEDED: the fetcher identifies itself to registries as "MeesamWatch/1.0 (+https://meesam.ae; publication fetcher)".
- USPTO (Founder, 19 Nov 2026): the Founder pointed to https://www.uspto.gov/learning-and-resources/xml-resources. It lists the "Trademark Daily XML Files (TDXF)" documentation (applications v2.3 of 13 Aug 2025, status codes, assignments, TTAB) hosted on data.uspto.gov; the page itself gives no download address, cadence, terms or key requirement. A structured daily XML stream would skip AI extraction and human verification (Watch document Section 4). To profile before the USPTO fetcher is built: the download location on data.uspto.gov, whether a key is needed, and the terms of use.
- First run on staging, 19 Nov 2026: reading the MoET page from the worker (Railway, Singapore) failed twice with a connection timeout at 10 seconds. The reader now uses IPv4, allows 45 seconds to connect and reports the real network error. If the timeout persists, MoET's network is not answering Railway's addresses. RULING NEEDED in that case: ask MoET to allow Meesam's fetcher from a fixed address, or run the fetcher from a UAE network.
- Second test source (Founder, 19 Nov 2026: MoET's site is sometimes unreachable and USPTO files are large): the UK IPO Trade Marks Journal. Observed: weekly on Fridays, a PDF of about 15 MB per issue (journal 2026-046 dated 13 Nov 2026), listed newest first at `https://www.ipo.gov.uk/t-tmj/t-tmj-previous.htm`. The fetcher stays off until the watch operations lead confirms re-use in the console (Registries → "Confirm re-use and switch on", basis recorded and audited). Evidence found for re-use: the data.gov.uk record lists the journal under the Open Government Licence (record last updated 2014); the IPO's current terms were not read. The UK opposition period is unverified: only the newest issue is held and no deadline is shown. The catalogue said XML for the UK; the test takes the PDF (the 230 MB XML on the page is a different data file). RULING NEEDED: which UK file the watch will finally read (PDF, or the ZIP "Compressed Journal").

### Publication sources researched 19 Nov 2026 (Founder: "do the same with the rest of the countries")

| Code | What was found | State |
|---|---|---|
| GB | Weekly journal (Fridays), PDF about 15 MB, listed newest first; Crown copyright, Open Government Licence by default (National Archives) and on data.gov.uk | Location in the catalogue; off until re-use confirmed |
| BH | Ministry of Industry and Commerce "Bulletin on Trademarks" page, PDFs of 1 to 2 MB per issue; page states objections within sixty days; no re-use terms found; the page read showed 2025 issues 10 to 20 only | Location in the catalogue; off until re-use confirmed |
| US | Weekly gazette (Tuesdays), one PDF of 228 to 597 MB at a dated address; daily XML files documented on data.uspto.gov; US government works | Notes only; waits for the daily data to be profiled |
| SA | A 2012 agency note says publication is on the Ministry of Commerce e-services site; SAIP's current publication page was not found | Not located |
| EM | EUIPO's bulletin location, bulk access and terms were not found by search | Not located |
| OM, KW, QA | No official publication page found | Not located |
| TR, IN, CN, EG, JO | IN: the journal site is search.ipindia.gov.in/IPOJournal; JO: gazette PDFs appear on mit.gov.jo; nothing confirmed | Second wave; not located |
| WO | Off until an agreement with WIPO (ruled 12 Nov 2026) | Not researched |

Nothing above is switched on. Each fetcher starts only when the watch operations lead confirms re-use in the console.
- Staging, 19 Nov 2026: (1) MoET's page was read from Railway at 14:52 and issue 353 was listed with its date, so the page reader works on the real page and the site is reachable; the file download then failed to connect, so the connection to MoET is intermittent rather than blocked. (2) After a redeploy killed a running fetch, the job stayed "running" and no source was polled again (the UK and Bahrain sources showed no poll for an hour). Fixed in the worker: a heartbeat on the job in hand, release of any job silent for two minutes, hand-back on shutdown, and a time limit on a site that connects but sends nothing.

## Founder ruling 19 Nov 2026: temporary collection of publications by hand

- Reverses, for named sources only, the ruling of 7–8 Nov 2026 ("no manual upload step") in MSM-PRD-02 Section 4 and System Description; both documents and CLAUDE.md rule 7 need the exception written in (CLAUDE.md is updated).
- Why: the UK IPO and Bahrain ministry sites answer 403 to Meesam's fetcher for the listing pages and for the file itself; the fetcher is not disguised as a browser.
- How: the watch operations lead switches a source to "Collected by hand (temporary)" on Registries, stating the reason (the fetcher is paused). When an issue is due (expected release, else a week after the last one, else at once) the lead gets an e-mail and the console shows it; the lead downloads the issue from the registry and adds it under Publications inbox with its number and date. The file gets the same shape check, is stored once by checksum in the publications bucket and is marked "added by hand" with the person's name; every step is audited. Limit 120 MB per file.
- Narrowest reading taken, RULING NEEDED: (1) "a temporary staff rule" was built as a rule for the existing watch operations lead, not as a new staff role; (2) only the lead adds files, not the publication reviewer; (3) the source must have re-use confirmed first; (4) reminders repeat every three days while an issue stays due.
- Railway: the web service needs the four `PUBLICATIONS_*` variables (it had only the vault ones) to store a file added by hand.

## Qatar publications linked (Founder, 20 Nov 2026)

- Source: Ministry of Commerce and Industry, `https://www.moci.gov.qa/en/reports-statistics`. Observed 20 Nov 2026: Industrial Property Gazette in two parts per issue (No. 352 (A) and (B), 15 Oct 2026; No. 351, 17 Sep 2026) and the Madrid Trademark Gazette (MD13 posted 11 Nov 2026, MD12 posted 8 Oct 2026), all PDF.
- Both are in the catalogue as page-crawler sources and are off until the watch operations lead confirms re-use in the console; no re-use terms were found on the site. If the site refuses the fetcher, the source can be collected by hand under the ruling of 19 Nov 2026.
- Qatar's opposition period (60 days) is verified in its profile, so issues are taken while their window is open (today: No. 352 and the Madrid numbers posted in the last 60 days).
- RULING NEEDED: (1) what parts (A) and (B) each contain (trademarks, designs, patents) and whether both are needed; (2) whether the Madrid gazette's posting date is the publication date its opposition period runs from; (3) the ministry's terms for re-use.
- Staging, 20 Nov 2026: the Qatar Madrid gazettes MD12 and MD13 were fetched automatically (the ministry's site accepts the fetcher). The national gazette failed with "no issue links were found": the page carries more markup between an entry's heading and its link than the reader's look-back reached. The look-back is widened, and the error now says whether no link matched or links matched but named no issue.
- Staging, 20 Nov 2026: Qatar's national gazette No. 352 (A) 4.6 MB and (B) 5.0 MB were fetched after the reader fix. Since then an incident closes by itself when its source works again (migration 0050), and the console tables keep dates and numbers on one line.

### Registries checked on 20 Nov 2026 (Founder: "activate all registries to test if they work")

| Code | What the office offers | Result |
|---|---|---|
| AE | One archive per issue on the MoET page | Automatic, working |
| QA | PDFs on the ministry's Reports & Statistics page (national parts A and B; Madrid) | Automatic, working |
| US | Weekly gazette PDF of about 500 MB at a dated address on the TMOG page | Location set (0051); starts by itself; result to be seen on staging |
| GB | Weekly journal PDF at a numbered address | Site answers 403 to the fetcher; collected by hand |
| BH | PDFs on the ministry's Bulletin on Trademarks page | Site answers 403 to the fetcher (19 and 20 Nov); paused |
| SA | No issue files: publication is a searchable portal (ipn.saip.gov.sa, ipgazette.saip.gov.sa) | Needs a portal adapter or a data feed from SAIP; not activated |
| TR | The office's own page turkpatent.gov.tr/bultenler (supplied by the Founder) lists the trademark bulletins (No. 504 of 12 Nov 2026) with download links; the separate site bulten.turkpatent.gov.tr disallows robots and is not used | Location set (0052); off until re-use is confirmed in the console |
| IN | Journal page lists weekly journals in class parts (No. 2287 of 16 Nov 2026) | Downloads appear to be buttons, not links, and files are large; needs its own fetcher; not activated |
| EM | Bulletin sits inside EUIPO's search application; its information page disallows robots | Needs EUIPO's data access (registration); not activated |
| KW | Only an applicants' service page found; no public gazette page | Not located |
| EG | Trademark gazette by year on the Egyptian Patent Office's site, egypo.gov.eg (index page id=99; 2026 = id=100), supplied by the Founder; the site did not answer from outside Egypt, so the layout is not yet seen | First-test location set (0053); off until re-use is confirmed; to be finished from a screenshot |
| OM, CN, JO | No official publication page found | Not located |
| WO | Off until an agreement with WIPO (ruled 12 Nov 2026) | Not activated |

RULING NEEDED: whether Meesam's fetcher obeys a site's robots rules (built as: a site that disallows robots is not activated, as for Türkiye).
- Staging, 20 Nov 2026: the USPTO gazette of 17 Nov 2026 (514.6 MB) and Türkiye's bulletin No. 504 (367.5 MB) were fetched automatically; both sites accept the fetcher. Egypt's page is reachable from the worker, but the first test picked a non-gazette PDF from the page's furniture. New catalogue mode "list_only": the worker reads a page and shows the staff its file links (Fetcher incidents, "Page read, nothing taken"), downloading nothing; Egypt's row is to be finished from that list.
- Egypt, 20 Nov 2026 (Founder's screenshot): the 2026 page is one table, a row per monthly issue (1025 of 2026-1-6 to 1035 of 2026-11-19), oldest first, the issue number being the link. The reader now supports links told by their text, values read from the link's own table row, and oldest-first pages (migration 0056). What the links return is still to be seen on staging.

## Price List v1.0 reflected in the product (Founder rulings 21 Nov 2026)

The Founder's pricing review produced "Meesam (ميسم) — Price List v1.0" (PDF in `01-product/`). It supersedes the
price points of the Business Model v0.1 and item 45's free states. Built from it (migrations 0058–0059):

- Price list version 2 in `core.price_list`: list AED 480 (10 years), introductory AED 370 while the offer is open,
  10% of the full price less per year, floor AED 195 (the introductory 5-year step stays 195), filing fee AED 100
  for a new mark (credited toward the full price, not refunded), AED 150 per additional or watch-only registry,
  AED 100 per added class, VAT-inclusive total shown to UAE buyers.
- No free states. The stored state names are kept; their meaning and wording changed: `free_new_pending` = new
  mark, filing fee due; new `filing_paid` = filing fee paid (reminders, no watch); `free_loaded` = existing mark,
  record fee due; `read_only_unpaid` and `paid` as before.
- The record's Fee tab shows list price, introductory price, the filing fee already paid, what is due, VAT and the
  total. The home page pricing lines no longer say a new mark enters free.
- `INVOICE_ISSUER` is now Xeonix Technologies (the Railway variable is changed by the Founder).

Nothing is charged yet: there is no payment gateway, and the pilot stays free.

RULING NEEDED (open in the Price List itself):
- Effective date of v1.0 (entered as 2 Dec 2026, the date of the list it replaces).
- Pilot terms and the 30-day conversion period (the pilot stays "everything free" as last ruled; the dashboard
  notice still says so).
- End date of the introductory offer (entered as open, no end date).
- Renewal price (Q4 Year 1 review); the 12-month renewal credit is carried as configuration only.
- Credit wallet; large single-registry portfolios.
- What an unpaid record may do (the list says what is paid and when, not what is withheld until then). Nothing was
  changed: only a new mark past its certificate is read-only until paid, as ruled 30 Oct and 7 Nov 2026.
- "When a new registry becomes available, every account holder is told by e-mail": not built; the moment a
  registry counts as available (switched on in the Operations Console, or announced by staff) needs a ruling.
- The legal name to print on invoices for Xeonix Technologies (legal form and licence details).

Documents that now disagree with the Price List and need the Founder's revision (not changed in code, because
legal and specification texts are documents of record):
- `03-legal` Pricing and Refund Terms v0.1, and Terms of Use 8.2 and 9.4 ("free until its registration
  certificate"); the legal texts shown in the product are still these drafts.
- Business Model v0.1 Section 7 and System Description item 45 (free load, free until certificate).
- Home Page Content v0.1 (pricing lines).
- "Data Management and Use v0.1" (draft of 21 Nov 2026) is proposals awaiting ruling (its items 10.1–10.13);
  nothing in it was built. Its Section 7.3 still names Wahaat Investment as the invoicing entity, and its Section 4
  registry table predates the sources linked on 19–20 Nov (UK, Qatar, USA, Türkiye, Egypt, India).

## Founder rulings of 21 Nov 2026 on the before-launch list (R1–R19)

- R2 AI reading model: Sonnet 5.5 by batch; one issue also read with Haiku 5.5 to compare.
- R3 Qatar: part (B) of an issue is the continuation of part (A) (split to keep the files small). Both parts are read
  as one issue. (Founder's reading; to confirm from the contents when read.)
- R4 Verification of AI-read marks in the pilot: the Founder, under the watch operations lead role, until a reviewer
  is appointed.
- R5 Data Management and Use 10.1 and 10.2 adopted: four data classes, six zones; a record is matched to its
  published mark, never merged; differences are shown as an advisory "Registry shows…" note.
- R6 Risk bands: the related-class weight is raised from 0.6 to 0.75, so identical marks in related classes alert as
  Medium (bands stay High 0.85, Medium 0.70, floor 0.55). To be reviewed against what users say. It is entered as
  configuration when the comparison stage is built; this closes the "initial risk-band cut-offs" RULING NEEDED.
- R7 All registries' dates and deadlines are verified and confirmed before they are relied on; no Qatar deadline is
  shown until its Madrid publication date is confirmed.
- R8 Data Management and Use 10.4 and 10.5 adopted: re-use register per registry, read by the fetcher's gate;
  data-quality page in the Watch Operations Console.
- R9 The fetcher obeys a site's robots rules: a site that disallows robots is not activated.
- R10 The public Pricing page shows the list price and the introductory price, with the VAT-inclusive figure for the UAE.
- R11 Footer: Help leads to a short page of questions, Feedback to a form for signed-in users, Contact to info@meesam.ae.
- R13 A separate configuration key protects two-step sign-in secrets before production.
- R14 Publication files are all kept during the pilot; retention is decided at the Year 1 review or earlier.
- R16 Production values go into Railway two days before launch, or earlier if the build is ready.
- R17 Default language on meesam.ae is English, with Arabic one click away.
- R19 Data Management and Use 10.9, 10.11 and 10.12 adopted: the "what Meesam will not do with data" list (no public
  trademark search or public mark pages; no sale of raw corpus extracts or contact lists; no use of one account's
  records to benefit another account; no first contact that cites the publication issue); the Founder holds all four
  data-owner roles until staff are hired; paid data services are studied only after Year 1.

- R15 Backup copy: Cloudflare R2, EU jurisdiction (see `infra/README.md`).

Still open from the list: R1 (AI provider key in Railway), R12 (pilot terms; a proposal was given, P1–P8), R18 (revised legal texts), and Data Management and Use 10.10.

## Re-use register and data-quality page (plan item A5; rulings R8 and R9, 21 Nov 2026)

- Operations Console → "Re-use and data quality" (`/ops/quality`). The register holds one row per registry: terms as
  read, link, date read, and yes / no / not yet read for store, show, derive, train and contact. The watch operations
  lead edits it; every change is audited. Rows were started from the bases already stated when sources were switched on.
- The gate reads the register (migration 0060): with storing set to "no", the registry's sources are paused at once,
  cannot be resumed or switched on, and no file of that registry can be recorded as stored, fetched or added by hand.
- Data quality, per source that is on: last issue, lateness, issues stored, issues waiting to be read, failed attempts
  in 30 days, open incident, marks read, marks waiting for verification.
- Not built yet (they need the reading stage): reading accuracy per registry and field, and records without a match.
- RULING NEEDED: only "store" is enforced by the gate today. "Show", "derive", "train" and "contact" are recorded
  and will be enforced where each use is built (alerts, market intelligence, model training, outreach).

## Records matched to published marks, never merged (plan item A3; ruling R5, 21 Nov 2026)

- What a registry publishes stays in `watch.published_mark`; what an account enters stays in `core.record`. Migration
  0061 adds only the link (`watch.record_match`), by registry and application number, however the number was typed.
- Only verified marks are matched. A record entered later is matched to what was already published; a corrected
  number drops the old match. Nothing in the record is ever changed by a match.
- The record's Overview shows an advisory "Registry shows…" note with the differences (mark wording, classes), the
  publication and page, and the applicant and agent as published. It appears only where the re-use register says the
  registry's data may be shown ("Show" = Yes).
- Not built: a match without a number (a scored match the user confirms) comes with the comparison stage; owner names
  are shown but not compared (spelling varies too much to compare safely).
- RULING NEEDED: capital and small accented letters (É, é) may count as a difference on a database set to plain
  sorting; to be checked on staging when the first marks are read.

## Nightly second copy of the database (plan item A7; ruling R15, 21 Nov 2026)

- The worker copies the whole database each night (after 22:00 UTC) with PostgreSQL's own tool, checks that the copy
  lists its contents, and stores it in Cloudflare R2 (EU jurisdiction), a different company and region from Railway.
- A restore test runs about weekly and on request: the copy is restored into a scratch database, compared with the
  live counts and removed. The live database is only read.
- Kept: every copy for 35 days, then the first of each month for a year.
- Meesam System Admin → Backups lists every run and lets a system administrator ask for a copy now.
- Covers the database only. RULING NEEDED: whether the documents vault and the publication files also get a second
  copy; and who is told by e-mail when a nightly copy fails (today it shows on the Backups page and in the logs).
- Not yet done from plan item A7: sign-in limits review, error monitoring, the separate key for two-step sign-in
  secrets (ruling R13).

## Reading tests (plan item A1, first step; ruling R2, 21 Nov 2026)

- Operations Console → Reading tests: the watch operations lead picks a stored issue, a first page, one to five pages
  and a model (Sonnet 5.5 or Haiku 5.5). The worker brings the file from the bucket, opens it if it is an archive,
  cuts out the pages and sends only those to the AI reader. What it read (marks, numbers, classes, applicants, agents,
  dates, its own confidence and notes) is shown beside the test, with the size of the request and reply.
- A test loads nothing among the published marks and reaches no account. It exists to judge the reader on real pages
  and to compare the two models before the reading stage is built in full.
- The re-use gate applies: no test on a registry whose register says storing is not allowed. At most 30 tests an hour.
- The certificate reader in "Add existing trademark" now defaults to Sonnet 5.5.
- RULING NEEDED after the first tests: which model reads the pilot registries; whether the mark's picture is cut out
  of the page by the reader's description or by a separate step; how many pages go in one request.

## First reading test and what it changed (staging, 21 Nov 2026)

- The first test (Qatar 352 (A), PDF pages 5–6, Sonnet 5.5) read two index pages: 44 rows of number, class and
  picture, so no owner, agent or date, and the "page" shown was the page inside the excerpt. The Founder found the
  result inaccurate on page number, classes, mark name, owner and agency, and supplied issue 351 (A).
- Qatar's layout, read from issue 351 (A): PDF pages 1–4 cover, 5–14 index, entries from PDF page 16 (printed page
  1). One entry per mark; each entry page is headed by the class, the application number in brackets and the issue;
  the entry gives the picture, "قدم عنها الطلب رقم … بتاريخ …", the goods, "طالب التسجيل", the address and, under
  "عنوان المراسلة", the agent. Long goods lists run over several pages under the same heading. The file has a good
  text layer.
- Changes (migration 0065): the layout is data on the source (`fetch_spec.read`); a test with no first page starts
  at the first page of entries; the reader is told the layout, lists one entry per mark across pages, returns no
  marks for index pages, and gives the printed page number; the console shows the PDF page and the printed page.
- For the full reading stage this means: entries are grouped by application number across pages, not read page by
  page; the index gives the complete list of numbers, classes and pages to check the reading against.

## First true reading of entries, and translation by selection (staging, 21 Nov 2026)

- Qatar 352 (A), PDF pages 17–21, Sonnet 5.5: five entries read. Checked against the file's own text: all five
  numbers, filing dates, classes, applicants and agents agree, except one letter in one applicant name (the file
  prints "ئي.إل.إف", the reader gave "ثي.إل.إف") and the agent's city being joined to the agent's name. The reader
  now returns the city separately.
- Issue 352 stores its Arabic in presentation forms, issue 351 in plain letters; the start-finding compares both.
- Founder's question: can the Arabic information be shown in other languages, by selection? A reading test can now
  name one language: the reader adds the applicant and agent names in that script, the goods translated and the
  meaning of the mark's wording, beside what is printed and never in place of it; shown marked "≈".
- RULING NEEDED for the product: which fields are translated (proposed: goods, and names written in the viewer's
  script; never the mark itself), into which languages, whether at reading time or on request, and the wording of
  the notice that the registry's own text is the official one.

## Founder ruling 21 Nov 2026: published information is shown in the user's language

"An agency or owner in Türkiye receives Meesam in Turkish with all information in the same language unless he
requested otherwise."

- Which fields: all the published information (goods and services, owner, agent, addresses, notes).
- Which languages: the user's own language selection (the language Meesam is shown in for that user), unless the
  user asks for another.
- When: by the user's selection, so a translation is made when a user in that language needs it (an alert sent to
  him, a mark he opens) and kept, so it is made once per mark and language.
- The registry's own wording is always kept and shown with the translation; a translation never replaces it in the
  data, in matching or in deadlines.
- Notice shown with a translation (ruled 21 Nov 2026): "Translated by Meesam for your convenience. The registry's own
  text is the official one." Arabic: "ترجمة من ميسم لتيسير القراءة. النص الرسمي هو نص مكتب التسجيل."
- Turkish as a Meesam language: left until the Founder evaluates how soon it is needed (21 Nov 2026).
- The mark's own wording is never translated (ruled 21 Nov 2026: "No need to translate the trademarks, they stay as
  they are").
- RULING NEEDED (asked 21 Nov 2026, not yet answered): whether a user may switch translations off.
- Depends on: the user's language being available in Meesam (English and Arabic today; Turkish and others are added
  as data, plan item after launch), and on the re-use register allowing "show" for the registry.
- Not in scope of this ruling: what an account enters itself stays as entered.

## 21 Nov 2026 — Reading a whole issue (plan item A1; migration 0067)

- Founder ruling: while testing, a whole issue is sent to the AI reader "at once" (results in minutes, full price);
  batch sending (half price, slower) is for later, when the reading runs nightly.
- The watch operations lead asks for a stored issue to be read in full (Operations Console, Reading). The worker
  finds the pages where entries begin from the file's own text (the registry's pattern, `fetch_spec.read.entry_start`),
  cuts the issue at those pages into parts of a few pages, sends each part to the reader, and stores every mark as
  `ai_extracted`: waiting for verification. A mark in that state reaches no account, no match and no alert.
- Where the registry prints an index before its entries (`fetch_spec.read.index = before_entries`; Qatar), the index
  is read too and compared: numbers in the index that were not read, numbers read that the index does not list,
  classes that differ, pages that could not be read.
- Spending: a run stops itself at a size ceiling (3,000,000 tokens by default), when the provider refuses the key or
  the account has no credit; the lead can stop it; at most six whole issues a day. A mark read again is brought up to
  date, never stored twice; a mark a person has verified is never changed by a reading.
- Checked against the two Qatar issues supplied by the Founder, with a stand-in reader: issue 351 (A) has 215 entries
  and 215 index rows; issue 352 (A) has 255 and 255. The real reader has not yet read a whole issue.
- Not yet built: the reviewer's queue (plan item A2), the picture of each mark cut out of the page (needed for the
  image comparison in A4), the opposition deadline on each published mark, layouts of registries other than Qatar.
- RULING NEEDED: when a whole issue is read again after some of its marks were verified, verified marks are kept as
  they are (the narrowest reading); whether a later reading may ever reopen a verified mark is not ruled.

## 21 Nov 2026 — First whole issue read on staging; the reviewer's queue (plan item A2; migration 0068)

- Staging, 21 Nov 2026: Qatar issue 352 (A) read in full with Sonnet 5.5 in 613 seconds: 59 parts, 255 marks stored,
  779,903 tokens sent and 173,481 received; the reading agreed with the registry's index (all 255 numbers, each in
  the class the index gives). The index comparison covers numbers and classes only; names and wording are checked by
  the reviewer.
- Reviewer's queue (Operations Console, Verify marks): a publication reviewer or the watch operations lead sees one
  mark at a time, what was read beside the gazette page, corrects what differs and confirms, or removes something
  that is not a mark (reason required). Only a confirmed mark is matched to trademarks. What the reader gave is kept
  beside each correction, so the reader's accuracy can be measured per registry; both actions are audited.
- The gazette page(s) of each mark are cut out of the issue by the worker and kept beside the issue in the
  publications bucket (`<issue key>.pages/p<from>-<to>.pdf`); a long entry is shown as its first two and last two pages.
- RULING NEEDED: (1) marks are verified one by one (the narrowest reading of "human verification stays on"); whether
  a reviewer may confirm several marks at once, for example all marks the reader was very sure of, is not ruled;
  (2) whether a verified mark may be reopened and corrected later, and by whom.

## 21 Nov 2026 — Compare and alert, first engine (plan item A4; migration 0069)

- Engine "text-1" compares wording only: spelling per script (words that only state the legal form stripped), sound
  (consonant skeleton per script) and Arabic against Latin by sound. The strongest counts in full; sound weighs 0.9,
  cross-script sound 0.85, "one wording contained in the other" 0.85. The class is a gate and a weight: same class 1,
  related class 0.75 (ruling R6), none = outside the classes (kept only at High, no alert). Bands: High 0.85, Medium
  0.70, floor 0.55. All of these are configuration (`watch.engine_config`, `watch.threshold`), not code.
- When: a mark is compared when a person verifies it; a trademark is compared with what is already published when it
  is added or its wording, classes, registries or payment state change (backfill); a registry is compared again when
  its re-use entry starts to allow showing.
- Alerts: one per account that holds the trademark and per registry, never merged or shared. The deadline is computed
  only from a verified opposition period in the registry profile; otherwise the account enters it before marking the
  alert reviewed. The account's own publication (same application number, or its own name as applicant) is not an
  alert. Account actions: reviewed, opposition recorded, dismissed with a reason, back to new; all audited.
- Re-use register: nothing is compared where "derive" is refused; an alert is raised only where "show" is allowed
  (the narrowest reading of the open point on enforcing the register's uses; consistent with the "Registry shows" note).
- E-mail: new alerts once per user of the account; reminders while an alert is still new, on the days given by the
  registry profile (`watch_alert_reminders_days`) or, where absent, the engine settings (10 and 3).
- Pages: Watch alerts (owner and agency), with the trademark beside the published mark, the reasons in plain
  descriptive words in both languages, and the measured likeness.
- Not in this engine: meaning and image comparison (they need the embeddings service and the picture of each mark cut
  out of the page), goods wording, the "other matches" and "outside your classes" lists on the trademark page, the
  Watch tab (scope per registry; today a trademark is watched in its own registry), the pending-issue banner, the
  retrospective report, translation of published information into the user's language, forwarding to the agency.
- RULING NEEDED: (1) the weights above are an engineering starting point; (2) no registry has a related-classes table
  yet, so today only the same class counts until a table is entered per registry; (3) how far back to compare where a
  registry's opposition period is unverified or unknown (90 days is configured); (4) the PRD says one alert with one
  shared status for a trademark under several accounts, while the rules say alerts are never shared between accounts:
  built per account, each with its own status; (5) whether an instructing office may act on an alert or only read it.

## 21 Nov 2026 — Watch tab and comparison summary (migration 0070)

- Trademark page, Watch tab: the registries the trademark is watched in (its own, plus any "watch-only" registry the
  holding account adds from those Meesam reads), with the alerts of that trademark. Adding a registry compares the
  trademark with what that registry has already published. The price of a watch-only registry is shown from the
  price list; nothing is charged in the pilot.
- "Watched" now means in the watch (paid, or free while the pilot is free), on the Watch tab and in the portfolio list.
- Operations Console, Verify marks: per issue, how many verified marks were compared, how many matches were kept, how
  many alerts were raised, and how many are held back by the re-use register. Counts only; no account is named.
- Deadlines: Qatar's own gazette uses its verified 60-day period. Qatar's Madrid gazette is marked "date basis
  unconfirmed", so its alerts carry no computed deadline (ruling R7 read as applying to the Madrid gazette, the open
  question of migration 0049). RULING NEEDED: confirm this reading, or hold every Qatar deadline.

## 21 Nov 2026 — Two-step sign-in secrets sealed under their own key (ruling R13; migration 0071)

- The web service encrypts each authenticator secret before storing it (AES-256-GCM) under `TWO_FACTOR_KEY`, a
  configuration value of the web service only, at least 32 characters, apart from the database and from `AUTH_SECRET`.
  A copy of the database alone no longer gives the means to produce sign-in codes.
- Secrets stored before the key existed stay usable and are sealed the next time their owner signs in with a code.
- While `TWO_FACTOR_KEY` is not set, secrets are stored unsealed as before (staging keeps working). It must be set on
  production before launch. The key is set once and never changed: changing or losing it locks every authenticator
  out until each user sets one up again (e-mail codes still work for accounts that use them).

## 21 Nov 2026 — Sign-in limits review (plan item A7; migration 0072)

- Already in place: 8 failed sign-ins per e-mail address in 15 minutes; 6 tries per two-step challenge; password
  rules; the same answer whether or not an address has an account.
- Found and closed: no limit per network address (now 40 failed sign-ins in 15 minutes from one address, across all
  e-mail addresses); no limit on "forgot password" and "send the link again" (now 3 e-mails an hour to one address
  and 10 an hour from one network address; the page answers in the same words either way); no limit on "create
  account" (now 6 an hour from one network address).
- Still open: a rate-limit rule at Cloudflare in front of the site (a second line, set in Cloudflare, not in code),
  and error monitoring (RULING NEEDED: an outside service such as Sentry, which receives error details, or a page
  inside Meesam System Admin).

## 21 Nov 2026 — Publications under review shown on the Watch alerts page (PRD Section 8.5; migration 0073)

- An account sees, for the registries it watches, each publication that is received but not yet read, or read but
  not fully verified: registry, issue, date and counts only. No mark is shown before a person has verified it.

## 22 Nov 2026 — Founder's first pass through the reviewer's queue; cost of one Qatar issue (migration 0074)

- Cost measured in the Claude Console: USD 3.72 in all for 844,377 tokens sent and 203,171 received, of which the
  whole reading of Qatar 352 (A) was 779,903 and 173,481: about USD 3.50 for one issue of 255 marks with the goods
  shortened to 200 characters.
- Founder: "Goods or services can not be corrected and the list shortened"; "Arrange the above spaces to manage the
  whole list". Done: the reader now gives the goods in full (up to 3,000 characters per mark; a longer list ends
  with " …"); the reviewer corrects the goods and the applicant's address; the short fields share rows so the list
  has room. Issues read before this keep their shortened lists until read again.
- Founder: a Latin code inside an Arabic address was read reversed (page shows "JP12AL", read as "AL12JP"). The
  reader is now told to copy such codes as printed on the page and not from the file's hidden text layer. To be
  watched on the next reading; the address is correctable in the queue either way.
- A reply cut at the length limit no longer passes as read: the part is asked again with the goods shortened.
- Expected effect on cost: full goods lists mean more text received, so one Qatar issue is expected to cost about
  USD 6 to 8 instead of 3.50 (an estimate until the next reading shows the figure).

## 22 Nov 2026 — Reading some pages of an issue (migration 0075)

- Founder: issue 352 (A) keeps its 255 marks as read (shortened goods); the changes to the reviewer's queue are
  verified and working; the watch is to be tested with real cases of the brand "oro selekt" (one publication in the
  UAE, two in Türkiye).
- For that, the lead can read only a range of PDF pages of a stored issue. The marks on those pages are stored
  waiting for verification like any others. Where a registry's layout is not entered (UAE, Türkiye today), up to 12
  pages can be read at a time. A reading of some pages is not compared with the registry's index.

## 22 Nov 2026 — Fault found and fixed before the watch test (migration 0076)

- Price List v1.0 takes effect on 2 Dec 2026. Until then no list is "in effect" by date, and the function that
  decides whether a trademark is watched (migration 0069) did not fall back to the newest list as the pricing engine
  does. Effect: before 2 Dec an unpaid trademark was not watched, so no alert would have been raised for it, although
  the pilot is free. Fixed: one function gives the list in force to both; trademarks skipped for this reason are
  queued for comparing.

## 22 Nov 2026 — Pricing, Help and Feedback pages (plan item A6; rulings R10 and R11; migration 0077)

- Public Pricing page (`/pricing`): list price and introductory price by years left, with the UAE VAT-inclusive
  figure, the filing fee for a new mark, the flat price per additional or watch-only registry, the price per class
  added. Every figure is read from the price list in force; none is written in the page. Stated as open, in plain
  words: the renewal price and the end of the introductory offer. While the pilot is free the page says so.
- Help page (`/help`): eleven short questions and answers in both languages, written from the rules in force
  (what Meesam is and is not, what one fee covers, how deadlines are computed, how the watch works and what it can
  miss, data, languages, support for technical and payment matters only). The wording is the builder's and awaits
  the Founder's reading; it is not in the Home Page Content document.
- Feedback (`/feedback`, signed-in users): a form stored with the account and user of the session, at most ten an
  hour per account; read in Meesam System Admin, Feedback. It is not a support channel.
- Footer on every page: Help, Feedback, Contact (info@meesam.ae). Home page Block 7 now links to the prices.
- Still open for these pages: pilot terms (P1–P8), the list's effective date, the introductory offer's end date.

## 22 Nov 2026 — Collection by hand takes the bulletin's PDF from inside the registry's archive

- Found in the Founder's UAE watch test: the UAE bulletin is published as a .rar holding several PDFs ("Publication
  of accepted marks", renewals, transfers and others). The Founder had the unpacked PDFs, not the archive, and the
  inbox refused the PDF as "not what this registry publishes".
- Now, for a source switched to "collected by hand" whose registry publishes an archive, the watch operations lead
  may add the bulletin's PDF taken out of that archive. It is checked as a PDF, stored once and recorded as a PDF.
  Same source, same role, same audience as the ruling of 19 Nov 2026; only the form of the file differs.
- RULING NEEDED: confirm this reading of the temporary exception (rule 7), or require the registry's archive itself.

## 22 Nov 2026 — The watch after the first real case (Founder rulings; migrations 0078 and 0079)

- Real case: "ORO LABS", class 32, UAE bulletin 350 of 15 Sept 2026, against the Founder's "oro selekt", class 35.
  Under the first engine it scored 51% and was not kept, and class 32 was outside class 35.
- Founder rulings (they replace the class gate and the three bands of MSM-PRD-02 Sections 6 and 7, and ruling R6;
  the PRD document is to be updated to match):
  1. A shared whole word counts: 80% when it is the first word of both marks, 70% otherwise.
  2. Small words are skipped when words are compared ("the", "a", "an", "and", "of", "la", "le", "les", "el", "los",
     "las", "il", "lo", "de", "du", "di", "der", "die", "das"; Arabic "و" and the attached "ال").
  3. "Let's keep the classes out of the watch, the watch mentions the classes and the agency or the owner decide":
     the class is information on the alert (same class or different classes), never a gate or a weight. Same-class
     alerts are listed first and can be filtered. Related-class tables are no longer needed.
  4. Four bands with names and colours: Very high 90–100, High 80–89, Medium 60–79, Low 40–59; under 40 is not kept.
     Very high, High and Medium raise an alert and an e-mail; Low is listed on the trademark's Watch tab only, the
     closest 20 per issue, same class first.
  5. "The watch system will be modified based on the agencies' feedback later": every figure is a setting.
- With these rules: "ORO LABS" 80% (High), the Turkish "oro" 85% (High), both against "oro selekt".
- Known effect, told to the Founder: Medium (60–79) includes names two letters apart from a six-letter name
  (for example "SEESAW" against "MEESAM", 67%), and each one sends an e-mail. To be watched in the pilot.
- Collection by hand: the Turkish bulletin 495 is 576 MB (3,758 pages), above the 120 MB limit of the inbox form.
  For the staging test an extract of six pages was cut on the Founder's computer. Large issues need the downloader
  or a larger upload path; not built.

## 22 Nov 2026 — Translation, large files, self-refreshing pages (migration 0080)

- Founder, testing the Turkish bulletin: "No translation done, at least to English". Built: a translation of the
  applicant, address, agent, goods and picture description is made by the AI reader (Haiku 5.5 by default,
  `AI_TRANSLATE_MODEL`) and kept beside the published mark per language. In the reviewer's queue a button asks for
  it in the page's language; when an alert is raised it is made automatically in the languages of the account's
  users and shown under the registry's text with the ruled notice. The mark's wording is never sent or translated.
- "Why every time I have to refresh the page?": the Reading pages refresh themselves while a reading runs, and the
  reviewer's page while a translation is being made.
- "It's taking longer than supposed": the six Turkish pages held 20 marks with very long goods lists; the first
  reply was cut at the length limit and the part was asked again with the goods shortened (two requests, 164 s).
  The length limit of a reading part is raised from 16,000 to 28,000 tokens.
- Large files: the 576 MB Turkish bulletin stopped the web service (error 502). The inbox now refuses a file above
  120 MB before reading it, with a plain message. RULING NEEDED / planned work for large registries: (1) such files
  must come by the automatic downloader, straight into storage; (2) a Turkish bulletin has about 3,750 pages and
  roughly 11,000 marks: reading it with AI would cost in the order of hundreds of US dollars per issue, so
  registries that print coded, regular entries (Türkiye uses the INID codes (210), (511), (540), (731)) should be
  read by rules from the file's own text, with AI only for the mark's picture and unclear entries.

## 22 Nov 2026 — Reading by printed codes (Türkiye), why no alert showed, translation under the fields (migration 0081)

- Founder ruling: "For the reading of the Turkish bulletin, I agree" (read large registries by rules, not by AI).
  Built: `apps/worker/src/watch/codes.ts` reads a bulletin from the file's own text, word by word with each word's
  place on the page (`pdftotext -bbox`): an entry runs from its (210) line to the next; (220) date, (731) applicant
  (customer number, name, country, address; several applicants), "Vekil:" agent, (540) wording, (531) figure
  classes, (511) classes, (510) goods, "Çıkarılan Mal/Hizmetler:" (goods taken out, kept under that label). The
  contents page gives the sections; those titled "… İlan Edildiği Bölüm" are read. All of this is data on the source.
- Checked on the Founder's computer against bulletin 495 (576 MB, 3,756 pages): 8,405 entries in about 33 seconds;
  national 8,052, Madrid 294, re-examination board 46 and 13; in each section the numbers read are exactly the
  numbers in the office's own list; every entry has its number, applicant, classes and goods; 203 have more than
  one applicant; 135 are figure only ("şekil"), plus sound, motion and three-dimensional marks. No AI, no cost.
- The marks still wait for a person (rule 7). RULING NEEDED: whether a mark read by rules, complete and present in
  the office's own list, needs a person at all (8,405 marks per issue cannot be confirmed one by one).
- A mark's gazette page is cut out when a reviewer opens it (and for the next 25 marks), not for all 8,405 at once.
- Not built: the picture of the mark is not cut out yet; getting a file above 120 MB into storage needs the
  downloader (Türkiye's is configured, off until re-use is confirmed; its size limit is 1.5 GB) or a larger upload path.
- "I'm waiting for the alerts": no alert was raised because (UAE) "Show" is not Yes in the re-use register, so the
  match was held back, and (Türkiye) no trademark watches Türkiye. The console did not say so: the count of held
  matches missed a match whose "own publication" test was left unknown (an account name in one script only). Fixed;
  the Verify marks page now shows watched trademarks per registry, held and low matches, and "Compare again" (lead),
  which compares an issue whatever its date (a trademark added to a registry later is otherwise compared only with
  publications inside the opposition period).
- Translation (Founder: why separate and by request; Arabic not accurate): it is now asked for when a mark is opened
  (and for the next two), and shown in its own box under each field; it arrives without reloading the page. Rules,
  second version: goods are translated; a name or address is left as printed (given in Latin letters only where it
  is printed in another script and the reader's language uses Latin letters). RULING NEEDED: whether names should
  also be given in Arabic letters for Arabic readers.
- Language switch: it went to the area's first page; it now stays on the same page and item (all three areas).

## 22 Nov 2026 — First full run on staging; rulings after the watch test (migration 0082)

- Watch test passed on staging: "ORO LABS" (UAE 350) 80% High and the Turkish "oro" (495) 85% High against "oro selekt",
  in the app and by e-mail, one alert per account that holds the trademark. Türkiye had to be added on the trademark's
  Watch tab and the issues compared again.
- Türkiye's bulletin 504 read by rules on staging: 2,966 pages, 6,691 marks, 131 seconds, no AI, equal to the office's list.
- Founder rulings: (1) marks read by rules need no person ("preferably NO"): complete and listed marks are accepted,
  incomplete ones wait; a setting per source. (2) Names are not given in Arabic letters for Arabic readers. (3) Alerts are
  raised also when the opposition period has ended; the owner decides. A trademark added to a registry later is compared
  with the last 365 days of that registry's publications (setting `backfill_days`).
- Fixed from his test: the alert e-mail said "(-38 days left)" (now "the period has ended"); the alert showed the
  trademark's UAE number under "TR" (now its own registry, with "watched in TR"); pages that refresh themselves pulled the
  reader back after he left them (now only the page's data is read again, and only while he is on it); the issues table
  scrolled sideways.
- Reported by him, not reproduced: a wrong password led to the six-digit step. The sign-in route refuses a wrong password
  before the second step; a second step left open by an earlier correct attempt is now dropped on a failed attempt.

## 22 Nov 2026 — Alerts of bulletin 504 analysed; the e-mail names the marks; weak matches are Low (migration 0083)

- Bulletin 504 (6,691 marks) raised three alerts for "oro selekt": "oro vicenza jewellery" and "oro isso" (80%, High, same
  class 35) and "er pelet" (60%, Medium, no shared word, shown without a reason).
- Founder rulings: (1) the alert e-mail lists each mark: wording, registry, likeness, band, same or different class;
  (2) "a sound-only match below 80% becomes Low".
- Correction to what the Founder was told: "er pelet" scored 60% on spelling (four letters apart in ten), not on sound.
  The ruled rule is applied to both: sound alone alerts from 80%, spelling alone from 70%; under that the match is capped
  at 59% (Low: listed, no alert, no e-mail). Ruled 22 Nov 2026 ("Agree on the 70%"): 70% for spelling alone. The Founder also allowed the build to be moved to production once his Railway steps are done.
- A match always carries its reason. An alert nobody acted on whose match is now Low is withdrawn.
- Founder ruling 22 Nov 2026: "d'oro" is read as "oro". Checked: Meesam already did this (an apostrophe separates words
  when a name is normalised), so "argos d'oro olive" scores 70% (Medium) against "oro selekt"; the Founder had been told
  it was not matched, which was wrong. Nothing to build; a test now holds the behaviour.

## 23 Nov 2026 — Sign-up closed in production until launch; the build moves to `main`

- Founder ruling 23 Nov 2026 ("Keep sign-up closed until we get ready"): production does not take new accounts before
  launch. A configuration value on the web service, `SIGNUP`: `open` lets anyone register; unset or anything else shows
  "Meesam opens soon" in place of the sign-up pages and the register route stores nothing. Closed is the default, so a
  new environment never opens by oversight. Signing in, password reset, staff logins and invitations into an existing
  account are not affected. Staging needs `SIGNUP=open`; production gets it on the day the Founder opens.
- The production Railway services (web-prod, worker-prod: branch `main`, Wait for CI, pre-deploy migrations) were set
  up by the Founder and their variable names checked; `develop` is moved to `main` with this change.

## 23 Nov 2026 — Production is up (meesam.ae), sign-up closed

- `main` carries the build; web-prod and worker-prod deployed, migrations applied on the production database, the
  first System Administrator signed in, e-mail delivered, and the first second copy made and restored
  (183 tables) in the production backup bucket.
- Lessons from the set-up, kept so they are not met twice:
  - Several production variables had been filled with a description of the value instead of the value. Every
    link-type or key-type variable is now checked by `/api/health/ready` (database and link settings; names and an
    error code only, never a value), and Forgot password and the first-administrator step write what they did to
    the log (never the address).
  - A reference to another service's variable (`${{Postgres.DATABASE_URL}}`, `${{<bucket>.ENDPOINT}}`) resolves
    only when set on the service itself; inside a shared variable it comes out empty. The database links and the
    eight `VAULT_…` / `PUBLICATIONS_…` values are therefore set on web-prod and worker-prod directly, as on staging.
  - The e-mail provider's free plan (100 a month) was used up by staging; the account is now on a paid plan.
  - A first administrator whose invitation e-mail failed gets it again from Forgot password.
- Open: web-prod still connects to Postgres directly; it moves to PgBouncer (`${{PgBouncer.DATABASE_POOL_URL}}`,
  on the service) before launch. `AUTH_SECRET` is not read by the code today.

## 23 Nov 2026 — Two-step sign-in: a code to scan, sign-in after an invitation, and the question put once

Founder rulings 23 Nov 2026:
- **A QR code** on the authenticator set-up (Account → Two-step sign-in). Meesam draws it itself (`apps/web/lib/qr.ts`,
  no outside service or library: the set-up key leaves Meesam for no one). The key to type stays beneath it, and a
  small link for a person setting up on the same phone.
- **After an invitation, everyone signs in.** Setting a password from an invitation no longer opens a session; the
  person goes to the log-in page, so a second step that applies to them is asked from the first entry.
- **Asked after signing in, with "Don't ask me again"** (migrations 0084, 0085; second ruling of the day): every
  login, existing or new, without an authenticator app is asked at each sign-in whether to use two-step sign-in and
  how — a code by e-mail, an authenticator app, or (customers only) not now. Ticking "Don't ask me again" ends the
  question for that login; the choice stays changeable under Account. Staff are asked only which way, since their
  second step is always on. "Not now" changes nothing for the login.
- **App or e-mail, never both** (Founder, 23 Nov 2026): a login with an authenticator app is asked for the app's
  code and no e-mail is sent; the e-mail code goes only to a login without the app. The on-request button
  "Send me a code by e-mail instead" (lost or flat phone) is kept, to be reviewed during the first period of the pilot.
- **The name of the authenticator entry is a setting** (`TWO_FACTOR_ISSUER` on the web service; Founder ruling
  24 Nov 2026): production keeps "Meesam" (unset), staging sets "Meesam Staging", so the two entries for one
  address are told apart in the app.

## 24 Nov 2026 — System check for the System Administrator

- `/api/admin/check` (System Administrators only; others get "not found"): one line each for the database, the
  documents and publications buckets (a small file written, read back and removed), the e-mail and AI providers
  (is the key accepted; nothing sent, nothing paid), and whether the sender address, the two-step key and the
  first-administrator list are set. "ok" or a short reason; never a value. Built after the production set-up of
  23 Nov, where several settings held a description instead of a value.
- web-prod now connects through PgBouncer (`${{PgBouncer.DATABASE_POOL_URL}}`, set on the service), confirmed by
  `/api/health/ready`.

## 24 Nov 2026 — An owner invites an agency; the certificate reader made robust

- **An owner invites an agency by e-mail** (Founder ruling 24 Nov 2026; migration 0086, the mirror of the agency's
  invitation of an owner, 0026). Owner → Agencies → "Invite your agency": an agency office already on Meesam receives
  the appointment request; an unknown address receives a link to open an agency account, and the request reaches the
  office when it is verified. The owner then names the trademarks on the appointment.
  `RULING NEEDED: may an invited address open an account while sign-up is closed (SIGNUP)? Built: no — the invited agent sees "Meesam opens soon" until sign-up opens. The Founder will not send invitations before then.`
- **Certificate reader:** on production the reader's answer for a certificate could not be parsed ("Expected ',' or
  '}' … in JSON"): the answer was JSON written as text, and a quoted passage broke it. The answer is now asked for as
  the input of a tool, which the provider returns as a ready object; the text form stays as a fallback, and the
  failure message says why the reader stopped.
- Reading page: "Marks stored, waiting for verification" now reads "Marks stored" (marks read by rules do not wait).

## 24 Nov 2026 — The UAE bulletin is read by rules (plan item D2)

- **Examined:** bulletin 353 of 3 Nov 2026, an archive of eleven files, all made with a word processor with the
  text inside. Accepted marks (1,428 pages) and six kinds of change are printed on one two-column Arabic form with
  fixed labels; Madrid designations on an English form; registrations and renewals as tables. No list of the
  accepted numbers is printed, so there is nothing to check a reading against as there is for Türkiye.
- **Built (migration 0087, worker `labels.ts`, `read-labels.ts`, `arabic-order.ts`):** a second way of reading by
  rules, "labels", beside Türkiye's "codes". Every title, label, column place and table column is data on the
  source (`fetch_spec.read.forms`). Each file of the archive is told by the title on its first page.
- **Arabic letter order:** the file's text gives the joined letters "لا" the wrong way round after a word is
  turned to reading order. The worker reads a prepared copy in which this is put right (qpdf, already in the
  service); pages shown to a reviewer are still cut from the office's own file. Checked letter by letter against
  an independent reading on 123 pages: all identical.
- **Result on issue 353, read in under a minute:** 1,204 accepted marks, all complete, all numbers different;
  265 Madrid designations; 526 changes, licences and transfers; 978 registrations; 2,186 renewals.
- **Founder rulings 24 Nov 2026:** (C) a person verifies every UAE mark to begin with; the share found wrong is
  reported, and the Founder then decides whether complete marks skip the person (the setting `accept: complete`
  is ready, not switched on). (Scope 2) all parts are read now; the parts that publish no application are stored
  with their source in `watch.published_notice` and shown nowhere until their use is ruled.
- **Found:** a Madrid notice prints no wording, only the picture, so Madrid marks are stored but the word
  comparison has nothing to compare for them.
- `RULING NEEDED:` what Meesam does with the stored notices (who is told, how; whether a change of the mark or of
  the goods raises a watch alert).
- **Founder ruling 24 Nov 2026:** a Madrid mark keeps the prefix as part of its number ("IR <number>"), so it is
  never taken for a national application of the same number.
- `RULING NEEDED:` where the wording of a Madrid mark comes from (reading the picture, or another source by its
  international registration number).
- **An older issue checked the same day (bulletin 335, migration 0088):** accepted marks 2,104 pages, 1,747 marks,
  one incomplete; registrations read as they are. Two differences found and entered as settings: the Madrid form
  opened with another department name, and the issue carries a cancellations part. Issues 328 to 334 and 336 to
  352 are not checked; a part whose title no form knows is left unread and named in the worker's log.

## 24 Nov 2026 — Comparing marks as pictures: first step (the pictures are cut out)

- **Founder, 24 Nov 2026:** picture comparison is built now, the launch of 2 December is moved if it has to be;
  the monthly cost of the picture service must be known before the prices are made final. Order: (1) cut the
  picture of each mark out of the bulletin, (2) switch on the picture service, then compare and show.
- **Built (migration 0089, worker job `watch.mark_pictures`):** after a reading by labels the picture of each mark
  is taken out of the file as the office put it there and kept in the publications bucket beside the issue
  (`<issue>.marks/<part>-p<page>.png`); its key is noted on the mark. Which image is the mark comes from the
  source's settings (`fetch_spec.read.picture`). Bulletin 353: all 1,469 marks have a picture; 335: 1,743 of 1,747.
- The reviewer's queue now goes through the parts of an archive one after another (accepted marks, then Madrid),
  and names the file under the page shown.
- **Open before step 2:** the licence review of the picture models (Data Architecture 14.20) is not closed;
  `RULING NEEDED:` which models may be used commercially (DINOv3 is under its maker's own licence and its files
  are released only to an account that accepted it; SigLIP 2 is under Apache 2.0).
- Not yet: pictures for bulletins read by codes (Türkiye) and for the customers' own marks' images.

## 25 Nov 2026 — Comparing marks as pictures: second step (the picture service, SigLIP 2 alone)

- **Founder ruling 25 Nov 2026 ("A"):** the picture service starts with SigLIP 2 alone (Apache 2.0). DINOv3 is
  added when its licence is reviewed and accepted; until then the service refuses a request for it.
- **Built:** `apps/embeddings` loads `google/siglip2-base-patch16-224` (its files are put into the image at build;
  the running service fetches nothing), prepares every picture the same way (on white, padded to a square) and
  returns a vector of 768 numbers with the engine's full name and a 64-bit hash for exact copies. The worker job
  `watch.mark_embed` (after `watch.mark_pictures`) sends each mark's picture and keeps the vector (migration 0090).
  Without `EMBEDDINGS_URL` on the worker nothing is made and nothing fails.
- CI now runs the service with its real model (a word, the same word in another colour, a device, a text).
- **Railway:** a new service `embeddings` per environment, private network only (no public address).
  Memory and cost are to be measured on staging before the prices are made final.
- **DINOv3 licence, as read on 25 Nov 2026:** Meta's own "DINOv3 License": royalty-free use including commercial;
  conditions include showing "Built with DINOv3" where the materials are distributed, trade-control and
  prohibited-use clauses, an indemnity, California law, and Meta may change the terms. The files are released
  on Hugging Face to an account that filled in a form (name, date of birth, country, affiliation) and accepted.
  `RULING NEEDED:` accept the licence (after legal review) and which entity's account asks for the files.
- `RULING NEEDED:` how a picture score becomes a band and how it stands beside the word score (third step).
- The "Find a number" box on Verify marks now tells "already verified" from "not in this issue".

## 25 Nov 2026 — DINOv3 accepted and added to the picture service

- **Founder, 25 Nov 2026:** Meta's DINOv3 License is accepted. Access was asked from the company's Hugging Face
  account and granted the same day; one approval covers the 13 models of the DINOv3 group, the ViT-B/16 of our
  plan among them (`facebook/dinov3-vitb16-pretrain-lvd1689m`, 86 million parameters).
- **Built:** the picture service loads DINOv3 beside SigLIP 2 where its files are in the image. The files are
  fetched at build only where the service's `HF_TOKEN` variable is set (Railway, sealed; never in the repository);
  without it the service runs with SigLIP 2 alone and refuses a request for DINOv3. The worker keeps both vectors
  (migration 0091). CI tests DINOv3 where the repository holds the secret `HF_TOKEN`.
- **Licence condition noted:** "Built with DINOv3" is to be shown where the model is distributed.
  `RULING NEEDED:` where Meesam shows this line (the legal texts in the product are still to come).
- **Lesson, 25 Nov 2026:** the first build wrote the access key into a command, and Railway printed the command,
  key included, in the build log. The key was replaced the same day. The build now reads the key from the
  environment inside a script, in a stage of its own that is not part of the final image. A secret is never
  written in a Dockerfile command.

## 25 Nov 2026 — Picture fingerprints proven on staging; the look-alikes page

- **Proven on staging (bulletin 354):** read by rules in 30 seconds (1,247 marks, 1,483 notices); 1,231 pictures cut
  out, none missing; 1,247 marks fingerprinted by both models in about 13 minutes, none unopened.
- **Measured cost of the picture service:** 1.5 GB of memory with both models loaded (about USD 15 a month for
  each environment at Railway's rate), and about 2 processors for 13 minutes for a bulletin (one to two US cents).
  A fixed cost, not one that grows with marks or customers. To be looked at again after a week.
- **Built (migration 0092, Operations Console → Pictures):** for any mark of an issue, the ten marks of the same
  issue that each model finds nearest, with both models' figures. For judging the fingerprints on real marks
  before the Founder rules how a picture score becomes a band. Nothing there raises an alert.
- Still to come before pictures reach an alert: fingerprints of the customers' own mark pictures; the rulings on
  bands and on how the picture score stands beside the word score; showing it on the alert and the Watch tab.
- **Compare two pictures (25 Nov 2026):** on the same page staff can give two pictures and see each model's figure,
  for trying real cases (first one: a Saudi device mark and a later mark using a like frame). The pictures are not
  kept. The web service needs `EMBEDDINGS_URL` for this.

## 25 Nov 2026 — First real case tried on the picture models

- **The case (from an agent):** Saudi registration 1437014340 (a device: a cloud-edged frame with rays on maroon, no
  words, class 30) and the later Saudi mark SA 1443021824 (a like frame in gold with a factory name).
- **Figures (SigLIP 2 / DINOv3), the earlier mark against:** the later mark 69.0 / 49.0; a stock picture of the same
  idea (cloud frame, rays, pink) 77.3 / 47.7; two plain cloud logos 57.9 / 26.7 and 58.2 / 14.2; unrelated
  pictures 47.7 / -0.5 and 37.9 / 6.5.
- **Read:** both models put the real case above everything unrelated; DINOv3 separates more widely; neither tells a
  copied drawing from another drawing of the same idea, which for a watch is acceptable: a person decides.
- **Founder, 25 Nov 2026:** an alert is wanted at about that closeness (the stock picture too); the lines are to
  be improved over time. `RULING NEEDED:` the lines themselves, per model, and how the picture figure becomes one of
  the four bands. Built for that (migration 0093): on Pictures, the spread of nearest-picture figures in an issue.

## 25 Nov 2026 — A line cannot be read from pairs inside one bulletin

- **Measured on UAE bulletin 354 (staging, the spread table):** almost every mark has a very near neighbour in the
  same bulletin. By SigLIP 2, 99% of marks have another picture at 60 or nearer, 86% at 70, 32% at 80, 11% at 90.
  By DINOv3, 94% at 50 or nearer, 86% at 60, 67% at 70, 47% at 80, 23% at 90. Likely reasons (not yet checked mark
  by mark): most pictures are plain words on white, which the models see as alike, and one applicant often files
  several forms of one mark in the same bulletin.
- **What it means:** the figures of the first real case (69.0 / 49.0) cannot be used as a line between the marks of
  a bulletin; the table answers "does a bulletin contain near pairs", not "how many pictures of a bulletin come
  near one customer's mark", which is what the watch asks.
- **Built (migration 0094, Pictures page of an issue, "One picture against this issue"):** staff give one picture;
  the page shows the ten nearest pictures of the issue by each model and how many pictures stand at each step of
  ten. The picture and its fingerprints are not kept. The same picture printed for several classes counts once.
- `RULING NEEDED:` the picture lines per model, after this tool has been run with the real case and with ten to
  twenty known pairs; and whether word-only pictures are compared as pictures at all or left to the word score.

## 26 Nov 2026 — Lettered marks, and the Founder's direction on kinds of mark

- **Two more tries on bulletin 354:** a word-only mark and a lettered logo come near hundreds of pictures by DINOv3
  (308 and 259 pictures at 40 or nearer; 8 and 30 at 60 or nearer); the picture-only mark of the real case came
  near none above 30. One fixed line cannot serve every kind of mark. Measured against each mark's own usual
  level, the real case stands out by about 6 to 7 spreads, the nearest pictures of the two lettered marks by
  under 3 (estimates from the ten-point bands).
- **Founder's direction (26 Nov 2026, to be confirmed as a ruling):** Meesam compares by kind of mark: word mark;
  picture mark or device; word mark with a device; picture with wording inside or linked to it.
- **Founder, 26 Nov 2026:** a note states that the trademarks belong to their registered owners. Added on the
  Operations Console Pictures pages (`ops.pictures.ownership`). `RULING NEEDED:` the wording, and where else it is
  shown (alerts, the Watch tab, the public site, the legal texts).
- Older publications are brought by the fetchers (rule 7), source by source and within each registry's re-use
  terms; no upload by a person.

## 26 Nov 2026 — Founder directions on pictures, kinds of mark and the ownership note

- **Ruling (Founder, 26 Nov 2026):** the note "Trademarks shown in Meesam belong to their registered owners" is on
  every page of Meesam that can show a trademark. Built as one line in every page footer (`footer.trademarks`):
  the public home page, the sign-in pages, the account area, the Operations Console and System Admin. It replaces
  the Pictures-only note of the same day. **Discrepancy to settle:** "Home Page Content" Block 9 does not carry
  this line yet; the document should be amended. `RULING NEEDED:` whether the alert e-mails and the legal texts
  carry it too.
- **Direction:** Meesam keeps learning further methods of comparison; the goal is a model trained on Meesam's own
  data, its cost to be estimated and managed. Not a change to the ruled architecture until a costed plan is ruled.
- **Kinds of mark:** the Founder's four kinds are his own wording; the standard list is the kind of mark of WIPO
  ST.96 (word, figurative, combined, and the non-traditional kinds). `RULING NEEDED:` adopt the standard names,
  with the Founder's "word with device" and "picture with wording" kept as two forms of "combined".
- **Publications from sites closed to the fetcher:** received by e-mail outside Meesam and added by the watch
  operations lead in the console for a source switched to "collected by hand": this is the exception of rule 7
  as ruled 19 Nov 2026, not a widening. An intake that reads the mailbox by itself would be new and needs a ruling.
- **Built:** the exact "stands out" figures on "One picture against this issue" (migration 0095).

## 26 Nov 2026 — Ownership note in e-mails; kinds of mark; publications by e-mail (trial); stand-out on lettered marks

- **Ruling (Founder, 26 Nov 2026):** the ownership note is also in the alert e-mails (built) and in the legal
  texts. The legal texts are generated from the documents of record (`docs/03-legal`), so the sentence is added
  by amending the document and regenerating, not in code. Proposed for the Terms of Use, Section 11.2: "Trademarks
  shown in Meesam, including those in registry publications and in alerts, belong to their registered owners."
  `RULING NEEDED:` the wording, and the new version of the Terms of Use.
- **Ruling (Founder, 26 Nov 2026):** the Founder's four kinds of mark are kept (word mark; picture mark or device;
  word mark with a device; picture with wording inside or linked to it) and linked to the standard kind of mark
  (WIPO ST.96) when a user enters the certificate details or when Meesam reads the mark; Vienna Classification
  codes are kept where a publication or certificate prints them. Not built yet.
- **Trial on staging (Founder, 26 Nov 2026; he rules after trying it):** publications received by e-mail
  (migration 0096; `/api/inbound/publications`; Publications inbox, "Received by e-mail"). A file waits until the
  watch operations lead adds it to a source collected by hand, through the same checks as a file added by hand,
  or discards it. Off wherever `INBOUND_MAIL_KEY` is unset; must stay unset on production until ruled. The
  provider's inbound limit is 35 MB for all attachments of a message, so the UAE archive (45 MB) cannot arrive
  this way and is added in the console as now.
- **Measured (exact, bulletin 354):** OnePlus logo by DINOv3: usual level 30.6, spread 16.1; Soup & Salad: 34.0
  and 11.6. For OnePlus even an identical picture (100) stands out by only 4.3 spreads, so the "4 to 5 spreads"
  line suggested on 26 Nov does not work for lettered marks. To try next: the usual level measured against
  pictures of the same kind only, and a rank measure (among the nearest few and clear of the rest).
- **Direction:** a cost report is given whenever real cost data exists (training a model included).

## 26 Nov 2026 — Terms of Use v0.2 (draft) published to the legal pages

- **Founder, 26 Nov 2026 ("legal wording agreed", "publish v0.2"):** Terms of Use, Section 11.2 gains "Trademarks
  shown in Meesam, including those in registry publications and in alerts, belong to their registered owners."
  The document of record is `docs/03-legal/MSM — Terms of Use v0.2 (draft, 2026-11-26).pdf`; v0.1 is kept beside
  it as history. The legal pages were regenerated; `infra/tools/legal2md.py` now reads the newest version of each
  document, and the version recorded with an acceptance is that of the newest document (`v0.2-draft-2026-11-26`).
  Still a draft awaiting the lawyer's review. `RULING NEEDED:` whether people who accepted v0.1 are asked to
  accept again when a new version is released on production.
- Publications by e-mail proven on staging the same day: a bulletin sent to the publications address was held,
  and added by the lead to Egypt (switched to collected by hand). The mail provider's inbound feature needed its
  Pro plan (the Founder upgraded; the monthly price is to be added to the cost picture).

## 26 Nov 2026 — Kinds of mark, first piece (published UAE marks, by rules)

- **Built (migrations 0097, 0098):** the Founder's four kinds as data (`core.mark_kind`), each linked to the
  standard kind; the kind of a published mark worked out by rules from the registry's own wording and description
  (the UAE form's "وصف العلامة"), with the word lists as data on the source (`fetch_spec.read.kind`); shown on the
  Pictures page with counts per kind and a way to open marks of one kind; "One picture against this issue" can
  measure a picture against marks of its own kind only.
- **On bulletin 353 (1,204 accepted marks, local run):** word 613, word with device 383, picture with wording 178,
  device 11, no kind 19 (no description printed). From reading samples of the descriptions, roughly one in four
  looks wrong (a drawing described in words the lists do not hold; "inside" taken too broadly). The pictures
  themselves were not looked at. The rules are a first attempt for the Founder to judge.
- `RULING NEEDED:` what separates "word mark with a device" from "picture with wording inside or linked to it"
  (the rule used: the description says the lettering is inside or within the drawing).
- **Not built yet:** the kind on customers' own marks at entry (they hold the standard three today,
  `core.mark_type`); Vienna codes; a check of the kind against the picture itself.

## 26 Nov 2026 — Egypt: the gazette examined (issue 1035, the part "publication of accepted marks")

- **The file** (received by e-mail, 434 pages, 11.8 MB): made with a word processor, the text inside; one mark to
  a page (426 marks; 8 pages continue a long list of goods), each page with one picture of the mark over the
  office's watermark. Printed per mark: application number (seven digits), filing date, applicant, address,
  class numbers, goods by class, and conditions on about a third. **No wording of the mark is printed, no agent
  and no description**: the mark is the picture only.
- **Readable by rules:** yes. The preparation and the line reading built for the UAE give clean lines on this file
  without change (tried on the whole file). Still to build: the form's settings for Egypt, a rule for the class
  line and the goods that stand around the "فئات العلامة" label, the watermark left out of the pictures, and the
  issue number taken from the foot of the page.
- **Consequences:** with no wording printed, the word comparison has nothing to compare for Egypt; a watch there
  rests on the picture, or on wording read off the picture by another means (not built).
- **Re-use:** every page carries the notice "لا يجوز التعامل مع هذا الملف أو أي جزء منه بالنقل أو النسخ أو التعديل أو
  النشر أو إعادة الطبع" (no dealing with this file or any part of it by transfer, copying, alteration, publication
  or reprinting). The re-use register for Egypt says "pilot test only; terms to be confirmed with the ministry".
  `RULING NEEDED:` what Meesam may store and show from this gazette, before anything of it leaves testing; a
  question for the lawyer.

## 26 Nov 2026 — Egypt read by rules (test data; not live until the Founder confirms)

- **Founder, 26 Nov 2026:** Egypt continues in the test and learning phase and is not live until he confirms.
- **Built (migration 0099; labels reader):** a "centred" layout for forms laid out as a table whose labels stand
  beside the middle of their values; lines told by their shape (the class numbers); a label that stands on the
  first line of its value (`top`). On gazette 1035, outside the worker: 426 marks of 434 pages, all complete,
  numbers all different, 8 entries running over two pages, 145 with conditions; the UAE bulletin 353 reads exactly
  as before (1,204 accepted, 265 Madrid, and the rest). The watermark is left out of the pictures.
- No wording is printed by Egypt, so the word comparison finds nothing there; the kind of mark is not worked out
  (no description). Every Egyptian mark read waits for a person (no `accept`).
- Not proven on staging yet: the reading there, and the pictures and fingerprints for Egypt.

## 26 Nov 2026 — Publications page for signed-in accounts; the ministry's reply

- **Ruling (Founder, 26 Nov 2026):** the bulletins Meesam holds are seen and downloaded inside Meesam by signed-in
  owners and agencies, the UAE first, to show the ministry an easier way to reach its bulletin. Built (migration
  0100; `/publications`; download by a ten-minute link to the file as published; the registry named as source).
  Off everywhere until the watch operations lead switches a registry on with a stated basis (Registries page).
  **Discrepancy to settle:** "Owner Services and Pages" and "Agency Services and Pages" do not have this page yet.
  `RULING NEEDED:` the basis recorded for the UAE before production (the ministry's agreement to Meesam handing
  its files to customers).
- **Ministry of Economy and Tourism, e-mail of 26 Nov 2026:** from the launch of its new trademark services system
  in December 2026 the UAE bulletin is issued daily, not twice a month; the ministry invites a proposal for
  another channel to obtain the bulletin; it sent a list of 308 registered agents' offices with e-mail addresses.
  Consequences noted: collection by hand each day is not practical, so the UAE downloader matters; the layout may
  change with the new system; the release calendar for AE changes in December. The agents' list is not loaded
  anywhere. `RULING NEEDED:` what that list may be used for (rule 13: no contact lists sold, no first contact
  that cites the publication).

## 27 Nov 2026 — Publications page proven on staging; one issue can be left out

- The Publications page was switched on for the UAE on staging and seen by a test account. Downloads first failed
  ("SignatureDoesNotMatch"): the download link's file name was not percent-encoded as request signing wants; fixed
  in `presignGet` (it also serves vault downloads), and the Founder then downloaded issues 353 and 354.
- **Founder, 27 Nov 2026:** an issue that should not be listed there (an early test issue with a mistyped number)
  is hidden. Built: the watch operations lead leaves one issue out, or puts it back, on the Publications inbox
  (migration 0101). The issue stays stored, read and compared.

## 27 Nov 2026 — The pilot date moves

- **Founder, 27 Nov 2026:** 2 December falls in a three-day public holiday in the UAE followed by the weekend; the
  date can move to 14 December, with two weeks of testing by selected people and agencies. `RULING NEEDED:`
  whether 14 December is the day the pilot opens (the two weeks of testing before it) or the day the two weeks of
  testing begin. The Migration and Deployment Plan v0.3 still says 2 December and should be amended once ruled.

## 27 Nov 2026 — Registries that answer only their own country: relays

- **Found on staging:** with collection by hand switched off, the UAE downloader failed eleven times running: "no
  connection to www.moet.gov.ae within 45 s". The site opened for the Founder in the UAE and from another network
  the same hour, and had answered the worker once on 22 Nov. The ministry's network does not answer the worker's
  network (Railway, Singapore) reliably. Egypt's site is closed to foreign networks too.
- **Ruling (Founder, 27 Nov 2026):** a solution for all such registries is wanted; the publications mailbox is plan
  B; a fixed address allowed by the ministry is raised at the next meeting with it; a relay is started first
  for "SA". `RULING NEEDED:` confirm that "SA" is Saudi Arabia (not the UAE), and the hosting provider.
- **Built (migration 0102; `apps/worker/src/watch/relay.ts`, `get.ts`):** a source may name a relay
  (`fetch_spec.via`, set by the lead on the Registries page); the worker carries that source's requests through
  the relay named (`FETCH_RELAY_<NAME>`), under Meesam's own name; a relay that is not set up, refuses the
  sign-in or cannot reach the site says so on the incident. Tried outside the worker against a local proxy:
  https with a redirect, http, a refused sign-in, an unreachable site. Not yet tried against a real relay.
- Never a rented anonymising proxy or VPN. The re-use gate and the robots rule apply as before.

## 27 Nov 2026 — Bulk import reads Excel workbooks; what is still open for agents

- **Built:** Portfolio → Bulk import takes an Excel workbook (.xlsx) as it is; the first sheet is read and staged
  exactly as a CSV was (`apps/web/lib/xlsx.ts`, no spreadsheet library: the workbook's zip and XML are read
  directly; Excel's day numbers under a date format become YYYY-MM-DD). The old .xls format and protected
  workbooks are not read and say so. Limits unchanged: 500 rows, 2 MB.
- **Founder, 27 Nov 2026:** how bulk upload is done for agents is not finalised. Open for his ruling: naming the
  client on each row; who loads an agency's portfolio in the pilot (the agency, or Meesam's staff for it, as the
  "free migration" and "human onboarding" rulings of 21 Nov suggest); the row limit for large portfolios (the
  10,000-mark speed test was agreed); documents per row; and the status of loaded marks now that Price List v1.0
  has no free states (the build still marks them `free_loaded`; the pilot is free until ruled).
- Questions sent by the Founder to his agent for Bahrain, Kuwait and Saudi Arabia (27 Nov): a full copy of the
  latest trademark bulletin, the link to the bulletins, and whether obtaining them needs a subscription, paid or
  free. No server or relay is arranged for these countries until the answers come.

## 27 Nov 2026 — Bulk upload for agents: the Founder's five answers

Founder, 27 Nov 2026, on the five open points of the note above:

1. **Client per row: agreed.** A "Client" column; Meesam matches it to the agency's client list and creates the
   missing clients.
2. **Who loads: the agent.** The agency loads its own portfolio; Meesam's staff do not load it for the agency.
3. **Row limit: agreed**, 500 raised to 5,000 per file after the speed test.
4. **Documents per row: agreed**, not in the first version; added per mark afterwards.
5. **Uploading is free; the use of the uploaded information is not.** When the agency has added the documents and
   the mark's image, it requests activation; the mark goes to the basket, where several marks are paid together.

- **Built (1):** migration 0103, `core.client`: the agency's own list of client names, read by that agency only;
  not an account and not a login. The import offers the Client field to agency offices (recognised headers:
  Client, Owner, Applicant, Proprietor, Holder, العميل, المالك, مقدم الطلب); the review step counts the clients
  named and those new to the list; loading finds or adds each client and attaches the mark to it. The agency sees
  the name in the Portfolio's Client column (and can filter by it) and under Clients → "Your own client list".
  When the owner later redeems an owner pass the mark moves to the owner's account as before and the agency sees
  the owner's own name.
- `// RULING NEEDED:` two spellings that differ only in letter case, punctuation or spaces are treated as one
  client ("Al-Noor Trading L.L.C." = "AL NOOR TRADING LLC"); anything else (a translated name, "Co." against
  "Company") is two clients. Renaming or merging clients by hand is not built.
- `// RULING NEEDED:` the single "Add existing trademark" form does not ask for a client yet.
- **Built (3):** loading runs in the background. "Load" returns at once; the import's page shows "n of total
  loaded" and updates by itself; the user may leave and return. Four rows are loaded side by side, each in its
  own transaction and under a row lock, so nothing is loaded twice. If the server restarts mid-way the page says
  so after two minutes and "Continue loading" carries on with the rows left. The result shows the time taken.
  Staging and checking a file now write a thousand and five hundred rows per statement. The file limit is 10 MB.
  A long file shows 300 rows on the review page, those needing a look first. The Portfolio shows 100 lines per page.
- **The row limit is configuration:** `IMPORT_MAX_ROWS` on the web service, 500 where unset. It is raised to 5000
  on staging for the speed test, and on production only after the test has passed and the Founder says so.
- **Not changed (2):** the import was already the account's own action; no staff loading exists or is added.
- **Not built (4), as ruled:** no documents with the rows; they are added per mark afterwards.
- **Built (5), migration 0104:** a mark loaded by the bulk import starts **not active**. Meesam keeps and shows
  what was loaded, with its dates, but does not work for it: no reminders (in Meesam or by e-mail), not in the
  calendar feed, not in the watch. On the trademark's page a note says what is missing (the mark's image; at
  least one document) or offers "Request activation". A requested mark goes to the **Basket** (a new page, in the
  menu while the account has marks waiting): each mark with today's price from the price list in force for its
  years remaining, the totals, "Take out", "Put the ready ones in the basket", and one "Activate" for all.
  Activation is audited, starts the reminders from the next reminder point and queues the comparison with what
  is published. Every mark that existed before today, and every mark added one at a time or filed through
  Meesam, is active as before.
- **Payment:** no payment provider is connected. While the price list says the pilot is free (rule 9), checkout
  shows the list prices for information, "Due now: AED 0.00", and activates. Once the pilot rule is switched off
  checkout refuses and says payment is not open; the marks stay in the basket. No payment row is written.
- `// RULING NEEDED:` (a) before activation the dates computed from the registry's rules stay visible on the
  mark and in the import's result (overdue, due within 90 days); only reminders, calendar and watch are off;
  (b) activation requires the mark's image and at least one document, also for a word mark; (c) the rule covers
  bulk imports by any account, agencies and owners alike, and not marks added one at a time, which stay active
  on entry, so a portfolio typed in one by one is not held back; (d) any user except a Viewer may request and
  check out; when payment arrives it may be the Administrator only; (e) the Price List v1.0 line "an existing
  registered mark pays by years remaining when added" is applied at activation, not at upload.
- **Also:** the side menu no longer loads the whole portfolio on every page (its 15 marks and the total are
  read by a query of their own); `formatMoney` in `packages/i18n` writes amounts by locale.

## 27 Nov 2026 — Speed test passed; the Founder's answers on activation; Portfolio search

- **Speed test:** the Founder loaded the 5,000-row test workbook on staging and reported it "done and working
  fine" (the time taken was not reported). The row limit is now 5,000 where `IMPORT_MAX_ROWS` is unset.
- **Founder, 27 Nov 2026, on the points left open above:** (a) before activation "no information, only the mark
  name"; (b) the image is required for the watch, asking for a clear image, and the certificate is a must for
  registered trademarks, to match the actual expiry dates for the fee calculation; (c) the rules apply to all,
  also to marks added by hand; (d) any user except a Viewer may activate: yes.
- **Built (a):** a mark that is not active shows its name only. Portfolio: the name, "Details are shown after
  activation", and its state; the filters on registry, stage, status, client and date window pass it over.
  Its own page: the name, the note on what activation needs, and three tabs only, Mark, Certificate and
  Documents, which are where the image, the certificate and its dates are entered. The Dashboard's stage
  counts and next dates leave it out. The import's result no longer lists dates computed, overdue or due.
- **Built (b), migration 0105:** activation asks for the mark's image always and, for a registered mark, a
  document filed as Registration certificate or Renewal certificate. The texts ask for a clear image.
- **Built (c), migration 0105:** an existing trademark added one at a time starts not active as well. Records
  already on staging are unchanged.
- **Built, search:** the Portfolio has a search box: mark name in either script, application or registration
  number, client or agency. Letter case, Arabic vowel marks and the spellings of alef, yaa and taa marbuta do
  not matter. It works together with the filters and the pages of 100.
- `// RULING NEEDED:` with the name alone, two marks of the same name (one application per class at the UAE
  office) cannot be told apart in the list. The search does find a not-active mark by its number or client
  without showing them. Suggested: show the number and the client beside the name.
- `// RULING NEEDED:` Meesam checks that a certificate is on the record; it does not yet compare the expiry date
  typed on the record with the one printed on the certificate. Reading the date from the certificate and
  holding activation on a mismatch is not built.
- `// RULING NEEDED:` a new filing made through Meesam and a record received by an owner pass are not covered by
  (c); the price list gives a new filing its own path.
- Not built: finding marks from the Basket, bulk upload of images or certificates for many marks at once.

## 28 Nov 2026 — Not-active marks show number and client

- Founder, 28 Nov 2026, after testing the search on staging ("only 4321 is correct": the searches by number and
  by client did return the right marks, 1 and 125, but nothing on the rows showed it): **yes**, show the number
  and the client beside the name of a mark that is not active. Built on the Portfolio row and on the mark's own
  page; the Client filter now covers these marks too. Everything else stays hidden until activation.
- The Basket no longer labels a price "Introductory price" where the introductory and list prices are the same
  (the AED 195 floor).
- Still open: whether activation is held when the expiry date typed on the record differs from the one printed
  on the certificate (the Founder asked for the question to be put more plainly).

## 28 Nov 2026 — Meesam reads the certificate before activation

- Founder, 28 Nov 2026: option **B** ("Meesam reads the certificate"), and "if the certificate is not clear,
  Meesam asks for a clearer one".
- **Built, migration 0106:** a document added as Registration certificate or Renewal certificate is read by the
  document reader as it is uploaded (the same reader as the Add-existing form; `AI_PROVIDER_KEY`, `AI_MODEL`).
  Only the expiry date is used. For a registered mark, activation now waits until the latest expiry date read
  equals the date on the record. The note on the mark's page says which case applies: no certificate; not read
  yet (with "Read the certificate"); not clear, add a clearer copy; or the two dates, with a link to correct
  the record. With a renewal certificate the later date counts.
- The reading never changes the record: the account corrects its own date (rule 13).
- A date is taken only when the reader's confidence is 0.8 or more (`CERT_READ_MIN_CONFIDENCE`); below that the
  certificate counts as not clear. `// RULING NEEDED:` the 0.8 line is a first value, to be set from real
  certificates on staging.
- Each reading stores the tokens it used, for the cost report the Founder asked for once real data exists.
- `// RULING NEEDED:` certificates attached in the Add-existing form are not carried into this check as read:
  after the mark is added the note offers "Read the certificate" (one more reading of the same file).
- `// RULING NEEDED:` the check compares the expiry date only. It does not yet compare the registration number
  on the certificate with the record's, so a certificate of another mark with the same date would pass.
- Not built: a way for staff to settle a certificate the reader cannot read after several clear copies.
- **Founder's test, 28 Nov 2026 (staging):** (1) the same certificate file was accepted twice on one mark and he
  saw no way to remove one; (2) on a second mark the reading failed ("could not be read just now"); (3) a date
  field took a year of six digits.
  Fixed: a file already on the trademark is refused (same content, by its SHA-256); every date field stops at
  the year 9999; the Documents tab says that removing a document is the account administrator's (migration
  0033, unchanged). The reader is now asked a second time after three seconds, and the log line
  `certificate.read` says whether the reader or the storing of the result failed. The cause of (2) is not known
  until that log line from staging is seen.
- **Cause of (2), from the staging log, 28 Nov 2026:** the provider answered 400, "tool_choice: type tool and any
  are not supported for this model". The document reader forced its answer tool (a fix of 24 Nov); the model
  configured on staging refuses a forced tool. The reader now asks with the tool forced and, on that refusal,
  asks again with the tool offered and the instruction to use it. This is the same reader as the Add-existing
  form, which was failing on staging for the same reason.
- **The reader works on staging (Founder's test, 28 Nov 2026, after the fix):** the note showed the certificate's
  date against the record's. Founder, same test: (1) "this certificate is issued, why asking for publication
  dates? Only a newly filed mark needs the publication dates"; (2) the check "registration is dated before the
  opposition window closed" should go with it; (3) the notes at the top of the page are too faint to be read.
  Built: once a mark is issued (stage registered or renewed, or a registration number or date on it) no advisory
  check involves the publication date or the opposition window; a mark still on its way to registration is
  checked as before. The activation note is amber while something is missing, lists what is needed first in
  bold at full size, and puts the explanation after it in small type. Beside the certificate's date it shows
  the passage of the certificate the date was read from.
- `// RULING NEEDED:` on that test the reader gave 12 Aug 2036 while the dates typed by the Founder point to
  17 Apr 2030 (filing 17 Apr 2020, ten years). Which date the certificate prints is not yet confirmed.
- **Founder, 28 Nov 2026, with the certificate he tested (UAE, application 488477: filed 12 Aug 2026, registered
  11 Nov 2026, expires 12 Aug 2036; the reader's 12 Aug 2036 was right):** "Meesam should read the filing date
  also, to match it." Built, migration 0107: the filing date read from the certificate is kept and must equal
  the record's, as the expiry date must; the note names each date that differs. Certificates read before this
  change carry no filing date and are matched on the expiry date alone.
- `// RULING NEEDED:` a certificate on which the reader finds no filing date is matched on its expiry date only.
- **The filing date is read (Founder's test on staging, 28 Nov 2026):** the note showed both dates of his
  certificate against the record's. Founder, same test: (1) "Meesam should compare the registration and the
  application number, so that no one certificate is used in two or more records"; (2) "Valid until" is empty on
  the Documents tab although the dates are in the certificate information.
  Built, migration 0108: the numbers read from the certificate are kept; every number it gives must be one of
  the record's two numbers, in either field, compared without spaces, punctuation or letter case; the note
  shows the certificate's number against the record's. A registry's number belongs to one record (the existing
  unique rule), so a certificate now serves one record only. A certificate with no readable number counts as
  not clear. The Documents tab shows a certificate's expiry date, as Meesam read it, under "Valid until" where
  none was typed, marked "read from the certificate".
  Readings made before this change are cleared: on those marks the note offers "Read the certificate" again.
- `// RULING NEEDED:` a number is accepted in either of the record's two fields, because offices differ in what
  they call it (the UAE certificate prints one number only).
- **The number is read (Founder's test on staging, 28 Nov 2026):** the note showed 488477 against SPEED-04999.
  Founder, same test: (1) reading the certificate should belong to the upload, not be a separate command;
  (2) to be evaluated: the number alone is not enough, since the same number can exist at two registries and
  one mark has a certificate per class; (3) the Certificate information is not updated from what was read.
  On (1): the reading already happens at upload; "Read the certificate" shows only where a reading is missing
  (a reader failure, or the readings cleared by 0108). No change.
  On (3), built: when the certificate's number is the record's, the record's filing date, expiry date and (from
  a registration certificate) registration date are taken from the certificate at once, as a correction by the
  signed-in user, audited and notified. This replaces the earlier design note "a reading never changes the
  record", which was the builder's reading and not a ruling. The number is never changed by a reading: a wrong
  certificate must not turn the record into another mark.
  On (2): evaluation put to the Founder (registry and class to be matched as well; the name as a note only);
  not built until he rules.
- **Founder's test of the above, 28 Nov 2026 (staging):** changing the application number on the Certificate tab
  gave an error page (HTTP 500); no "Read the certificate" button appeared; the dates stayed.
  The button was not expected to appear: the certificate had already been read, and the step given to the
  Founder was wrong. The dates stayed because the number had not been saved.
  Fixed: saving the Certificate tab no longer ends in an error page. A number already on another trademark at
  the same registry is refused with a message (nothing is saved); any other failure shows a general message and
  is logged as `record.certificate`. When a saved number change makes the record's number the certificate's,
  the filing, registration and expiry dates are taken from the certificate at once (migration 0109 keeps the
  registration date for this), and the page says so.
- `// RULING NEEDED:` the cause of that 500 is not confirmed; the likeliest is that number 488477 is already on
  another trademark on staging (a registry number is unique across all accounts in Meesam). If so, a second
  account can never add a mark another account already holds; whether that is wanted is the Founder's to rule.

## 28 Nov 2026 — Removing a trademark that was never activated

- Founder, 28 Nov 2026: "How can I delete a mark from portfolio"; there was no way. Ruled "yes" on the proposal:
  only a mark that was never activated; only the account's administrator; with a confirmation; the number is
  free again; it stays in the audit record. An activated mark is closed by a stage change, never removed.
- **Built, migration 0110:** at the foot of a not-active trademark's page the administrator of the account the
  mark belongs to sees "Remove this trademark", with a box to tick. The mark then leaves the Portfolio, the
  Basket and every list and count, and the Portfolio says it was removed. The row, its documents in the vault
  and its audit history are kept, as the Data Architecture requires (Section 14.10: audit events are never
  discarded; documents are kept indefinitely). Nothing is erased from storage.
- An agency holding a client's mark under an appointment or an instruction cannot remove it; only the account
  the mark belongs to can.
- Also corrected: a client label from the bulk import (0103) made a single trademark's page treat the mark as
  another account's, which hid the owner pass on such marks. The label is now a field of its own.
- `// RULING NEEDED:` whether a removed mark's documents should be erased from storage after some time, and
  whether staff should be able to restore a mark removed by mistake. Neither is built.
- Not built: removing all the marks of one import at once.


## 28 Nov 2026 — The number is locked at activation; the certificate's office and classes are matched

- Founder, 28 Nov 2026, on two questions put to him: "Decision 1: A with the lock at activation. Decision 2: Yes."
- **Decision 1 (migration 0111).** Only an active trademark holds its registry number in all of Meesam. Marks
  that are not active do not: two accounts may each have entered the same number (an owner and its agency, or a
  wrong entry and the true holder), once per account. When one of them is activated, the number can no longer
  be entered or corrected onto another record, and the other copies give way: they stay in their accounts, say
  that the number is active in Meesam, cannot be put in the basket, and leave it at checkout. Their
  administrator can remove them. Entry by hand, the bulk load and the Certificate tab now say which case it
  was, and tell an agency to ask the owner to send the trademark.
- **Decision 2 (migration 0112).** Besides the number and the two dates, the certificate's issuing office must
  be the record's registry and its classes the record's classes. The mark's name is compared as a note that
  does not stop activation. No extra reading: the reader already reported these.
- `// RULING NEEDED:` (1) what "gives way" should finally mean: the copy stays and cannot be activated (built),
  or it is removed for the account; and whether its account should be notified (not built: nothing of one
  account writes to another account's record). (2) A new filing and a record received by pass are active from
  the start, without a certificate, and so hold their number at once: whether they should follow the
  activation rule is still open, and until it is ruled a number can be held that way. (3) An office or classes
  the reader could not make out are not held against the certificate (built); the stricter reading asks for a
  clearer copy. (4) A record with no class entered is not compared (built); the alternative is to take the
  classes from the certificate, as the dates are. (5) The office is shown by its two-letter code in the note.
- Founder's thought, same day, not ruled and not built: for a mark with a certificate, Meesam fills all the
  information from the certificate and the owner or agency confirms it with a tick; a mistake is written
  beside it and Meesam validates it.

## 28 Nov 2026 — Filled from the certificate, confirmed with a tick; a correction is checked

- Founder, 28 Nov 2026, ruling on his own thought of the same day: "1. What Meesam validates: both if available.
  2. Hold activation, alerts both Meesam admin and who entered it. 3. Keep it [the number is never changed by a
  reading]."
- Built (migration 0113): a mark that is not active takes its wording and classes, besides its dates, from its
  own certificate (number and office agreeing). The record's page shows what was read; a user other than a
  Viewer confirms it with a tick, and only then is a registered mark ready for activation. "Something is not
  right?" sends a correction of one field: the reader is asked a second time whether the certificate bears the
  value out, and the registry's publication for this record is looked at where Meesam holds one and may show
  it. Borne out and not contradicted: accepted and applied at once. Otherwise held: activation waits, an e-mail
  goes to the System Administrators and to the person who entered it, and System Admin → Certificates lists it
  with both findings, the certificate itself, and Accept / Reject. Staff never write to the record: an accepted
  correction changes the reading, and the account's tick carries it to the record.
- Also built, from the planned list: System Admin → Certificates shows what the certificate reader has used
  (readings, correction checks, tokens in and out, by month and model).
- `// RULING NEEDED:` (1) the tick is asked for every registered mark before activation, one mark at a time;
  whether an agency may confirm many at once. (2) A System Administrator can open the one certificate a held
  correction is about (a 10-minute link, logged); this is the first place staff see an account's document.
  (3) The publication is compared for the wording and the classes only; it prints no certificate dates.
  (4) A reader that does not answer leaves the correction held for a person. (5) Corrections are for marks that
  are not active; a correction on an active mark is not built. (6) The registration number printed on a
  certificate is not filled into an empty field, because numbers are never taken from a reading. (7) The person
  who entered a held correction is told by e-mail and on the mark's page, not in the in-app notification list.
- Not built: the tick in bulk; a cost in money on the usage table (it needs the provider's price, which is
  configuration that does not exist yet).

## 29 Nov 2026 — Held corrections are a record only; one tick per mark; "Clear my test data" on staging

- Founder, 29 Nov 2026, on three questions put to him: "No, Meesam staff will not open and verify anything; this
  [is] only to keep record and verify if this issue happens more with the same user; the main purpose is avoiding
  any manipulating in the dates which will affect the pricing. No, one tick per mark. Yes."
- Built (migration 0114): System Admin → Certificates is a record, reading only, of every correction the checks
  did not bear out, with how many the same user has. The functions and the route by which staff opened the
  certificate and accepted or rejected a correction are removed. A held correction ends when the account
  withdraws it, removes that certificate, or adds another certificate that is read. The e-mails say so.
- One tick per mark stands as built; no bulk confirmation.
- "Clear my test data": on the Portfolio page, for the account's administrator, only where `TEST_DATA_CLEAR=on`
  (staging web service; never production, where the route answers 404). It removes all of the account's
  trademarks, active ones included; rows and audit history are kept, as with a single removal.
- This closes questions (1) and (2) of 28 Nov. Still open: (3) to (7) there.
- `// RULING NEEDED:` a user whose certificate was truly misread twice has no person to turn to: the way out is
  a clearer copy. Whether Meesam should act when the same user's count grows (a limit, a notice) is not ruled.

## 29 Nov 2026 — After his first full-cycle test: no second reading, no second tick, drag and drop

- Founder, 29 Nov 2026, testing "Add existing trademark" with a new certificate: "Since I uploaded the
  certificate and [it was] read by Meesam, why [do] I need to click read it again? The confirmation also twice.
  For uploading documents, images etc. can we add drag and drop also."
- Built: the reading made in the entry wizard comes with the document and becomes the record's certificate
  reading when the record is created; the reader is not asked again. The acceptance on the wizard's review page
  ("I have reviewed every field and accept the record as shown") counts as the tick when what was accepted is
  what the certificate says; where the certificate changed something on the record (a date, the wording, a
  class), the tick is still asked for on the mark's page, because the user has not seen that value.
- Built: every file field takes a file dragged onto it (`components/FileDrop.tsx`); choosing by the button works
  as before.
- A mark loaded in bulk still gets its certificate on the mark's page, where the reading happens at the upload
  and one tick follows: there is no review page before it.

## 29 Nov 2026 — "Something went wrong" at Create record; the upload frame; the Continue button

- Founder's test, 29 Nov 2026: creating the MILPA record a second time on the same day failed with the general
  error. Cause: stored files are named from the numbers, the date and the type (item 43) and the name was checked
  only within one record, so the second entry got the first one's file name. Since 0111 two accounts can hold
  the same number, so this could also have let one account's upload take the place of another account's file
  in storage. Fixed (migration 0115): the name is checked against every document and every open draft in
  Meesam and numbered after them.
- Layout, his words: "arrange the spaces, enlarge the dashed frame"; "two buttons below each other confuses,
  move Continue to review up after 'check each one'". The file frame is larger and on its own row, the outer
  box is no longer dashed, and once a document was read "Continue to review" sits directly under the list,
  above "Add another document (optional)".

## 29 Nov 2026 — Fewer steps in "Add existing trademark"

- Founder, 29 Nov 2026: "Why don't we add the certificate in the step: upload, read and continue in one step?
  Do we need 'who manages it'? I'm trying to minimize the steps without compromising quality of the service."
- Built: "Who manages it" is asked only where there is a choice, an owner with an appointed agency. An agency,
  and an owner without an agency, have one possible answer; the draft takes it, the step is not shown and is
  not in the step list. "Upload and read" opens the review page at once when the certificate filled what the
  review needs (registry, stage, mark type and wording); the three steps between remain, reached by each
  field's "Change" link, and are walked through as before when the certificate could not be read or the user
  types by hand.
- A clean certificate is now two pages: the certificate, then review and accept.
- `// RULING NEEDED:` whether the upload should start by itself as soon as a file is chosen or dropped, without
  the "Upload and read" button (not built: a wrong file would be read and paid for before the user could stop it).

## 29 Nov 2026 — Drop the certificate and go; one place for the image; the way back

- Founder, 29 Nov 2026, six points after testing: (1) "make these two steps in one; from the dashboard where it
  says add existing trademark I can drag and drop; Meesam can identify which type of document"; (2) the two
  buttons "Upload and read" and "Continue to review" were still both there; (3) the certificate page came back
  after a reading ("no need for it, I should go to the details"); (4) "Back" led forward; (5) "make the space
  that shows the mark image the same one where I can upload or drop the image"; (6) "avoid as much as you can
  vertical scrolling and horizontal scrolling in all Meesam pages".
- Built: (1) the empty Dashboard and Portfolio take the certificate dropped on them: the draft is opened, the
  file stored and read, and the review opens (`/api/intake/start`, `lib/intake.ts`). The type list is gone from
  the wizard: the reader's own finding (certificate, application receipt, publication, renewal, power of
  attorney) names the document; until it has, the first file counts as the registration certificate.
  (2) A file is sent as soon as it is chosen or dropped; "Upload and read" exists only without scripts, and
  typing by hand is a link. This settles the question left open earlier today. (3) The review opens whenever
  the draft holds what it needs, also when the file added nothing new. (4) A step opened from the review's
  "Change" link returns to the review on Continue and on Back; the review's Back goes to the certificate.
  (5) On the Mark tab the image and its upload are one box; the separate "Mark image" panel is removed.
  (6) Recorded as a working convention in CLAUDE.md; applied here by removing that panel and making the frame
  lower. The other pages have not been gone through yet.
- `// RULING NEEDED:` an acceptance notice or a document the reader cannot name is filed as "Other"; a file
  dropped by mistake is read (and counted) before the user can stop it, and is taken away with "Remove".

## 29 Nov 2026 — The UAE bulletin 323 examined; all twelve parts are used; holders are told

- Examined from the Founder's folder: bulletin 323 (16 to 31 July 2025, issued 1 Aug 2025), twelve Word-made
  PDFs with their text inside: introduction; accepted marks (977 notices, 1,140 pages); Madrid (265); owner's
  details (391); transfer (100); agent (44); form of the mark (21); goods (7); cancellation (4); licence (1);
  registrations and renewals as tables. Every part is one Meesam's UAE settings already tell: cancellations and
  the older wording of the Madrid form were added on 24 Nov (0088). An earlier answer to the Founder said the
  cancellation part was unknown; that was an error, corrected with him the same day.
- Founder ruling: "I need to use all information in all 12 files: linking the marks and the information related,
  regardless of the dates of the issues [or the] registry; as soon as a file is read in Meesam, the related
  mark's owner [is] notified by the update, as long as the watch for that mark and registry is selected."
- Built (migration 0116): each notice is linked by registry and number to the watched record that carries it;
  every account holding the record is told once by e-mail (`watch.news_mail`, every ten minutes) and reads the
  notice on the trademark's Watch tab, as printed, with issue and page. Nothing is written to the record.
- `// RULING NEEDED:` (1) the account's own application appearing among the accepted marks or the Madrid notices
  is matched to its record already (0061) but is not announced by this e-mail yet. (2) A notice whose number
  Meesam holds on a mark that is not active is not linked until the mark is activated, and is then shown
  without an e-mail. (3) The e-mail goes to every active user of the account. (4) MoET is expected to publish
  daily from 8 Dec 2026 (the Founder's understanding, not verified): the settings may need changing when the
  first daily file is seen.

## 29 Nov 2026 — The UAE bulletin 310 examined: a thirteenth part

- From the Founder's folder: bulletin 310 (2 to 18 January 2025), thirteen files. Twelve are the parts of
  bulletin 323 and are told by the settings as they are (checked this time against every migration that writes
  the forms, 0087 and 0088, title by title): accepted marks 967 notices on 1,110 pages; Madrid 1,670 on 4,205
  pages; owner's details 172; transfer 121; agent 52; form of the mark 11; goods 2; cancellation 2; licence 2;
  registrations 171 pages; renewals 28 pages.
- The thirteenth, "JTM license Cancel 7", is the cancellation of a licence (2 notices). No setting knew its
  title. Added (migration 0117) as `licence_cancellation`; its notices are linked and told like the others (0116).
- Seen in it: the two notices are the same mark and number printed twice; the store keeps both rows and the
  holder is linked once, since a link is one per record, part, date and number.

## 29 Nov 2026 — Past issues are loaded by drag and drop

- Founder, 29 Nov 2026: "1. Yes, past issues for Meesam use. 2. Yes. 3. Yes. 4. Yes. Files are extracted. All
  45; I need to use them for identifying data: who are the top agents, how many marks per month, local marks or
  international, etc. I need this to approach agencies and at the same time [for the] easiness of filling the
  marks' information after they add any mark. Create a way of drag and drop for the files."
- Built (migration 0118): Operations Console → Inbox → "Load past issues", for the watch lead. Folders are
  dropped many at a time; the console groups the PDFs by issue number, proposes each issue's date from its
  introduction file's date (to be checked), packs each issue into one zip in the browser and sends them one
  after another. Each is stored once, marked past, and its reading asked for. Marks read complete are accepted
  without a person; alerts from a past issue are not e-mailed; notices are linked and shown, not announced.
- Not built yet, and the reason he wants the issues: (a) the figures (agents, marks per month, national or
  international) as a staff page; (b) filling a new record from what the registry published under its number.
- `// RULING NEEDED:` (1) alerts from past issues are not e-mailed but do appear on the Alerts page as well as
  on the mark's Watch tab; "Watch tab only" would need the comparison to treat them like the Low band. (2) The
  issue date proposed from a file's date is a guess the lead confirms; the reader does not yet take it from the
  introduction's own text. (3) Rule 13 says Meesam makes no first contact that cites the publication issue and
  sells no contact lists: figures about agents are for Meesam's own use, and how agencies are approached with
  them is the Founder's and his lawyer's matter. (4) Filling a record from published data must stay the user's
  own accepted entry, with the source shown, so that the two areas are matched and not merged.

## 29 Nov 2026 — The lead completes an issue Meesam already holds

- The Founder dropped the folder of the UAE bulletin 354 (17 Nov 2026, eleven files) on "Load past issues": it
  was refused as not past, which is the rule; but Meesam held 354 with only part of its files and no way took
  the rest. Asked whether the lead may replace the stored file of a held issue to complete it: "yes".
- Built (migration 0119): an issue number Meesam already holds, dropped on the same frame, is completed instead
  of refused. The earlier file stays in storage and is named in the issue's log; the issue is read again; a
  current issue keeps its ordinary rules (a person verifies, alerts and news are e-mailed).
- Also on record: the build of the loader failed on Railway and on GitHub (a byte array handed to Blob without
  its type). It had been reported to the Founder as passed, because the result read was the previous change's.
  Corrected, and from now on a result is read by the change's own run and Railway's status on the commit.

## 29 Nov 2026 — The first loading of past issues: what went wrong, and what was changed

- The Founder loaded issues 345 to 354. Six were taken; 348 answered "already held"; 349, 353 and 354 answered
  "something went wrong", twice.
- **Found, a fault of the loader:** three of his folders hold a second folder inside (344 holds a copy of 352; 348
  and 350 each hold ten files of 353). The loader took the issue number from the first number in the path, so
  348 and 350 were packed with ten files of 353 each (22 files, 62 and 64 MB). Changed: the number is that of the
  nearest folder that carries one; a file found twice in one issue is taken once.
- **Found, a fault on the server:** the file was stored first and removed on any refusal. When the very same
  files came a second time, the refusal removed the stored file of the issue already held (348). Changed: the
  same files are recognised before anything is stored, and nothing is removed on that answer.
- **Not found: why 349, 353 and 354 were refused.** The database functions take such issues in tests (a held
  issue with a reading done; a number listed without a file). Claude holds no access to staging's log. Changed:
  the console now says which of three things happened (the files could not be read on the computer, Meesam was
  not reached, Meesam refused) and shows the lead the reason as the database gave it.
- Migration 0120: loading 348 and 350 again completes them; the reading of the earlier file is stopped, and when
  the new reading ends what it did not meet (the marks and notices of 353) is taken out of the issue.
- RULING NEEDED: none. Open: an issue whose date was entered wrongly cannot be corrected by loading it again.

## 29 Nov 2026 — Four answers of the Founder

- **Own application published: "Yes."** When the number of a watched record appears among the accepted marks
  (national or international), each holder is told once, by e-mail and on the trademark's Watch tab, with the
  classes and applicant as printed, the last day to oppose as Meesam computed it, and the source. He added that
  his certificates will be in a different account from the one he uses as administrator.
- **Matches from past issues: "very high match only on both, with a message mentioning the publication date
  highlighted."** Built (migration 0121): only a Very high match from a past issue is kept; it is an alert on
  the Alerts page (and counted on the Watch tab), with a highlighted line "Past issue: published <date>", and
  it is not e-mailed. The band is the engine's setting `past_from_band`.
- **New filings follow the activation rule: "yes."** Not built yet: see RULING NEEDED below.
- **The reader's confidence line (0.8): "what is your suggestion".** Suggested: keep 0.8 through the pilot and
  decide on the figures of the pilot's certificates (how many readings fell under it, how many of those were right).
- RULING NEEDED (before new filings are built): a new filing begins as a request with no number, and the price
  list says AED 100 is paid "at filing". Option A (recommended): preparing the request stays free, and once the
  application number is entered the mark must be activated (a clear image, then the basket) before reminders run
  and before it holds its number. Option B: activation is required from the first step.

## 29 Nov 2026 — Readings waited behind pictures and fingerprints

- The Founder loaded some thirty issues; the readings stayed "Waiting" for a long time. The worker takes one job
  at a time, and each issue already read had queued the cutting of its pictures and their fingerprints (two
  model calls per mark) at the same priority. Migration 0122 orders the queue by kind: readings first.
- The worker also took five jobs at a time and ran them one after another; those left waiting behind a long one
  were handed back as stale after two minutes and could run twice. It now takes one job at a time, and takes
  the next at once when there is work.
- Not measured yet: how long the fingerprints of some 40,000 pictures take on the picture service.

## 29 Nov 2026 — Figures page

- Built for the Founder's questions ("who are top agents? how many marks per month? local marks or
  international?"): Operations Console → Figures. Per registry: totals, marks per month (national and Madrid),
  the forty agent names printed most often, the applicants' countries, the notices by kind.
- Staff only; a registry is counted only where the re-use register allows deriving; no contact details, no export.
- Known limits: an office printed under two spellings is two lines (no merging of names yet); marks still waiting
  for a person's verification are counted as read; a mark published twice is counted twice.
- RULING NEEDED: whether spellings of one office are to be merged, and by whom (a list kept by staff?).

## 29 Nov 2026 — "Meesam became slower"; search on the Figures page

- The Founder found Meesam slower some hours after loading about thirty issues. Not measured (Claude sees
  neither the database's load nor the log). The likely cause is the worker: since the change to one job at a
  time it took the next job at once, and the pictures and fingerprints of some 33,000 marks kept the database
  busy without a break. Changed: after a background job (priority above 100) the worker rests
  (`WORKER_BACKGROUND_REST_MS`, 4 seconds by default); readings, comparisons and e-mails are not delayed.
- The Figures page lists every agent name and has a search box over them; its queries no longer carry the
  marks' whole rows.
- Open: if Meesam stays slow, the database's own figures on Railway (CPU, memory) are the next thing to read.

## 29 Nov 2026 — The filing request is set aside; an unregistered mark is added like any other

- The Founder, on the filing request's information (applicant, goods per class, priority, declaration): "At this
  stage I don't think this information is useful in Meesam, maybe later stage", and: "let's distinguish between
  adding a new unregistered mark and the information for applying to register a mark in the registry".
- Ruled "yes": the request is hidden for the pilot (nothing removed; `FILING_REQUEST=on` shows it again; a request
  already begun can be finished), and an unregistered mark must carry an application number: asked at activation
  (migration 0124), since rule 6 keeps saving unblocked.
- The earlier question (Option A or B for new filings) is closed with it.
- Not changed: the public home page copy still says a new request can be filed from the form (a document of
  record: `MSM — Home Page Content`). RULING NEEDED: that sentence, and the pricing page's line on filing.
- Not checked yet: what the basket charges an unregistered mark once the pilot's "everything free" ends.

## 30 Nov 2026 — A removed document takes its read values with it

- Found by the Founder: a certificate added by mistake and removed still filled the entry form. Changed: when a
  document is removed from an entry not yet saved, the values read from it are cleared; a value the user typed or
  changed stays (it carries no source).

## 30 Nov 2026 — A trademark being added is filled from what the registry published

- Built for the Founder's wish of 29 Nov ("easiness of filling the marks information after they add any mark"):
  the entry asks for the application number early (with the registry and stage, optional); when the registry has
  published that exact number, the wording, classes, goods and publication date still empty are proposed, each
  tagged "As published" with the bulletin, its date and page as the source. Accepting the review saves them as
  the user's own entry (rule 13). A value typed by the user or read from his document is never replaced.
- Limits: one exact number at one registry (not a search); only marks already verified; only where the re-use
  register allows showing; not yet in the bulk import.
- RULING NEEDED: any signed-in account can ask about any number, one at a time. Is that acceptable, or should the
  look-up be limited (for instance a number of look-ups per day)?

## 30 Nov 2026 — The entry by number, after the Founder's test

- "From the beginning, options should be given: either from a document or from the filing number": the first page
  of the entry now has both, the drop frame and "Or start from the application number" (registry, number, Find).
- "Filing dates should be in the bulletin": the filing date printed in the bulletin is proposed with the rest; the
  stage is proposed as "Published", the one thing the bulletin proves.
- "When I click Back it takes me to Certificate and Documents": the review goes back to the numbers and dates when
  no document was given, and to the certificate when one was.
- "Meesam should recognize that this mark is past the opposition date, so should ask the availability of the
  certificate": the review says when the time to oppose ended (computed from the registry's rules) and offers to
  add the certificate. It asks and never blocks (rule 6).
- "Since we have the image of the mark from the bulletin, shouldn't we add it and ask to approve": on the
  trademark's page, where it has no image yet, the bulletin's picture is shown with "Use this picture"; a better
  one can be dropped in the same box (migration 0126). The picture is taken only when a user says so.
- RULING NEEDED: whether the bulletin's picture is "a clear image" for activation in every case (a small scan may
  compare poorly with other marks).

- 30 Nov 2026, found by the Founder: "Find and fill" with the number already in the entry answered "not found",
  because the look-up ran only when the number had changed. It now runs every time the button is pressed.

## 30 Nov 2026 — Founder rulings: pilot date, bulletin picture, look-ups, agent names, home page

- **Pilot opens on 14 December 2026** (was 2 December). The status line and the Dashboard notice say so. This
  settles the question of 27 Nov. The Migration and Deployment Plan v0.3 and the Pilot Agreement still to follow;
  the price list's effective date (2 Dec 2026 in `core.price_list`) is a separate open point and is not changed.
- **The bulletin's picture is a clear image for activation** "after the approval from the owner or the agency, but
  keep reminding him to upload one from his side for the watch". The picture, once taken, is marked
  `{"source": "registry_bulletin"}` on its document row (migration 0127 marks the earlier ones); while it is the
  mark's image, the trademark's page carries a note asking for the holder's own image. Nothing is blocked.
- **Number look-ups: no daily limit.**
- **Agent names on the Figures page:** different spellings are not merged by Meesam on its own; the Founder is
  asked first, case by case.
- **Home page:** the mention of the filing request ("file a new request from the form") is removed from "How it
  works", step 2. `MSM — Home Page Content` still carries the earlier sentence: the document is to be amended to
  match this ruling.
- Later the same day, after the Founder's look at the home page ("words about filing"): the sentences that could
  read as Meesam filing a mark are reworded ("from application to renewal", "pending applications", "a mark that
  is not registered yet pays a small fee"). "Filing and legal advice stay with your agent" stays. The two stage
  names "Pre-filing" and "Filing and examination" are the lifecycle's own (rule 5) and are not changed.
  `RULING NEEDED:` whether the home page should show them under other words than the product does.

## 30 Nov 2026 — Figures per year; one number on the Reading page

- **Founder:** "In figures, keep a row for each year, add to it while the number increased, and I will add older
  years also." The Figures page has "Marks per year": one row for each year of publication, counted from what is
  held, so a row grows as its issues are loaded and an older year appears when its issues are added.
- **Founder:** "I have one of my marks in publication 353, I couldn't see it when I entered the application
  number" (application 488234, issue 353 of 3 Nov 2026). The cause cannot be seen from the code alone. The
  Reading page has "Find a number": for one exact number it says in which issue Meesam read it, as a mark or as a
  notice, and whether it is verified or waiting; an account's look-up shows verified marks only. Staff only, one
  exact number, never a search (rule 13).
- The cause, found by the Founder with "Find a number": 488234 had been read and was waiting for verification.
  Issue 353 is a current issue, and every UAE mark of a current issue waited for a person ("I have to verify all
  one by one"). **Founder ruling 30 Nov 2026: "Accept complete ones".** A UAE mark read by rules and complete is
  accepted without a person, as in past issues; incomplete ones and anything read by the AI reader still wait
  (migration 0128, the source's setting `fetch_spec.read.accept = "complete"`, applied also to the readings already
  made of current issues). Accepted marks are compared with the watched trademarks, so alerts and their e-mails
  for a current issue follow.

## 30 Nov 2026 — An agency's own marks in the bulletins

- **Founder:** "add in the search from bulletins for agencies, one button that shows all marks with the details in
  one vertical line and tick before the mark to select it; the purpose of this function is to show the agency and
  remind him of the marks to encourage him to add the mark in Meesam." His three answers: its own marks only; the
  printed names are tied to the account by staff ("you link them"); added as not active with the client filled.
- Built (migration 0129): System Admin, "Agents in the bulletins", ties an agency account to a name as printed
  (chosen from the names the bulletins carry; one account per name). The agency has "Show my marks from the
  bulletins" on the Portfolio and under the entry by number, and a reminder on its Dashboard with the count. The
  page lists each mark on one line with a tick; "Add the ticked marks" or "Add all" stages them as a bulk import
  (applicant as printed in the Client column, stage Published), reviewed and loaded as any import.
- Limits kept: verified or accepted marks only; only where the re-use register allows showing; a mark already in
  the account is not listed; an owner sees nothing; it is not a search (rule 13).
- Found on the way: the Portfolio still offered "Request a new filing", which leads nowhere since the filing
  request was set aside. It is now shown only where `FILING_REQUEST=on`, as on the Dashboard.
- `RULING NEEDED:` different spellings of one office are tied one by one (the Founder's "ask me first" on merging).
  Should tying one spelling offer the near spellings to tie with it?

## 30 Nov 2026 — Pages: first pass on the ruling of 29 Nov (no sideways scrolling; one main button)

- **Tables never scroll sideways.** Every table drawn by the shared `<Table>`: on a wide screen long text wraps
  inside its cell; under 760 px each row becomes a block and each value carries its column's name on the same
  line (the name is written on the cell from the table's own heading). Checked by rendering a sample with the
  product's styles at 390, 820 and 1280 px: the page is exactly as wide as the screen at each.
- **One main button per page**, where there were several: the trademark's page (the way to the stage change and
  "Use this picture" are quiet buttons; the tab's own button is the main one), Agencies and Clients (the invitation
  is a quiet button; answering a request or sending one is the main one).
- Not done in this pass: the Operations Console keeps its one-line cells on a wide screen (it stacks on a phone
  like the rest); the length of each page top to bottom needs the Founder's eye on staging, page by page.

## 1 Dec 2026 — A mark the registry itself printed without classes

- Found by the Founder in "Verify marks": one mark waits in almost every UAE issue. The one he opened (IR 1833106,
  the last entry of issue 348) is printed by the ministry with "Class(es) :" and "Goods and Services:" and nothing
  after them; the mark is a picture. The reader read what is there.
- **Founder ruling 1 Dec 2026: "yes accept with the note".** The reader now tells apart "the label is printed and
  blank" from "not found" (`extraction.not_printed`, note "left blank by the registry: classes, goods"); such a mark
  is read with full confidence and accepted like a complete one (migration 0130). On an alert its classes read
  "not printed by the registry". A mark whose classes the reader cannot find otherwise still waits for a person.
- It applies to readings made from now on. The marks already waiting keep waiting until they are verified by hand
  or their issue is read again.
- `RULING NEEDED:` such a mark has no wording either where the registry shows it only as a picture, so it matches
  nothing by wording. Should the reviewer be asked to type the wording of picture-only international marks, or do
  they wait for picture comparison?

## 1 Dec 2026 — Pages, second pass: the Operations Console and System Admin tables

- Founder: "Finish task 2, Operations Console tables." Their cells no longer stay on one line: text wraps at word
  boundaries, numbers, flags and buttons stay whole, and a cell of long unbroken text (file names) may break
  anywhere. Checked by rendering two sample console tables (the Verify marks list and a file log) with the
  product's styles at 1440, 1280, 1024, 820 and 390 px: at each width the page and both tables are exactly as wide
  as the screen. With the first pass of 30 Nov, no table drawn by the shared styles scrolls sideways.

## 1 Dec 2026 — Figures: the ministry's list of registered agents, a column per year, and what "5000" was

- **Founder:** "attached excel file I received from MoET for all registered agencies, link it to the Agents, by marks
  published, and put a coloured star in front of the name to show that they are agent." This rules on the use of the
  ministry's list (held back until now): on the staff's Figures page only. Built (migration 0131): the lead pastes the
  names in "Registered agents (the registry's own list)"; a printed agent name on the list carries a star, a tick box
  shows the registered agents only, and the panel says how many of the list appear in the bulletins and which do
  not. Names only: the file's e-mail column is not stored and the file is not in the repository. The file has 308
  rows, 292 different names after folding (16 names are written more than once).
- **Founder:** "Create a separate column for each year, and I will upload older years." The agents table has one
  column per year of publication held; a column appears when an issue of that year is loaded.
- **Founder:** "what is the 5000 refer to?" It was the ceiling of the list, not a count of agents: the page shows the
  first 5,000 names and more are printed. The title now says "the first 5,000 of N names".
- `RULING NEEDED:` the International (Madrid) column: keep it (advised: yes, see the reply of 1 Dec) or drop it.
- `RULING NEEDED:` more than 5,000 different names are printed as "agent" in the UAE bulletins against 308 on the
  ministry's list. Should the list show registered agents first, or only them by default?

### 1 Dec 2026: agent names printed in more than one way (Founder: "yes both, show me which need to be merged before you do and I will approve it")

- Figures showed one office on several lines (the same name with other dots or spaces in its legal form; or with and without the word for "company").
- Built (migration 0132): Meesam proposes groups at two levels, spelling and wording, on Operations Console → Figures → "Review and decide".
  For each group the lead chooses: same office, different, or later. Only approved groups are counted on one line; the line says how many spellings it holds.
- The printed name on each mark is untouched (rule 13: published data is never changed). "Agents in the bulletins" (the names tied to agency accounts) is not affected.
- `RULING NEEDED:` a decision cannot be taken back on the page yet (a way back is to be built if wanted).
- `RULING NEEDED:` names that differ by a typing mistake or a missing word (not only by company words) are not proposed; whether to offer near spellings too.

### 1 Dec 2026: an issue's waiting marks accepted at once (Founder: "I have these two issues I need to verify at once")

- Built (migration 0133): on Verify marks the lead has "Accept all as read" on an issue that has marks waiting. The marks are accepted as read, each with a note (not checked by a person, who, when), and the issue is compared. A mark with no number stays waiting.
- After the last mark of an issue is verified one by one, the list of issues opens directly.
- `RULING NEEDED:` rule 7 keeps a person's verification of AI-read marks per registry "until retired by ruling". This step is the lead's own decision issue by issue; whether it stays after the pilot, and whether an alert from a mark accepted this way should say so to the account.

### 1 Dec 2026: agent names joined by hand, and near names looked for across the whole list

- Founder: two names of one agency that differ by a real word "are the same agency"; then one agency printed four ways in two groups: "do this checking again for the whole list to avoid any duplications".
- Built (migrations 0134, 0135): on Figures → "Review and decide", (1) a box to name names known to be one office, (2) a third tab "Nearly the same name": names that differ by one letter, or by one word more or less, once company words are left out. Same / different / later, as on the other tabs; "different" is remembered.
- Still a person's decision for every cluster; the printed name on a mark never changes.
- `RULING NEEDED:` names that differ by two or more letters, or by two words, are not proposed (to keep wrong proposals few); the box covers them.
- `RULING NEEDED:` a decision still cannot be taken back on the page.

### 1 Dec 2026: agents and owners apart on Figures, grouped by number of marks

- Founder: "let's put them in groups by number of marks. agents and owners each has separate group with option of moving from and to agents and owners". His answers: Meesam sorts first; five groups (100 and more, 50 to 99, 10 to 49, 2 to 9, 1).
- Built (migration 0136): two lists on the names table, Agents and Owners, each in the five groups (a long group starts folded); a button on each line moves the name to the other list. First sorting: on the ministry's registered list, or filing for other applicants: agent; the applicant of most of its own marks: owner.
- `RULING NEEDED:` a name that filed only for one other applicant (a parent company for its subsidiary, say) is first sorted as an agent.
- `RULING NEEDED:` the limits of the five groups are fixed in the page; whether they should be a setting.

### 1 Dec 2026: "لأ" was read as "مآ" in the UAE bulletins (found by the Founder on Figures: "الأليفة" beside "امآليفة")

- Cause: Meesam's own preparation of the file for reading, not the ministry's print. The ministry's files describe the joined letters lam + alef-madda and lam + alef-hamza in one entry for two shapes; turning that entry round (`arabic-order.ts`) made the second shape read as meem + alef-madda. Confirmed on the ministry's file of issue 285.
- Fixed in the worker for every reading from now on (`arabicOrderInPlace`, `lamAlefBack`). It touched every word with "لأ": names, mark wording and goods.
- What is already stored still holds the wrong letters until its issue is read again (a second reading corrects the stored marks in place).
- `RULING NEEDED:` whether Meesam reads every UAE issue again by rules in the background (no AI, no cost), or the lead does it issue by issue.

### 1 Dec 2026: a group of near names split and merged in one step; the publication behind a name

- Founder: "2 are same and one is different, how should I split and merge at the same time?" and "it will be easier for me if I can go back and review the publication".
- Built: on the "Nearly the same name" tab every name has a tick; with "Same office" the ticked names are counted together and an unticked name is kept apart from them. Each name (there and on the Figures table) opens "Marks printed under one name": the marks the registry printed under it, each with the page of the publication (cut from the registry's own file, as on Verify marks). Staff only, one exact name, never a search.
- `RULING NEEDED:` the two other tabs (same letters; company words) still decide a group as a whole.

### 1 Dec 2026: the same address as a sign of one office (Founder: "the address in both are the same, this is one way to link")

- Built (migration 0137): on the "Nearly the same name" tab each name that filed for itself shows its P.O. box; a group whose names share one box is flagged; and two names with the same box are proposed when their first words are the same or one letter apart.
- Limits: the bulletin's address read today is the applicant's, so only a name that is its own applicant has a box; an agent's own address (the left column of the notice) is not read yet. A box alone never links two names, and a box used by more than 25 names is ignored.
- `RULING NEEDED:` whether to read the agent's own address from the notice (a change to the reader, then the issues read again).

### 2 Dec 2026: the address, the telephone and the e-mail as signs of one office (Founder: "use more information like" these)

- What the UAE bulletin prints (checked on issue 354): no separate telephone or e-mail field; an applicant sometimes types them into its address, most often in the renewals part.
- Built (migration 0138): for a name that filed for itself, Meesam takes the telephone, the e-mail and the whole address from the address printed on its own marks. Same telephone or same e-mail: the names are proposed as one office whatever their wording (unless more than five names use it). Same whole address: proposed when the first words are the same or one letter apart, as with the P.O. box. A group shows which signs its names share.
- Privacy: the telephone and the e-mail leave the database only as fingerprints and are never shown; nothing new is stored; no contact is made (rule 13).
- `RULING NEEDED:` the ruling of 1 Dec 2026 keeps the e-mail addresses of the ministry's list of registered agents out of Meesam. Using that list's e-mails or telephones as a sign too would change that ruling.
- `RULING NEEDED:` the address read from a notice of accepted marks is the applicant's; the agent's own address (the left column) and the renewals part's owner address are not read as addresses yet.

### 2 Dec 2026: agents the Founder knows that are not on the ministry's list

- Founder: "some of the names I know that they are agents but not in the MoET list, give me an option to add it".
- Built (migration 0140): on the Figures names table an empty star stands before each name without the ministry's star; pressing it marks the name as a known agent (a blue star; the ministry's is gold) and puts it in the Agents list; pressing the blue star takes it off. The lead or a System Administrator only. The ministry's list itself is not changed.

### 2 Dec 2026: every mark of a name, a search among them, and contact details

- Founder: "add all marks not only 80, add search option, and the agency or the owner contact details, fill what is available in the bulletin and I can add what's not"; and the star "clickable much easier".
- Built (migration 0141): "Marks printed under one name" lists every mark in pages of 100, with a search among that name's marks (number, wording, applicant); a "Contact details" panel shows what the bulletins print for the name beside what the lead adds (address, telephone, e-mail, website, person, note). The star on the Figures table is a button of its own size.
- This widens the ruling of the same morning (telephone and e-mail compared only, never shown): they are now shown to the lead and System Administrators on this one page. Still staff only; not shown to accounts; not sold; Meesam sends nothing.
- `RULING NEEDED:` contact details of people and companies are personal data where the applicant is a person; how they may be kept and used for first contact is a question for the lawyer (rule 13 keeps "no first contact that cites the publication issue").
- `RULING NEEDED:` the ruling of 1 Dec 2026 keeps the e-mail addresses of the ministry's list out of Meesam; typing one into "Added by you" would bring it in by hand.

### 2 Dec 2026: a dash is not an agent (Founder: "'-' was mistaken as agency name")

- On Figures the "name" "-" stood among the agents with 87 marks: the dash the ministry prints where a notice names no agent.
- Fixed (migration 0142): a printed "name" with no letter or digit has no key; its marks count with those that name no agent. The stars were also taken off the names table the same morning, at the Founder's word: the Agents and Owners lists say what a name is.
- `RULING NEEDED:` other stand-ins for "no agent" (a word such as "none") are not known yet; each is added when seen.

### 3 Dec 2026: home page, "What Meesam does" (Founder: one more point so the page looks fuller; the record and the watch first; both languages)

- Six tiles now, in this order: one record per mark; publication watch; the whole lifecycle; a reminder before every date (new); AI reads your documents; owners and agencies, linked. The wordmark is larger on the public pages and the example card reads "Meesam ميسم".
- The Home Page Content document of record still lists five points in the old order: to be amended with the other home page changes.
- `RULING NEEDED:` the watch tile says marks are compared "in images" too. Pictures are compared in the console's tools, but an alert is raised from the words only today.

### 3 Dec 2026: pictures are compared for alerts (Founder: "the Watch is a main product in Meesam, let's work on picture comparison and improve it … and move it to the alerts")
- His answers the same morning: a picture match is an alert and is e-mailed like a word match; strict levels to begin with, loosened from the cases seen; the words inside a logo are to be read with the AI reader, its cost reported on one issue before it runs on all (not built yet).
- Built (migration 0143): every trademark's own image gets its vectors (worker job `core.record_embed`, kept in `core.record_image`; the image itself goes only to the picture service inside the project's network). After an issue's pictures have their vectors, and whenever a trademark's picture is set, each accepted published picture is compared with the pictures of the watched trademarks of its registry (`watch.fn_compare_pictures`). The levels are configuration (`watch.engine_config`, `rules.picture`): where both models have a vector both must agree; one model alone must be surer; the very same picture file is Very high. A match is an alert of its band, or lifts the band of an alert the words raised; it is kept beside the words' own match (`candidate.picture`), shown on the alert with both pictures, and named in the alert e-mail. A past issue keeps a picture match only from the band of `past_from_band`; the owner's own application raises none; nothing is shown against the re-use register.
- `RULING NEEDED:` the starting levels (SigLIP 2 and DINOv3 together: 0.95 and 0.88 Very high, 0.92 and 0.80 High, 0.90 and 0.72 Medium; one model alone: SigLIP 0.97 / 0.95 / 0.93, DINOv3 0.93 / 0.88 / 0.83) are an engineering start, not a ruling: to be set from real cases.
- `RULING NEEDED:` a picture match has no Low band: below Medium nothing is kept, so the trademark's Watch tab lists no weak picture matches.
- `RULING NEEDED:` an alert the pictures alone raised shows no percentage (the models' figures are not on the words' scale); its place in the list is by its band.
- `RULING NEEDED:` production has no picture service yet (`EMBEDDINGS_URL` unset there): on production nothing is compared by picture until it is switched on.

### 3 Dec 2026: the words inside a logo, read by the AI reader (Founder: "words inside a logo: yes, with the AI reader"; its cost reported on one issue before it runs on any other)

- Built (migration 0144), not run: Operations Console → Pictures → "Words inside the pictures (AI reader)". The watch operations lead picks an issue that has pictures, a model (Haiku 5.5 by default, the cheaper) and, if wanted, only the marks printed without wording, and starts the reading. Nothing starts by itself.
- The pictures are sent a few at a time (8 per request, configuration); the reader copies the Latin and Arabic wording it sees, nothing else. What it reads is kept beside the mark and never replaces what the registry printed (rule 13). When the run ends the words are compared with the watched trademarks by the words' own engine and bands: a match is an alert of its band, e-mailed, or lifts the band of an alert already raised; Low is kept and listed only; the owner's own application raises none.
- The cost report: each run shows its requests, tokens sent and received, time, tokens per picture and the alerts it raised. A money figure is shown where the provider's prices are entered as `AI_PRICES_USD_PER_MTOK` on the web service (US dollars per million tokens, e.g. `{"claude-haiku-5-5": {"in": 1, "out": 5}}`, copied from the provider's price page; the figures in this example are not real prices); without it, the tokens with the Claude Console usage page give the cost.
- The gate: after the first issue has been read, the console refuses any other issue until `engine_config.rules.logo_words.wider` is set by a new configuration version, which is made only on the Founder's word. The same issue may be read again. Each run stops itself at its size ceiling (2,000,000 tokens, configuration) and can be stopped from the console; what was read before a stop is still compared.
- `RULING NEEDED:` words in scripts other than Latin and Arabic are not kept (the comparison knows only those two today).
- `RULING NEEDED:` a stylised logo can be misread; the alert says the words were read by the AI reader. Whether a person should check the words read before they raise an alert is open (today they do not wait for a person, like marks read by rules).

### 3 Dec 2026 (evening): resources for the watch — weak words and the test bench

- Weak words (migration 0145, EU common practice CP5, "impact of non-distinctive/weak components"): the mechanism is in the word engine and the list (`engine_config.rules.weak_words`) is empty. `RULING NEEDED:` which words are weak (a proposed first list is in the reply of 3 Dec 2026 to the Founder); a list is a new `engine_config` version.
- Test bench (migration 0146; Operations Console → Test bench): the lead adds pairs with their right answer (his agents' real cases, decisions he knows); "Load the Brazilian set" makes the worker fetch the Conflicting Marks Archive Dataset (Zenodo record 10608109, CC BY 4.0: 18,355 pairs refused by INPI for conflict) and adds the pairs that have wording on both sides as "should alert". "Score all pairs now" scores every pair with the settings in force and shows, per source, how many were caught and, for pairs that should not alert, how many would alert wrongly; the misses are listed to learn from. Words only for now; the pictures of the CMAD pairs are the next step (picture bench).
- The CMAD file's column headings are found by their names; if the load fails, the page shows the headings it saw, so the reader can be fitted.
- Vienna Classification (VCL 10, in force 1 Jan 2026): loaded as reference data (migration 0147) from WIPO's file supplied by the Founder the same evening; 1,955 codes in English and French, no Arabic from WIPO. Not yet used by the watch. `RULING NEEDED:` whether to link his four kinds of mark to Vienna categories 27 (forms of writing, letters, numerals) and 28 (inscriptions in various characters, 28.01 Arabic) as the sign that a picture carries words, and whether the watch should compare the Vienna codes registries print beside a picture.
- US TTAB decisions (migration 0148, Founder 4 Dec 2026): a second set on the Test bench. The worker asks USPTO's Open Data Portal for the board's product (USPTO_TTAB_PRODUCT, else the known names), downloads its files one per job and keeps each opposition or cancellation decided on the merits as a pair (plaintiff's mark against defendant's; sustained → should alert, dismissed → should not). Needs `USPTO_API_KEY` (a free key from USPTO, entered by the Founder on the staging worker). A weaker source: the board may decide on the goods or other grounds; scored and shown apart. If no decision is read, the page shows how the files word their decisions so the reader can be fitted.

### 4 Dec 2026: likeness of meaning (Founder agreed to build it; point 4 of the resources list)

- Built (migration 0149), not run: Operations Console → Meanings. The lead picks one issue and a model (Haiku by default); the AI reader gives the dictionary meaning, in English and Arabic, of the issue's accepted worded marks and of the watched trademarks of its registry (none for invented words and names). When the run ends, marks that mean the same as a watched trademark are alerted: meaning against meaning (SURYA and BHASKAR, both "sun"), and meaning against wording (SURYA and SUN, or شمس).
- Strict to begin with: the figure is the words' figure times `rules.meaning.weight` (0.75), so an identical meaning reaches Medium and never High. `RULING NEEDED:` the weight, after real cases.
- Cost: the run card shows requests, tokens, time and alerts; a money figure where `AI_PRICES_USD_PER_MTOK` is set. One issue only until the Founder's word (`rules.meaning.wider`).
- A trademark's own wording is sent to the AI provider to read its meaning (as certificates are). `RULING NEEDED:` whether that needs a line in the Privacy Policy.

### 4 Dec 2026 (morning): the US board's decisions loaded without the key

- The Founder downloaded USPTO's annual TTAB file (no key needed for the website's files). Of 67,653 oppositions and cancellations, 875 were sustained after a real trial; they are in the Test bench as "should alert" (migration 0150). Dismissed cases are left out: many are identical marks that lost on priority or the goods, so they would teach the watch the wrong answer.
- First measure (local copy, settings in force on 4 Dec): 585 of 875 caught (67%): Very high 200, High 272, Medium 113; Low 164, none 126. The misses show two patterns: a mark inside a longer word (CLOUD / CLOUDPOWER, CAT / BRUSHCAT, TIVO / TIVOTAPE, CIPHER / INFOCIPHER) and words alike at the start (POLIDENT / POWER-DENT, NUTRO / NUTRIX, ANADROL / ANDROL), many scored 59, one below Medium. `RULING NEEDED:` an "embedded word" rule and the start-of-word likeness, measured on the bench before any change.

### 4 Dec 2026: two likenesses switched on after measuring (Founder agreed)

- Migration 0151. Measured on the 875 US board decisions (should alert) and on 19,990 random pairs of unrelated real marks from the same file (should not):

| Settings | Caught of 875 | False alerts of 19,990 |
|---|---|---|
| Before (4 Dec) | 585 (67%) | 18 |
| + mark inside a longer word (0.65, 4+ letters) | 637 (73%) | 19 |
| + same opening letters (0.62) — **switched on** | 667 (76%) | 22 |
| + spelling minimum 65% instead of 70% (not switched on: his 22 Nov ruling) | 675 (77%) | 22 |
| + sound minimum 75% instead of 80% (not switched on) | 672 | 30 |

- Newly caught, for example: EBAY / AFREBAY, APPLE / APPLECORE, NAPA / NAPASAKE, SHOPIFY / SHOPPI, CALVIN KLEIN / CALVINS, TOYMAX / TOYMASTERS. New false alerts: CROSSFIT / ROSS, CLOROX / CLOROTEC, MISTIC / MISTER LEONARD, PRIME AMERICAN… / PRIMERA.
- `RULING NEEDED:` the spelling minimum (65% would add 8 catches and no false alert in this measure).
- The worker's US loader now keeps the same cases as the file load (sustained after a trial only; dismissed and procedural cases left out); the page's note says the cases are already loaded and the key is only for newer ones.

### 4 Dec 2026: the picture test bench (point 2 of the resources list)

- Migration 0153. Test bench → "Load the Brazilian pictures (CMAD)": the worker fetches imgs.rar and data.csv from Zenodo (CC BY 4.0), matches the pictures to the pairs by their process numbers, stores them in the publications bucket under bench/cmad/, and Meesam's own picture service gives each its vectors, in background slices (never holding up alerts). Pairs refused on the picture alone (no wording on one side) come in as pictures-only pairs.
- "Score all pairs now" then shows, per set, the picture figures (pairs with two pictures that reach Medium or stronger by the watch's own picture levels) and "words or pictures" together.
- If the pictures' file names do not carry the process numbers, the load stops and the page shows some file names, so the matching can be fitted.

### 4 Dec 2026: weak words in force and editable; the picture archive checked and unpacked twice

- Migration 0155. The Founder approved the proposed weak-words list (Latin: Gulf, Emirates, UAE, Dubai, Arabia, Middle East, International, Global, Group, Trading, General, Holding, Company, Premium; Arabic: الخليج، الإمارات، دبي، العربية، الشرق الأوسط، الدولية، العالمية، مجموعة، للتجارة، العامة، القابضة) and asked for a way to change it. Operations Console → Weak words: the watch operations lead or a System Administrator edits the two lists and saves with a reason; each save is a new `engine_config` version, logged (who, when, added, taken out, why). Other staff see the list read-only.
- An entry of several words makes each of its words weak ("Middle East" → "Middle" and "East"). The same-start rule (0151) no longer counts a shared start that is only a weak word.
- Issues compared before the change keep their alerts until compared again from the console.
- The Brazilian picture load stopped with "unar exited 1 … Attempted to read more data than was available" on many files: the archive most likely arrived cut short. The worker now checks each downloaded file against the size and md5 Zenodo publishes, downloads again up to three times, and if unar still cannot open every picture tries bsdtar (libarchive-tools, added to the worker image) and keeps the fuller result; a partial unpack is noted on the page instead of stopping the load.

- Fix (same day): the list of picture keys and the weak-words lists were passed to the database as a spread of separate values ("$1, $2, …"), which the database refused at the storing step; they now go as one JSON value.
- Fix (same day, migration 0156): the CMAD file repeats some pairs; a batch proposing the same pair twice was refused, which stopped the picture load after 16,223 pictures were stored. A pair is now taken once per batch. The worker also records the database's own reason first in a job's error, so the console shows it.

### 4 Dec 2026 (afternoon): Vienna 27/28 ruled; the Arabic–Latin test of arabnamer; METU reviewed

- Founder rulings and requests of 4 Dec 2026: Vienna categories 27/28 = "picture with words" (ruled); measure arabnamer and report; review the METU licence; then the suggested order (US translation statements, METU, arabnamer, L3D and EUIPO decisions later).
- Migration 0157. Where a bulletin prints a mark's Vienna codes ((531), read by codes, kept as `extraction.figure_codes`), a picture classed in 27 or 28 is taken by the words-inside-pictures reading when "only marks printed without wording" is chosen. The categories are configuration.
- Arabic–Latin test (Test bench, "Run the Arabic–Latin test"): up to 1,500 UAE marks printed in both scripts; each mark's Latin wording against its own Arabic wording (should match) and against another mark's (should not); the watch's own matching (from Medium) beside arabnamer (code MIT, model CC BY 4.0, Sayed Yousef; from its default 85), and either. arabnamer runs only inside Meesam's picture service (`/names`), installed without its declared libraries (CPU-only XGBoost); the watch does not use it. `RULING NEEDED:` adoption, if the figures justify it (it was trained on people's names, not brand names).
- METU trademark dataset: no licence file; the authors keep all rights and give it on request to university researchers only. Not usable by Meesam without the authors' written permission.
- Migration 0158: the meaning test (point 1 of the suggested order). The Founder downloaded USPTO's Trademark Case Files Dataset (2023; statement and case_file, public domain). Only the translation statements (type TR…, 873,329 lines with transliterations) were taken from his computer; 52,788 marks have a whole foreign wording and a short English translation; 2,000 drawn at random (seed 20261204) are pairs that should alert by meaning, and the same 2,000 crossed (a mark against the next mark's meaning) should not. Test bench → "Meanings on the test bench": the lead chooses how many pairs the AI reader reads (200 to 4,000) and the model; cost shown; then "Score all pairs now" reports meaning, words alone and words or meaning.

- Fix (same day): "Score all pairs now" waits only for a scoring already under way, not for the pictures' vectors or a reading of meanings (it scores what is ready).
- Fix (same day): the 1,000-pair meaning reading stopped because each answer reached the reader's 4,000-token limit and arrived cut off, so no item could be read. Answers may now be 8,000 tokens; the bench asks 25 wordings at a time; and from a cut-off answer every item that arrived complete is kept (the rest are asked again). The same reading of answers serves the watch's own meaning reader.
- Migration 0159 and the Arabic–Latin panel (Founder's "go", 4 Dec 2026). First results: the watch's own Arabic–Latin matching matched 18% of 1,500 UAE marks with their own Arabic wording, arabnamer 38%, either 43%, none wrongly. Crossed Brazilian pairs (about 7,000) now measure wrong alerts of words and pictures; the Arabic–Latin panel shows both methods at several cut-offs and 20 marks both missed. Meaning (102 pairs read): meaning caught 55%, words alone 21%, words or meaning 62%, no wrong alert. `RULING NEEDED:` arabnamer in the live watch; the meaning weight; the picture levels.
- Migration 0160: Meesam's own UAE test set (Founder, 4 Dec 2026: "let's use it in different ways"). Operations Console → UAE pairs: words, pictures, meaning (pairs drawn from accepted UAE marks across all bands; the watch's score hidden while judging); two scripts (sound-alike / translation / unrelated); word pairs from bilingual marks (sound-alike / translation / neither; data only, `RULING NEEDED:` whether the comparison may use them). Weak words page: the words printed in most UAE marks. METU: Prof. Sinan Kalkan is still at METU (Department of Computer Engineering); the Founder writes to him for evaluation-only permission.

### 5 Dec 2026: the ministry's page heading was taken for marks' pictures

- The Founder saw, on the UAE pairs page, two "marks" whose picture was the ministry's heading (emblem and "وزارة الاقتصاد"), with unrelated wordings under them. Cause: the cutter takes the largest image on a notice's page and skipped the emblem only by two fixed pixel sizes; in issues where the heading has another size, marks printed without a picture got the heading. This also reached the live picture watch: two such marks were the same image (Very high), and a trademark whose image was taken from such a bulletin picture would have matched every one of them.
- Migration 0161 and the worker: the cutter now skips an image the file shows on three pages or more; a sweep takes off pictures shared by five marks or more (and near-identical ones), clears what was built on them (picture matches, picture-only alerts nobody acted on, UAE picture pairs and bench pairs, a trademark image taken from one), and the marks are cut again once. Settings: `picture.page_image` (a new `engine_config` version).


### 5 Dec 2026: the pilot moves to 15 January 2027

- Founder ruling 5 Dec 2026: the pilot opens on **15 January 2027** (was 14 December 2026). Reason: agencies are taken up by year-end deadlines and the holidays. The status line and the Dashboard notice say so in English and Arabic. Production is still updated only on his word; the pilot's end date and terms remain open.

### 5 Dec 2026: "امآمريكية" still stored; the Meaning tab empty

- The Founder, on UAE pairs → Two scripts: "AMERICAN CARS SPARE PARTS" shown with "السيارات امآمريكية قطعة منفصلة"; he gives "قطع غيار السيارات الأمريكية". Found: the "لأ" → "مآ" fault was fixed for new readings on 1 Dec, but a second reading keeps marks already accepted (0120), so "read all UAE issues again" (awaiting his word since 1 Dec) would not have corrected them. Migration 0162 corrects the stored wording where "امآ" stands for "الأ", keeping the old wording. The word order and "قطعة منفصلة" are not explained by that fault: to be checked against the printed page (asked of him).
- Meaning tab: no UAE mark has a meaning read yet (the meanings reader has run on the bench only); the tab now says so and where to start a reading.

- UAE pairs: each mark has a "Printed page" link (the ministry's own page, cut from its file, as on Verify marks), so a reading can be checked against the print.
- Fix (same day): "Printed page" answered 404 for a mark accepted without a person (its page is cut only when opened on Verify marks); it now asks for the cut and waits on a page that refreshes itself.

### 5 Dec 2026: near names, one line per name already counted together

- The Founder saw the same name many times in a group on Figures → names → "Nearly the same name". The tab listed every printed spelling on its own line, even spellings an earlier decision already counts as one (for example the "ذ.م.م" and "ذ م م" forms). A line is now the name as counted: the spelling printed most often, the marks of all its spellings, and "also printed as …" under it; "see its marks" opens all of them. Names that look alike (the same first word once company words are left out) sit next to each other in a group. Decisions work as before: the ticked lines are counted together, an unticked line is kept apart from them (by every spelling it holds). Nothing is merged by itself (rule 13).

### 6 Dec 2026: the public Contact form (Founder ruling, option (a))

- Test 4 of the staging test sheet failed: "Contact" opened an e-mail program (a `mailto:` link), and "Feedback" sent a signed-out visitor to the sign-in page. Ruled 6 Dec 2026: "Contact" opens Meesam's own form.
- `/contact` (public, both languages): name, e-mail address, topic (a technical problem, a payment, something else; human support covers the first two, rule 11, and the page points to Help), message. Kept in `platform.feedback` as `kind = 'contact'` (migration 0163) and read by staff in System Admin → Feedback, marked with its topic, the visitor's name and address. Against spam: a hidden field (a robot that fills it is told "sent" and nothing is kept) and at most 3 messages an hour per address and 10 per network address.
- Every footer's "Contact" and the Help page now open it; "Feedback" for a signed-out visitor opens it too. The address info@meesam.ae is no longer written in the pages.
- `RULING NEEDED:` whether the Privacy Policy needs a line on contact messages (a visitor's name and e-mail address are kept), and how long they are kept; for the lawyer's review of the legal pack.

### 6 Dec 2026: Pricing on a phone (test 5)

- Test 5 failed: on a phone the price table was cut at the right and scrolled sideways. Under 600 pixels wide each row of the table now stacks into a block: the years left first, then each price under its column's name; no sideways scrolling, in English and Arabic. The table on a wider screen is unchanged.

### 6 Dec 2026: account pages on a phone (test 5, found during test 6)

- The Founder's phone showed the menu above Portfolio scrolling sideways, the top bar taking half the screen (name, language and log out stacked), and the empty Portfolio's drop box running past its frame, with "No records yet" said twice. Under 760 pixels: the menu wraps onto lines; the logo sits on one row and the account, language and log out on one compact row under it (a long name is shortened with "…"); the drop box stays inside its frame. The empty Portfolio's text now says to start with one trademark below or load many with Bulk import.

### 6 Dec 2026: "Clear my test data" is hard to find with thousands of marks

- The Founder could not find how to clear the 5,000 speed-test marks of a staging account. The panel exists (0114) but sits at the foot of Portfolio, under 100 lines and the paging, and only the account's administrator sees it. Where `TEST_DATA_CLEAR=on` and the account holds marks, the top of Portfolio now carries a link to the panel for the administrator, or a line saying that only the administrator can clear, for any other user. Nothing changes on production (the variable is unset there).

### 6 Dec 2026: System Admin counted removed trademarks

- After the Founder cleared two test accounts, System Admin → Accounts still showed 5 and 1 under "Records". The marks were removed (they left every account page; rows and audit history are kept by design), but the staff list counted removed rows too. Migration 0164: the count leaves removed records out.

### 7 Dec 2026: signed-in pages wider than the phone (retest of test 5)

- The Founder's retest: Pricing no longer scrolls, but after signing in every page was wider than the phone (Log out and the right edge of each box cut off). Cause: under 760 pixels the page's single grid column could not be narrower than its widest line (a long account name with the user's name under it, or the file box), so the whole page grew. The column may now shrink; the account name is shortened with "…", the head's buttons wrap, and the file box stays inside its frame. Checked at 320, 360 and 412 pixels with a long account name.

### 7 Dec 2026: the other applications of the same mark (Founder rulings)

- While testing with "Oro Selekt" the Founder saw the registry print the mark under several numbers and classes and asked how to show the owner these. Agreed first: one number at one registry is one record (in the UAE each class is its own application; a registry that takes several classes in one application gives one record with several classes). His rulings: (1) owners and agencies both see it; (2) the same printed applicant name and the same wording is enough, no staff step; (3) told by a Dashboard note and an e-mail; (4) a reduced price as part of the same mark family, for now, to be validated after testing.
- Built (migration 0165): the page "Other applications of your marks" (`/records/same-mark`), reached from a note on the Dashboard and on a trademark's Overview and Mark tabs; one line per number with a tick, "Add the ticked ones" (staged as a bulk import; an agency's get the applicant as client) and "Not mine" (hidden for good). A new one accepted in a current issue adds a line to the record's bulletin news ("Another application of this mark published"), which the news e-mail carries; a past issue's are listed, not announced.
- `RULING NEEDED:` the amount of the reduced price (ruling 4) and how "part of the same mark family" is to be kept: today a mark family holds one record per registry (`record_one_per_family_registry`), so two UAE applications of one mark are two families; the import gives each its own. The pilot is free, so nothing is charged meanwhile.
- `RULING NEEDED:` whether a mark that is not active yet should also bring these notes (built: yes, since the purpose is to bring the other applications in).

### 7 Dec 2026: other applications of the same mark, fewer missed

- On staging Oro Selekt showed one other number, while the Founder knows of more (several registered, one in the latest bulletin). Migration 0166 loosens what the registry's own print varies: dots, spaces, punctuation and Arabic letter forms in the applicant's name, and a wording printed in one script only. Different company words remain a different name. Still open: which of the missing ones are in a bulletin Meesam holds as accepted marks; a registered mark whose publication is in an issue not loaded, or printed only in a registration notice, is not found by this.

### 7 Dec 2026: staff find a published mark by its wording

- The Founder asked how to search the bulletins by mark, not number. For accounts there is no such search and there will be none (rule 13). For staff, Operations Console → Reading now has "Find a mark by its wording" beside "Find a number": every published mark whose wording holds the words, in every issue read, verified or waiting, with its number, classes, applicant as printed and issue (80 at most, newest first). Shown to the watch operations lead and System Administrators only. `RULING NEEDED:` whether a publication reviewer should have it too (built: no).

### 7 Dec 2026: "Oro - Selekt" is "Oro Selekt"

- The Founder found why his mark of issue 355 (493611, class 32) was not found: the UAE printed it "Oro - Selekt". The normalised wording kept three spaces where the hyphen stood. Migration 0167: the normalisers join runs of spaces; stored published marks are corrected in place (no re-comparison, so no alert is raised or changed); the other applications of the same mark and the staff's wording search compare letters and digits whatever the spaces.
- For the Watch chat: before this, a published "A - B" compared with a watched "A B" as wordings with different spacing (trigram likeness under 100%); from now on they are identical. Alerts already raised are not rescored. The test bench figures may move slightly for pairs with signs between words.
- The same notice shows the applicant as "واحات ل?ستثمار" in the PDF's own text (the lam-alef ligature). Whether the stored applicant of 493611 reads "للاستثمار" is to be seen in the staff search; if not, the applicant will not match and needs its own correction.

### 7 Dec 2026: "Back" on staff pages

- The Founder noted the Operations Console has no back button of its own. Every page of the Operations Console and of System Admin now starts with "← Back", which goes to the page the person came from (the browser's own history), and is not shown when there is none.

### 7 Dec 2026: UAE issue 355 was read with "?" in place of "لا"

- The staff's wording search showed the applicant of 493611 (issue 355) stored as "واحات ل?ستثمار ش.ذ.م.م". The file of issue 355 gives no letters for its lam-alef shape and the reading by rules kept a "?". Migration 0168 makes the comparison of applicants read such a "?" as "لا", so the owner's "other applications" list now offers the number. **Not corrected:** the reading itself. Every Arabic text of issue 355 that holds "لا", "لأ", "لإ" or "لآ" (wordings, names, goods) is probably stored with "?", which also weakens the watch's Arabic comparison for that issue. To do, with the file of issue 355: make `arabic-order.ts` give the letters for this shape, then correct the stored texts of the issue (a second reading keeps accepted marks, 0120, so a correction like 0162 is needed). For the Watch chat as well.

### 7 Dec 2026: correction: the "?" in issue 355 is the ministry's own print

- The note above assumed Meesam's reading put "?" in place of "لا" across issue 355. The file itself was then read (the accepted marks of issue 355, 1,316 pages, from the Founder's folder): the "?" is printed by the ministry. It stands in the file's own text and on the page, in 10 places on 5 pages (84, 274, 405, 592, 650), in names, goods and one description, and not always for "لا" ("دربو?يكس", "?يرشوال"). Every other lam-alef of the issue is read correctly. So there is nothing to correct in `arabic-order.ts` and no stored text of issue 355 to rewrite; a name is kept as the registry printed it. Migration 0168 stays: for comparing applicants only, a "?" beside an Arabic letter is read as "لا", which is what it stands for in the one applicant name found.

### 7 Dec 2026: a "?" the registry printed inside an Arabic word: Meesam's reading, and the holder's approval (migration 0169)

- **Founder rulings (7 Dec 2026).** His reading of the sign: "the ? means a letter that couldn't be identified; we can solve this by comparing the same word in the bulletin". Tried on the file of UAE issue 355 (10 places): the same word alone gave 5 right, 2 wrong and 3 not found; with one rule first it gave 9 of 10 and none wrong. He approved three steps: (1) a "?" straight after an alef is that alef's hamza ("ا?دارة" is "إدارة"); (2) otherwise the same word elsewhere in the same issue, accepted only when one spelling clearly fits (at least four fifths of the words that fit and three times the next one; the figures are in `watch.fn_print_read`); (3) what remains waits for the watch operations lead or a System Administrator, who types the text. And: "add a note for the owner/agent about the misspelled and the correction with his approval".
- **Built.** `watch.print_fix` (printed, reading, how: rule / same_word / person, state: accepted / waiting, who decided); the reading is kept beside the print in `published_mark.applicant_read`, `agent_read`, `wording_read`, and the print is never rewritten (rule 13). Comparing applicants (`fn_same_mark_pairs`, `fn_same_mark_tell`) and the Arabic wording Meesam compares with use the reading; the rough rule of 0168 ("?" read as "لا") is replaced. Staff: Operations Console → Reading → "Words printed with a ?" (lead and System Administrators), waiting ones first. Account: on the trademark's page (Overview and Mark tabs) a note shows the print and Meesam's reading with "Yes, that is right" / "Not right" (`watch.fn_record_print_fixes`, `watch.fn_print_fix_answer`, kept in `watch.print_fix_answer`); a line among the record's bulletin news (part `misprint`) carries it to the Dashboard and the e-mail for a current issue; a past issue's is shown, not announced. "Not right" puts the reading back to waiting, takes it out of use, and shows what the holder wrote to the lead.
- **Narrowest readings taken, for the Founder to confirm.** (a) **Ruled by the Founder, 7 Dec 2026 ("Agreed"):** the reading is used for comparing as soon as it is accepted by rule, by the same word or by a person, before any holder approves: most printed marks have no holder in Meesam, and the approval is asked from the account that holds that very number. (b) The note is shown only to an account that holds the number; a number not yet in the account (the "other applications" list) still shows the applicant as printed. (c) Goods and descriptions printed with "?" are not read; only applicant, agent and Arabic wording. (d) "?يرشوال" of issue 355 (page 592) waits for the lead; the Founder gave its text: "فيرشوال سيكيوريتي لاب لخدمات إدارة المخاطر السيبرانية".

### 7 Dec 2026: a "?" in an Arabic word: the letter from the Latin spelling, and a word once read (migration 0170)

- **Founder (7 Dec 2026), on the list of waiting lines:** "Meesam should know the letter, specially if the name is in another place." UAE 392997 (issue 278, page 67) prints the applicant "ني?ين انترناشونال" beside the mark "Delicado By Niveen": the "?" is a letter Arabic print does not have. Most of the lines waiting on staging look like this kind.
- **Built.** Before the same word in the issue, two more ways: (1) a word already read, by a person or from Latin letters, is read the same way wherever it is printed again (`watch.print_word`, words of four signs or more); (2) where the entry prints a Latin word (the mark's Latin wording, or Latin letters in the applicant's or agent's name) that fits the Arabic word letter for letter, the "?" is the letter that word has in its place: v "ڤ", p "پ", g "گ", ch "چ", and only when exactly one letter fits. When a person types a reading, its words are remembered and the waiting lines that print the same text or word are read again. The console shows how each line was read. Nothing else changes: the print is kept, the holder is asked.
- **Narrowest readings.** The Latin spelling is taken from the same entry only, never from another mark. A "v" is read as "ڤ", not "ف", because "ف" is a letter the registry prints. Short words (under four signs) are neither guessed nor remembered. The fitting of Arabic to Latin letters is a fixed table in `watch.fn_print_latin_letter`.

### 8 Dec 2026: a "?" in an Arabic word: the wider step, words printed whole in any bulletin (migration 0171)

- **Where it stood.** On staging 186 lines: 98 read (rule 27, same word in the issue 59, Latin spelling 9, read before 3), 88 waiting. The waiting ones, from the Founder's screenshots: the "ي" of another keyboard ("القانون?ة", "ف?رناند?س"), the joined "لا" ("ل?ستشارات", "ب?تفورمس"), the hamza of a "ي" ("كهرباي?يات", "الغذاي?ية"), stops between letters ("ذ?م?م"), foreign letters ("?يرشوال", "ان?ايرومينتال"), and the short word "?ي" (the "V" of "C.V.", "George V", "Belle Vie").
- **Founder (8 Dec 2026): "Build a wider step".** Built: `watch.print_vocab` counts the Arabic words printed whole in applicants' and agents' names and Arabic wordings of every issue (words only, kept up as marks are read). A damaged word of four signs or more, with at most three "?", is read as the printed word it becomes when each "?" is one of the signs known to be lost (`watch.fn_print_lost_signs`), if one word fits (printed twice, or five signs long) or one clearly leads (four fifths and three times the next). Single letters with "?" between them get their stops back. A word a person types is now remembered whatever its length, so "?ي" typed once reads every other line that prints it.
- **Left for a person.** A foreign letter in a word nobody else printed, and short words until typed once. A foreign letter read this way takes the Arabic letter others printed for it ("ف" for "v"), since the registry prints no "ڤ"; the Latin-spelling step still gives "ڤ" where the entry prints the Latin word.
- **A flaw of 0169 found by the test of 0171 and closed.** The same-word step also read words of two or three signs, so "?ي" could take whichever short word the issue printed most. Such words are no longer read from other words, and the lines that step had read are read again by the migration.

### 8 Dec 2026: the wider step on staging, and two corrections (migration 0172)

- **Result of 0171 on staging (Founder's screenshots, 09:12):** 186 lines, 133 read (rule 27, same word in the issue 59, another bulletin 30, Latin spelling 9, read before 7, typed 1), 53 waiting; before it 98 read and 88 waiting.
- **Corrections.** A "?" is no longer read as nothing: that alternative had read "جوم?س" as "جومس". "ي?" between an alef and a ya is read by rule as "ائي" ("كهرباي?يات", "الغذاي?ية"). The console's explanation of the list now names every way of reading.
- **For the Founder to look at.** "بك?رات" was read as "بكيرات" from another bulletin; whether the lost letter is a "ي" or a foreign one only the page's Latin spelling can tell.

### 8 Dec 2026: a "?" in an Arabic word: the Latin name anywhere on the same entry (migration 0173)

- **Founder (8 Dec 2026):** the right writing of "كهرباي?يات" and "الغذاي?ية" is "كهربائيات" and "الغذائية" (as 0172 reads them). And: "سي? ايرث تيكنولجيز ليميتد" is "SAVE EARTH TECHNOLOGIES LIMITED"; he found it, and others like it, on the same entry, "either in the mark image or in the descriptions".
- **Built.** The Latin step now also looks at what the entry says of its picture (`extraction.logo_words` where the picture's words were read, `image_description`). A second, stricter look takes in the goods, notes and address: a damaged word, short ones included, is read from a Latin word only when the Arabic word beside it fits the Latin word beside that one ("سي?" beside "ايرث" against "save" beside "earth"), and only when one letter comes out. A short word read this way is not remembered for other names.
- **Limit.** Words that are only inside the picture are known to Meesam where the picture's words were read (the logo-words reading, started by the watch operations lead, one issue until the Founder's word on its cost). Elsewhere the picture is not read, so such a line still waits.

### 8 Dec 2026: "شوقرهاي?" beside "SUGARHIVE": "ق" as the Latin "g" (migration 0174)

- **State on staging (Founder's screenshot, 10:55):** 186 lines, 172 read (rule 31, same word in the issue 63, another bulletin 24, Latin spelling 9, read before 15, typed by him 30), 14 waiting.
- **Founder (8 Dec 2026):** UAE 437320 (issue 309) prints the Arabic wording "شوقرهاي?" and the Latin wording "SUGARHIVE" on the same entry, in the logo and in the text; Meesam should have read it. Cause: the table that fits Arabic letters to Latin ones gave "ق" as q, k, c only; in Gulf names it is written for "g". Added, and the two Latin steps now share one table.
- **Founder (8 Dec 2026):** "اشيش م?هتا ومشاركوه للاستشارات القانونية" is "أشيش ميهتا ومشاركوه للاستشارات القانونية" (Ashish Mehta & Associates), an agent whose name is on more than one mark. No change needed: a reading typed once fills every waiting line that prints the same text or the same damaged word, and the word is remembered for marks read later.

### 8 Dec 2026: a "?" in an Arabic word: the goods and services too (migration 0175)

- **Founder (8 Dec 2026):** the readings cover every bulletin stored or added, by Meesam or by hand (they do: the reading is made when a mark is stored or changed, whatever brought the file). "Add the goods and services, we have the full list in both English and Arabic."
- **Built.** The goods of a published mark are read word for word: the line (`print_fix`, field `goods`) holds the damaged words, each once, and their readings; the whole text as read is kept beside the print in `published_mark.goods_read`. Words are read by the rules, as read before, and from the words the registry printed whole, to which the Arabic of the list of goods and services (`registry.nice_term`) and the goods printed whole in the last 200 days are added. The search through the same issue is not used for goods (too slow for long texts). The lead types one reading for each word that waits; the holder of the number is asked like for a name.
- **Narrowest readings, for the Founder.** (a) What an account takes from the registry's print when it adds a mark (the goods offered for its record) is still the print, not Meesam's reading. (b) The list of goods and services counts only as far as its Arabic is loaded in Meesam (`registry.nice_term`); nothing was loaded by this change. (c) The notices of a bulletin (registration, renewal, transfer and so on) are still not read for "?".

### 8 Dec 2026: "no source, no correction" (migration 0176)

- **Founder (8 Dec 2026):** after opening examples of goods: "a lot of missing letters, and a lot of work on us if we correct it manually; let's find a solution where each, MUST not by choice, at the end after the correction matches what is in the bulletin or the issued certificate." Rulings on the proposal put to him: (1) yes to the three sources (the official list of goods and services in Arabic, the same text printed whole in a bulletin, the issued certificate) and to "no source, no correction" for goods; (2) readings worked out letter by letter are "held as proposed until a source or the owner confirms them"; (3) yes, Meesam reads the goods from an uploaded certificate. Ruling (2) replaces the ruling of 7 Dec that a reading is used as soon as it is read.
- **Built in 0176.** `print_fix.state` gains `proposed`; `print_fix.source` names what bears the reading out. In use: a name the registry printed whole in any bulletin (taken as printed there), a reading typed from the page by the lead or a System Administrator, a reading the holder confirmed. Everything else Meesam works out is a proposal: kept, shown to the holder with "Yes, that is right" / "Not right", not used for comparing. The readings made before were settled by the same rule. The console shows how many are in use by source and how many are proposals.
- **Not built yet, and why.** (a) The official list in Arabic: the list loaded in Meesam (`registry.nice_term`, about 10,800 items) has English, French and Spanish and no Arabic; the Founder's Arabic and English list has to be loaded first. (b) The certificate as a source, for the names and for the goods: the certificate reader has to give the owner's name and the goods; to be done next.
- **Narrowest readings, for the Founder.** A reading typed from the page by the lead or a System Administrator counts as borne out (he reads the bulletin page itself, its picture included). The hamza rules are proposals like the rest unless the whole name is printed whole elsewhere. A wording or a goods text has no bulletin source yet, so it stays a proposal until the holder, the certificate or the list confirms it.

### 8 Dec 2026: goods: a "?" at a whole word's edge is a lost comma (migration 0177)

- **Seen on staging (Founder's screenshot, 12:15):** after 0175 and 0176, 81 readings in use (45 borne out by a bulletin, 36 typed), 183 proposed, 111 waiting, nearly all of the waiting ones goods. UAE 447096 prints "بهاراتي? ?بيتزا? ?خبز? ?دوج?": whole words with a "?" between the items.
- **Founder ruling (8 Dec 2026):** "Yes: in goods, a ? at the start or end of a word is read as a separator when the word without it is one the registry prints whole." Built: such a "?" becomes "،" in the goods as read; the word is not listed as damaged and nobody is asked; a goods text that lost only commas has no line. The console's list is now of the names waiting for the lead; goods waiting for the list or the certificate are counted apart, nothing to type.
- **The list of goods in Arabic and English.** The Founder: it "should be in Meesam Doc's", a folder on his Desktop. The folder is not connected to this chat yet (the prompt was not answered). His earlier upload of the 13th edition list (273 pages, English and Arabic) had Arabic that could not be read out of the file's text, letters going missing; loading it will need the pages read as pictures or a cleaner file.

### 8 Dec 2026: the e-mail printed with each mark (migration 0178)
- **Founder rulings (8 Dec 2026):** "I need to add the emails with each mark, if available in the bulletins"; then: stored as its own field; updated and corrected by staff and admin; never exported by other than him; an owner or an agency sees only the e-mail it used to create its Meesam account; when a different e-mail is used for the same mark it is linked in Meesam and the owner or agency cannot see it.
- **Built:** `watch.mark_email` keeps the e-mail found in the address an entry prints (`printed`) and, beside it, what the watch operations lead or a System Administrator types (`corrected`); the print is never rewritten (rule 13). Filled when an entry is stored or read again and for the marks already held, only where the re-use register allows deriving. On the staff page "Marks printed under one name", an opened mark has one field for its e-mail. On a trademark's Mark tab the account sees the e-mail only when it equals the e-mail of the account's first user.
- **Narrowest readings, for the Founder (RULING NEEDED):** (1) "staff and admin" is taken as the watch operations lead and System Administrators; a publication reviewer neither sees nor corrects. (2) "what they used to create Meesam account" is taken as the e-mail of the account's first user, not of every user of the account. (3) No export exists; how Meesam knows the Founder for an export is open, since no role names him. (4) What the stored e-mails are for is not stated; Meesam sends nothing to them and rule 13 (no first contact citing a publication, no selling of contact lists) is unchanged.
- **Goods list:** the ministry's 2026 list (273 pages, 10,048 items, Arabic and English) was found whole in the Founder's Downloads folder; the Arabic cannot be read from the file's text and was read from the page pictures in a scratch folder outside this repository (about three lines in four with high certainty). Not loaded yet.

### 8 Dec 2026: an e-mail broken by a space (migration 0179)
- **Seen on staging (Founder's screenshots, 14:37):** a name with 98 marks prints "lama.qousi@e pg.ae" in its address and the E-mail line was empty: the bulletin's line turns inside the e-mail and leaves a space. An agent with 13,960 marks shows no address at all, which is as the registry prints: an address is printed only for a name that filed for itself.
- **Built:** the reader takes a whole e-mail first; failing that it joins one space beside the "@" or inside the name after it. Used everywhere the printed e-mail is read (the contact card, the name proposals' fingerprint, the e-mail of each mark); the marks already held are read again. A joined e-mail is Meesam's reading of the print; the address stays as printed and the lead or a System Administrator can correct a mark's e-mail.

### 9 Dec 2026: an automatic check that every wording a page asks for exists
- **Why:** on 2 Dec 2026 a page failed because it asked for a wording that was not in the language files. The Founder's plan line: "Automatic check that every wording a page asks for exists (no repeat of the 2 Dec page error)".
- **Built:** `packages/i18n/scripts/check-messages.mjs`, run first in the `node` job of CI, so a missing wording stops the deployment. It checks that every language file has the same keys as English, that the {placeholders} of a wording are the same in every language, and that every key the code asks for exists: `t("…")` exactly, a key built in part at run time against at least one wording that fits, and keys written inside a choice. On its first run: 2,919 wordings in 2 languages, 2,775 places in the code, nothing missing.
- **What it does not see:** a key built wholly at run time (for example from a value in the database), and a wording asked for under a name other than `t`. A run-time part that takes a value with no wording of its own (a new stage or state added in the database, say) is not caught either.

### 9 Dec 2026: the pilot's scope, ruled by the Founder
- **Out of the pilot, to add later:** other registries (the UAE only); the payment provider and AED 100 at filing (the pilot is free); quotes, the agency directory and the AI assistant; bulletins downloaded by themselves (the UAE relay; the UAE stays collected by hand). The filing request was set aside on 29 Nov. The list is kept on the tab "After the pilot" of the go-live plan workbook.
- **In the pilot:** words inside logos and likeness of meaning ("Yes. Calculate the approximate cost for each issue"); the staff test tools, kept "for System Administrators"; the part-time reviewer under option (a) (he proposes name decisions, the Founder approves); error alerts and an uptime check.
- **Estimated cost of the AI readings for one UAE issue of about 1,200 marks** (provider's list prices on 9 Dec 2026: Haiku 5.5 USD 0.10 in and 0.50 out per million tokens, Sonnet 5.5 USD 2 and 10; pictures taken at 600 tokens each, 1,600 at most): words inside logos about USD 0.10 with Haiku (0.05 to 0.25) and about USD 2 with Sonnet (1 to 4.50); meaning about USD 0.04 with Haiku and about USD 0.80 with Sonnet. An estimate, not a measurement: the run card of the first issue gives the real figure. The gates `rules.logo_words.wider` and `rules.meaning.wider` are unchanged: they open only on the Founder's word after he has seen that figure.
- **RULING NEEDED:** "keep for System Administrators" is read as: on production the Test bench and the UAE pairs page open for System Administrators only. Today the watch operations lead (and, for UAE pairs, a publication reviewer) open them too; whether that stays so on staging, and whether the lead keeps them on production. Not built yet.

### 9 Dec 2026: the AI readings may run on every issue (migration 0180)
- **Measured on staging (Founder's screenshots, 06:17):** UAE issue 355 with Haiku 5.5. Words inside the pictures: 855 of 855 read, wording found in 820, 107 requests, 159,790 tokens sent and 85,697 received, 562 s, 0 alerts; about USD 0.06 at the provider's list prices. Meanings (read 5 Dec): 1,114 of 1,114 read, a meaning in 531, 28 requests, 24,211 sent and 139,764 received, 626 s, 0 alerts; about USD 0.07. The same work with Sonnet 5.5 would be about USD 2.60 for both. The cards showed no money figure because `AI_PRICES_USD_PER_MTOK` is not set on staging.
- **Founder's word (9 Dec 2026): "run wider".** Recorded as a new `engine_config` version: `rules.logo_words.wider` and `rules.meaning.wider` are true. It travels to production with the next update, since he ruled both readings in the pilot the same morning. A reading still never starts by itself.

### 9 Dec 2026: the staff test tools on production
- **Founder's ruling (9 Dec 2026, "for both"):** the Test bench and the UAE pairs page are kept on production for both System Administrators and the watch operations lead. Nothing is hidden, so nothing is built for it.
- **As the code stands:** the Operations Console opens for the watch operations lead and publication reviewers; the bench is run by the lead; UAE pairs are judged by the lead or a publication reviewer (ruling of 4 Dec). A System Administrator who is not also the lead cannot open the console.
- **RULING NEEDED:** (1) whether a System Administrator who is not the lead should open these two pages (needs building); (2) whether a publication reviewer keeps the UAE pairs page and the read-only view of the bench on production.

### 9 Dec 2026: sign-up with an address that already has an account (test 6 note)
- **Founder's note on test 6:** signing up with an address he had used before, he received no note that the address has an account. **His ruling (9 Dec 2026):** the address is sent an e-mail saying it already has an account and how to log in, and the page says an e-mail has been sent to the address.
- **Before:** the sign-up form answered "An account with this e-mail already exists", which told any visitor who is a customer. (In his test the earlier account had most likely been removed with the test data, so a new one was created.)
- **Now:** the form gives the same answer for a new and a known address: the "Check your e-mail" page, whose wording covers both. A known address receives "You already have a Meesam account" with the login link and the forgot-password link, at most three an hour; no account is created or changed.

### 10 Dec 2026: the ministry's lists of goods and services, Arabic and English (migration 0181)
- **Founder (10 Dec 2026):** "Start next steps and read the 10th edition. Keep the goods and services in Meesam, we will use them in the future." The two files are in his folder "Nice classification" (13th edition, 2026, 273 pages; 10th edition, 2017 copy, 244 pages); both are whole. The copy in "Meesam Doc's" that stops at exactly 16,777,216 bytes is a cut copy, not a damaged original.
- **How they were read.** Both files draw every Arabic letter but label the letters wrongly, so copying their text gives wrong words ("أن يمو" for "أنتيمون"). Each letter shape (291 in the 13th, 140 in the 10th) was given its letter from the lines already known: for the 13th from a reading of the page pictures, by vote over thousands of words, the last 60 shapes by eye from their words; for the 10th from the lines it shares with the 13th. The file's own letters were then read, each row bounded by the table's ruled lines. 13th: 10,042 lines, 9,492 confirmed by the picture reading, 546 from the file's letters alone, 2 set by hand, 1 from the picture, 1 with no Arabic printed (090940). 10th: 10,786 lines, 10,783 read, 3 with no Arabic. The work files stay outside the repository; only the lists' rows are in the migration, as the English list was in 0023.
- **In Meesam:** both lists as issued (`registry.nice_list_item`); the Arabic of the list in force; the lists' words as words printed whole; and the list as a source for goods readings under "no source, no correction": a whole item must read as an item of a list, not merely contain its words.
- **Open:** (1) no re-use basis is recorded for holding the ministry's Arabic translation; (2) terms whose English changes on 1 Jan 2027 have no Arabic for the new wording; (3) the 546 lines read from the file alone have one reading, not two; (4) goods shown to accounts are still the print.

### 10 Dec 2026: why the list settled few goods lines, and a view of a looser rule (migration 0182)
- **Seen on staging (Founder's screenshot, 06:31):** names waiting 0; in use 96 (45 by a bulletin, 48 typed, 3 by the list); proposed 159; goods waiting 36. The list bore out 3 goods lines.
- **Why so few:** the rule in force asks that the whole item printed with a "?" read as an item of a list. Applicants write most goods in their own words, so an item seldom equals a list item, even when each of its words is on the list.
- **Founder: "Show me examples if the rule is loosened".** Built as a view on Operations Console → Reading ("Goods: see what a looser rule would accept"): the proposed goods lines, each damaged item as printed and as read, with the answer of the rule in force and of a looser rule (every word of the item is a word of a list), and the words no list has. The watch operations lead and System Administrators only. Nothing is accepted by it; loosening the rule itself needs his ruling.

### 10 Dec 2026: goods written as the list writes them (migration 0183)
- **Seen on staging (Founder's screenshots, 09:11 to 09:14):** 63 proposed goods lines; the rule in force would accept 0, the looser rule 11. In them: "معالجة النفا?ات" read "النفاات"; "إدارة ا?عمال" read "اعمال"; "ا?دارة العقارات" read "ادارة"; "الكفا?ت" read "الكفات". The rule "a ? after an alef is its hamza" had been applied to every such "?", where the "?" is sometimes a lost letter (النفايات), sometimes a lam-alef written as one sign (الأعمال), and the reading dropped the hamza the list writes.
- **Founder's ruling (10 Dec 2026):** "if you read any description that is the same as the classification with a wrong spelling, correct it; if anything is not in the classification keep it as it is."
- **Built:** an item of the goods printed with a "?" is looked for in the two lists with each "?" read as nothing (a hamza after an alef) or as one of the signs known to be lost; when exactly one item fits, the item is written as the list writes it. Otherwise it is kept as printed. The looser rule ("every word is in the list") was not adopted: he ruled the other way.
- **Not changed:** names and wordings still use "a ? after an alef is its hamza"; the same misreading is possible there where the "?" is a lam-alef (RULING NEEDED before changing it, since it touches what the watch compares with).

### 10 Dec 2026: a "?" in goods is most often a lam-alef (migration 0184)
- **Seen (Founder's three screenshots, 09:37 to 09:40):** the class 9 heading as the ministry writes it ("الأجهزة والأدوات العلمية والبحثية والملاحية والمساحية …"), the same text in bulletin 312, page 334, for 438856 ("ا?جهزة وا?دوات العلمية والبحثية والم?حية …", "آ?ت تسجيل النقد", "ل?جهزة"), and Meesam's reading of it ("اجهزة وادوات … واشارة … وانقاذ").
- **What it shows:** that text prints "وأجهزة وأدوات" whole, so its hamza prints; the "?" in "ا?جهزة" is the lam-alef the registry writes as one sign (لا، لأ، لإ، لآ), and the word is "الأجهزة". The rule "a ? after an alef is its hamza" gave a wrong word there. In another text ("تا?جير", "الا?راضي") the "?" is the hamza. The same text tells which: where a hamza on an alef is printed whole, a "?" after an alef is not that hamza.
- **Built:** each damaged word of the goods is looked for among the words of the two lists under these readings and written as the lists write it; a word of no list is read by the rules as before. The proposals already stored were read again. When a reading is put in use is unchanged (an item of a list, a source, or the holder).
- **Open:** (1) the class headings themselves are not in Meesam; the two lists hold the alphabetical items only. (2) Names and mark wordings still use the hamza rule alone (RULING NEEDED before changing what the watch compares with).

### 10 Dec 2026: lost marks around whole words, and the Arabic class headings (migrations 0185, 0186)
- **Seen (Founder's screenshots, 10:04 to 10:08):** the class 30 heading in the ministry's list; bulletin 317, page 511, for 447096, printing "?شوكولاتة?؛ ?خبز? و?كعك?؛ ?شطائر (سندويشات)?؛ … [?سندويشات?]؛ ?بيتزا?؛"; and Meesam's waiting list asking a person to type "و?كعك?".
- **0185:** such a "?" is a mark the registry wraps round a term and cannot print. It is read as nothing where a separator or a bracket follows, and as one comma where two wrapped terms follow each other with only a space (0177 gave two commas there). The word must still be one printed whole somewhere; a "?" after an alef is left to the word reading.
- **0186:** the class headings stand in the same file as the ministry's list; all 45 were read from the file's own letters and are kept in Arabic (`registry.nice_class.heading_text`). Nine slips of the reading were set right by hand against the page (a space inside a word, a missing space, "الهارات" for "البهارات", one semicolon). A goods text that is a part of a heading is now written as the heading writes it, and the headings' words count as words of the lists.
- **WIPO's files (Founder: "download all needed files for Meesam in the 3 languages" from wipo.int/classifications/nice/en/ITsupport/Version20270101):** not done. This workspace's network settings do not allow www.wipo.int, and the page read through the web reader shows no file links. The English of the headings in the ministry's file loses letters at the column's edge, so it was not loaded either. Needed from the Founder: either the host allowed in his settings, or the files saved to a folder Claude can read.



### 10 Dec 2026: WIPO's class headings and notes in three languages (migration 0187)
- **Founder:** he saved WIPO's files of the Nice Classification, 13th edition, version 2026, in "Nice classification" (ncl-20260101-en.zip, -fr.zip, -es.zip, the two revision files and the two information files) and is "still searching for the Arabic version".
- **What the archives hold:** per language, 45 files of the list by class, one file of the whole list, and one "classheadings" file (the 45 headings with their explanatory notes); the Spanish archive also holds the pairs with English and French. No Arabic.
- **Loaded:** the 45 headings and 45 explanatory notes in English, French and Spanish. The list itself in the three languages was already held from WIPO's revision file (0023). The Arabic in Meesam is the UAE ministry's: the list (0181) and the headings (0186); no Arabic explanatory notes are held.
- **Not loaded:** the files are the 2026 version; the address he first gave was the 2027 version (in force 1 Jan 2027). The 2027 list is already held from its revision file; the 2027 headings and notes are not, and may differ in a few classes.

### 10 Dec 2026: the 2027 version of the classification's texts (migration 0188)
- **Founder:** "I just downloaded 2027": four archives of WIPO's master files for the 13th edition, version 2027 (in force 1 Jan 2027): the texts (en, fr, es), the top structure, the fixed texts and the general remarks.
- **Loaded:** for 2027, the 45 headings (with their items), the 45 explanatory notes and the general remarks, in English, French and Spanish; and the 2026 texts already held are set beside them, each under its version (`registry.nice_class_version`).
- **2027 against 2026:** the words of the class 9 heading change (English and French; five headings in Spanish), and the notes of about fifteen classes gain or change an item. In WIPO's 2027 file a heading is a list of items with no punctuation between them; Meesam joins them with "; ", so a comma of the printed heading may read as a semicolon.
- **Not loaded:** the top structure and the list's texts (the 2027 list is held already from its revision file, 0023); the fixed texts (WIPO's own page labels), except the two labels used in the notes. There is no Arabic for 2027: the ministry's list is the 2026 one.
- **Open:** which version a page shows on and after 1 Jan 2027 is not built; nothing reads these tables yet.

### 10 Dec 2026: Türkiye's goods and services list in Turkish (migration 0189)
- **Founder:** "I just added files in Turkish": "2026 Sınıflandırma Tebliği Mal Ve Hizmet Listesi.pdf" (27 pages) and "Mal ve Hizmet Sınıflandırma Listesi_2024.doc" (the 2024 communiqué with its annexed list).
- **What they are:** the Turkish office's own list: for each of the 45 classes, the groups of goods or services an application in Türkiye is written with. It is not a Turkish translation of WIPO's alphabetical list, and its groups carry no basic numbers.
- **Loaded as issued:** 2026, 337 groups; 2024, 335 groups. Eleven classes differ between the two (1, 7, 9, 10, 11, 12, 17, 21, 25, 35, 41). The articles of the 2024 communiqué (its legal text) were not loaded, only the list.
- **Use:** none yet. Other registries are out of the pilot (ruling of 9 Dec); the list is kept for when Türkiye's bulletins are watched, where published goods follow these groups.

### 10 Dec 2026: published goods in the official list's other languages (migration 0190)

Founder, 10 Dec 2026: next to the trade mark, small buttons, one per language; a French owner or agent whose mark was
published in Arabic clicks FR and reads the goods and services in French, "using the official list. Not our
translation". On an alert's "Goods or services as published" and on a trademark's Mark tab, the buttons "As
published", EN, FR, ES show each item of the published goods in the official list's own wording of that language: the
item is found in the ministry's Arabic lists (13th edition of 2026 first, then the 10th), which gives its basic number,
and the wording is that number's term in WIPO's list in force. An item that is in no list stays as published and is
marked so; Meesam translates nothing here. Open: Arabic as a language to read into (for bulletins of other
registries), and the lists of other Arab registries where their Arabic differs from the UAE ministry's.

### 10 Dec 2026: the certificate as a source for a reading (migration 0191)

Founder ruling of 8 Dec 2026 ("no source, no correction"; the issued certificate is one of the sources). When a
certificate is read, the owner's name and the goods it prints are kept with the reading. Where the registry printed the
same number's applicant, wording or goods with a "?", Meesam looks for each damaged word in the certificate's own text:
when every damaged word is found, the reading is in use with the source "certificate" and the holder is not asked.
Where Meesam already holds a whole proposal and the certificate says something else, nothing is decided by Meesam: the
line goes to the lead, who sees "The certificate of this number reads" beside it on the Reading page. The certificate
must carry the record's own number. The registry's print and the trademark record are not changed. Ruling needed: a
certificate uploaded in one account bears the reading out for every account holding that number, as the holder's "Yes,
that is right" already does.

### 10 Dec 2026: two corrections to Türkiye's 2026 groups (migration 0192)

Comparing the office's 2026 list as held with the Turkish-English sheet of the Founder's Turkish agent showed two
slips in Meesam's own copy, both from the way the office's PDF is set: class 12's first group was cut in two at a page
turn, and class 41's first two groups were joined. Both are corrected; the office's wording is unchanged and the list
still has 337 groups. The agent's sheet itself is not loaded: its English is the office's 2017 translation for about
211 groups and the agent's own for the rest, and waits for the Founder's ruling.

### 10 Dec 2026: Türkiye's class 41 as the office's page shows it (migration 0193)

The Founder's screenshots of the office's own page for the 2026 list show class 41 with 7 groups, the first one
holding education and symposiums together. Migration 0192 had made them two on the strength of the 2024 file; that part
is taken back. The page also confirms the office's wording of 09.12, 35.05 (with its blank and note), 37.01 and 45.10
as Meesam holds them. The 2026 list has 336 groups, not 337.

### 11 Dec 2026: e-mails for the Contact form and for feedback (migration 0194)

Found by the Founder in scenario 1: the Contact form saved a message and sent no e-mail to anyone. Now (his word,
"build both"): the person who wrote receives "We received your message" with the topic, in fixed wording that never
repeats the message; and Meesam's System Administrators receive "A new message waits in Feedback", for a Contact
message and for a feedback note from a signed-in user, with the topic and a link, never the writer's name, address or
words. A failed e-mail does not undo the message, which is kept as before.

### 11 Dec 2026: a reset link opened while signed in as another account (migration 0195)

Found by the Founder in scenario 2: a password-reset link for account B, opened in a browser signed in as account A,
showed the reset form, changed B's password and then opened A. Now the reset page first asks whose link it is. If it
belongs to another login than the one signed in, it changes nothing, says "This link is for another account" with the
address this browser is signed in as, and offers "Log out and continue", which returns to the same link signed out.
As a second line, a reset completed while another login is signed in signs that login out. Also that day: the address
typed on the login page is carried to the reset page, which says that no e-mail was sent yet; in e-mails the button
sits where the text points and other links can be pressed.

### 11 Dec 2026: a document of another number is not mixed into an entry

Found by the Founder in scenario 3: an entry begun with application number 488234 (the by-number form), then given the
registration certificate of 485272, kept the name, class and dates published for 488234 and added the registration and
expiry dates of 485272: one record made of two marks. Cause: a reading only filled the fields still empty. Now, when an
entry already holds a number and an uploaded document states numbers of its own, none of which is the entry's, nothing
is taken from the document. The certificate step says so, with both numbers, and offers two ways out: "It is for
<document's number>: use this document" (the entry starts again from the document; who manages the mark and its client
stay) or "Keep <entry's number> and remove this document". Advisory, as rule 6 asks: the user decides.

### 11 Dec 2026: a backup e-mail address for each login (migration 0196)

Founder: "for each e-mail in Meesam a backup e-mail is requested, for the case of a bounced e-mail from the main
address, used only for notifications and alerts". Until now Meesam did not notice a bounce at all. Ruled the same day:

1. Every login has its own backup address (each user of an account, staff logins too).
2. It is asked at sign-up and on Settings and is not required; until it is given the Dashboard asks for it.
3. It must differ from the main address; a note is shown when both are on one domain.
4. It is used only after the link sent to it was pressed (seven days, single use).
5. It is used only when the main address bounces. The worker asks the e-mail service every ten minutes which addresses
   it has stopped delivering to; a send refused for that reason marks the address at once. The backup is told once,
   with the subject of the message that came back; from then on Meesam's e-mails for that login go to the backup, each
   opening with a line that says why, and Settings and the Dashboard say so. "My main address works again" takes the
   mark off and asks the e-mail service to deliver to the address again.
6. Option B: while Meesam itself has recorded the bounce, the reset link and the sign-in code go to the confirmed
   backup too. In every other case the backup is never used for signing in.

Not built: a way to change a login's main address (today the account's administrator removes the user and invites the
new address; a single-user account cannot). Also that day, the worker's e-mails (alerts, reminders, bulletin news) got
the layout the web's e-mails received in the morning: the button where the text points, other links pressable.

### 11 Dec 2026: one number per mark at the UAE; the way to activation (migration 0197)

Founder, scenario 3: "Why am I asked for a registration number?" and "I couldn't find how to activate". The UAE prints
the application's number on the certificate, so the profile now says so (`rules.numbers.one_number`) and the advisory
check asks for no second number. To be confirmed by the Founder as a fact of the registry. The Portfolio line of a mark
that is not active links to the note that lists what it still needs, and the empty image box says it is needed.

### 11 Dec 2026: the mark's image from three sources (migration 0198)

Founder: "The image can be taken from 3 sources, Meesam uses the best one: image added, bulletin, certificate."
Built: the holder's own image is always the one in use. Where there is none, Meesam takes by itself the better of
the picture inside the mark's certificate (taken out of the file as it is) and the picture the registry printed,
the one with more picture points, the certificate's when equal; it is filed as IMG, marked with its source, and the
page says where it came from. This replaces the button of 30 Nov ("Use this picture") as the usual way; the button
stays for the case where the automatic step found nothing. Tried on four UAE certificates of the Founder's own:
three (MILPA, IBEX, ohne) give one clean picture; one in another layout gives none, and nothing is guessed. Which
pictures of a certificate are the office's own is profile data (`rules.certificate.picture`). The web image now
carries poppler-utils. When it runs: after a certificate is read, and when a trademark with no image is opened by
someone who may edit it.

### 11 Dec 2026: a poor copy of a certificate is not read (test 22)

Founder's test 22: a blurred, tilted copy of the IBEX certificate (489254) was read with class 42 for 43 and with the
filing and expiry dates two months early, shown as values to review with no word that the copy was poor. Now the
reader first judges the copy itself (`legible`); where it says the copy is poor, the entry takes nothing and asks for
a clearer copy, and the certificate counts as "unclear" for activation. A single value the reader is not sure of
(below `CERT_READ_MIN_CONFIDENCE`, 0.8) is no longer filled in the entry either, as was already the rule at activation.

### 11 Dec 2026: three requests from the Founder's testing (migration 0199)

1. "After I added a certificate, I didn't see the options of selecting different languages for the products and
   services." The buttons existed only inside the closed box "Goods and services as published". They now also stand
   at the top of the "Classes and goods" panel and show the record's own goods, class by class, in the official
   list's wording (the same function, `watch.fn_goods_official`; still never a translation by Meesam).
2. "Add option of dropping screenshots in the feedback." Up to three pictures (PNG, JPG, WebP; 5 MB each) dropped,
   chosen or pasted on the Feedback page of a signed-in user; kept in the documents bucket, seen by System
   Administrators on System Admin → Feedback. Not on the public Contact form.
3. "Keep Facebook link visible and accessible in every page, not at the bottom." Read as the Feedback link (Meesam
   has no Facebook link): it now stands in the top bar of every signed-in page, owner, agency and staff, and carries
   the page it was pressed on. It also stays in the footer.

### 11 Dec 2026: a white background by choice (migration 0200)

Founder: "option of changing the background colour for the user to select either the current default or normal
white"; ruled per login, staff pages too. Settings → Appearance. White changes the page and panel backgrounds and
the lines only; the public site and the pages before sign-in keep the default. Found while building: the design
tokens also carry a dark set that follows a device set to dark; the white choice is a light look on any device.

### 12 Dec 2026: an account not confirmed in time is removed (migration 0201)

Founder: "If not confirmed within the time mentioned in the e-mail the account is deleted." The time is the life of
the confirmation link (24 hours; a link sent again starts its own). Every hour the worker removes the accounts still
waiting for their e-mail confirmation that hold no good link: the account leaves the staff's list and its address can
sign up again; the rows are kept with the date and the reason, as for a removed user. The confirmation e-mail and
the "Check your e-mail" page now say so.

### 12 Dec 2026: a date typed on the Certificate tab that the certificate does not show (scenario 4)

Founder: "When I changed the expiry date it accepted it on screen, but in the next step and the certificate
information the one on the certificate showed." The Certificate tab saved the typed date and said "saved"; the next
step put the certificate's date back without a word. Now, on a mark that is not active and whose own certificate was
read, a date typed there that differs from the certificate's is treated as the correction it is (ruling of 28 Nov):
checked, then accepted or held, with the same note and e-mails as "Something is not right? Send a correction".
The record keeps the certificate's date meanwhile. An active mark's dates are typed as before.
The same day the Founder showed where he had typed the date: on the entry's "Review and accept" page (Oro Selekt,
462101: expiry typed 01 Oct 2030, certificate 01 Oct 2035). That path too replaced the typed date silently when the
trademark was created. It now opens the same checked correction; a held one is said on the new trademark's page and
by e-mail, and is listed on System Admin → Certificates.

### 12 Dec 2026: two findings from scenario 5, step 4

1. Confirming a check on a trademark's page ("Confirm as correct") answered with a bare error page (HTTP 500): the
   note reached the database without its type. Fixed; a failure now returns to the page with a note.
2. Latin letters typed as the Arabic wording were kept as Arabic with no word. A new advisory check, `wrong_script`,
   says so on either wording box; it never blocks saving (rule 6).
Still open: a mark that is not active has no place to add a publication date left out at entry (its Timeline tab
appears only after activation).

### 12 Dec 2026: the reading shown beside a misprinted applicant (scenario 5, step 11; migration 0204)

On "Other applications of your marks" a line printed "واحات ل?ستثمار ش.ذ.م.م" showed its "?" and nothing else, although
Meesam already read the name and had matched the line by that reading. The print is never rewritten (rule 13), so the
column still shows the name as printed; under it the page now shows "Read by Meesam as: …" where a reading is in use
(`watch.fn_same_mark_others.applicant_read`). No new ruling; the rules of 8 Dec ("no source, no correction") decide
whether a reading is in use.

### 12 Dec 2026: no alert for the account's own other application; "Account Settings" (migration 0205)

Founder ruling, 12 Dec 2026 (scenario 5), option A: where the registry printed a mark with the same applicant and the
same wording as a mark the account holds, the watch raises no alert; the number is shown only under "Other applications
of your marks". One trigger on `watch.alert` applies it to every comparison (words, pictures, words in a logo, meaning).
Alerts of this kind already raised and still new were taken off. The side menu item and the page it opens are now both
called "Account Settings" (was "Account").

Open, his words: "should we show all? we have to think of this" about the Publications page (which issues an account
may see once a source is switched on). No change until he rules.

### 12 Dec 2026: the Publications page narrowed (migration 0206)

Founder rulings, 12 Dec 2026: "should be narrow"; option C; "only show which page the mark is on". An account now sees
the issues still inside the opposition period (from the registry's profile) and any older issue that concerns it: one
of its active trademarks printed in it, one of its watch alerts from it, or a notice about its trademark. For each of
these Meesam shows the file and the page. The download of the registry's whole file by an account is removed
(`/api/publications/[id]` deleted); the page links to the registry's own publications page instead. This replaces the
"download each file as published" of the ruling of 26 Nov 2026. Staff downloads in the Operations Console are unchanged.

### 12 Dec 2026: Publications shows the page itself (migration 0207)

Founder, on seeing 0206: "I thought the publications will show the page that are in related". Beside each of the
account's own trademarks and alert marks on the Publications page there is now "See the page": the bulletin page(s) on
which that mark is printed, cut by the worker as for the reviewers, opened in a new tab. Never the whole file, and only
for a mark on the account's own list. A notice (registration, renewal and the like) has no cut page yet and keeps its
file name and page number.

### 12 Dec 2026: the page of a notice on Publications (migration 0208)

Founder: "add related pages in issues 350 and 332". A "Notice about your trademark" line now has "See the page" too:
the worker cuts the page(s) the notice is printed on and the account opens them, as for a mark. The line also shows the
trademark's own name instead of a dash, and a notice is listed only for a trademark that is active and not removed.

### 12 Dec 2026: goods beside the official list, arranged as a table

Founder: "Information in second screenshot should be arranged". The items under the language buttons were a loose list
(one item on one line, the next on two, notes beside or under the text). They are now one table with the same three
columns on every row: the item as filed or as published; its wording in the official list in the language chosen, or
the short mark "registry's own wording" / "part of the class heading"; and the item's number. The long explanation is
said once, under the table. Nothing about what is matched has changed.

### 12 Dec 2026: the parts of a class heading beside their official wording (migration 0209)

Founder: the table under the language buttons showed only "publicité" in French while the box under it gave the whole
French heading; the purpose of the languages is that an owner reads, in the official wording of his own language, what
the goods of an Arabic certificate or publication are. Findings while building:
- The certificate's four parts of class 35 follow the heading in force until 2020 (NCL 11-2018: "Advertising; business
  management; business administration; office functions"); today's heading has three parts.
- No official Arabic text carries the registry's four-part wording: the ministry's own lists (10th edition and the
  13th of 2026) give the heading as one joined phrase. So an Arabic part cannot be proved word by word.
- Pairing by position on the number of parts alone is unsafe: 32 of 45 headings differ between 2018 and 2026, often
  with the same number of parts in another order (class 3), and any four custom items would be taken for the heading.
Built instead: a wording is shown as a part of an official heading only when a person has approved that wording as that
part (`registry.nice_heading_rendering`). Class 35 of the UAE is approved by the Founder's own pairing. The 2018
headings were read from WIPO's files he downloaded (never committed as files); classes 5, 29 and 45 wait for a clean
reading of the Spanish file. Open: a console page where the watch operations lead approves the other classes'
renderings; the headings of other editions; Turkish and further languages (parked by the Founder until this page is right).

### 12 Dec 2026: each office has its own wording of the list (Founder ruling, option B)

Founder: "Did you noticed that each registry has it's own translation not the WIPO"; "Go for B and we will add more
languages in the future". Recorded as a rule (CLAUDE.md, rule 13): a wording is held and shown with its office; for a
language, the office of the owner's own country where held, otherwise that language's default office.
Files he downloaded (read, not loaded, never committed as files):
- German Patent and Trade Mark Office, 13th edition, version 2026: lists by class and alphabetical, class headings with
  notes; 10,124 distinct basic numbers.
- Japan Patent Office, 13th edition, version 2026, English beside Japanese with similar-group codes: 10,123 distinct
  basic numbers.
Terms of use as found: the JPO site's terms require the source to be cited when its content is used; no statement on
re-use was found on the DPMA pages read (the classification page and the imprint); WIPO asks that its copyright be
acknowledged where the Nice Classification is used on a site. Loading waits for the Founder's word after these facts.
Turkish: no downloadable numbered list found; WIPO's Madrid Goods and Services Manager (an online tool) is the only lead.

### 13 Dec 2026: German and Japanese wordings loaded, each under its office (migration 0210)

Founder: "load" (13 Dec), on the ruling of 12 Dec (option B). Loaded from the files he downloaded from the offices'
own sites (never committed as files): the German Patent and Trade Mark Office's lists by class, 13th edition, version
2026 (10,124 basic numbers, 10,337 wordings, 45 class headings) and the Japan Patent Office's "Alphabetical List in
Japanese Translation with Similar Group Codes", 13th edition, version 2026 (10,123 basic numbers). Checks made while
reading: the Japanese file prints every item twice (alphabetical and by class); the two readings were made separately
and agree on all 11,265 index-and-number pairs. German and Japanese cover the same numbers but one (020051, absent
from the Japanese file). Where a number has several wordings they are joined by " / ". The Japanese file's wordings
in ［］ marked "*" are kept as printed; their meaning in JPO practice is not explained here.
On the page: DE and JA buttons beside EN, FR and ES; a "Source:" line under the table names WIPO or the office, with
its page. Terms of use as found on 12 Dec: JPO asks for the source to be cited (and for a note where content is edited:
the line says "arranged by item number by Meesam"); nothing on re-use was found on DPMA's pages read. Not loaded: the
Japanese class headings (a two-column bilingual layout, to be read with care) and the 2018 headings of both offices.

### 13 Dec 2026: calendar, from scenario 5 step 6

Founder, after subscribing the feed in Outlook (step passed): "Many people using Google calendar, or Samsung calendar,
Apple calendar, let's offer other options"; "why I have to select the dates one by one and some don't have an option to
add? why not add all at once to avoid missing dates".
- Account Settings, Calendar feed: when the link is shown, one button per calendar (Google Calendar, Apple Calendar or
  another program, Outlook.com, Outlook of Microsoft 365), and a line for Samsung Calendar (it shows the calendars of
  the Google account). The buttons hand the feed link to the calendar chosen; nothing else.
- A trademark's "Next dates": "Add all N dates to my calendar" gives one file with every open date of the mark,
  reminders included (`/api/calendar/record/[id]`); every dated line, reminders too, now has its own "Add to calendar";
  a line points to the feed for dates that keep themselves up to date.
Unchanged, open for a ruling: the feed itself carries the registry's dates only (open statutory deadlines of active
marks), not Meesam's reminder dates.
- Same day, from his test: the calendar buttons of the feed are one drop list with one button ("My calendar": Google,
  Apple, Outlook.com, Outlook of Microsoft 365, another program), Apple apart from the other programs
  (`components/CalendarPicker.tsx`); a line says how the dates are removed (remove the subscribed calendar or switch the
  feed off); under "Add all dates" a line says the file is a copy the holder removes in the calendar himself.
- Same day, his rulings ("I think we should rearrange the calendar feature, it's critical for the reminders"; "Yes I
  do. And the feed carry the reminder dates as well"; "Keep both"): migration 0211. Account Settings "Calendar": the
  login chooses its calendar once, one main button puts the dates in it (makes the link, then "Add to <calendar>").
  The feed now carries Meesam's reminder dates too. A mark's "Next dates" says whether its dates are in the calendar
  through the feed and when the calendar last read it; "Add to calendar" on one date opens Google's or Outlook's own
  new-event page, filled in, for a login that chose one of them, else a file; the file of all dates stays as a small
  link. Dashboard, "Next dates" and Account Settings warn when no calendar has read the feed for 7 days (2 days after
  the link was made). Not tried from Meesam yet: the add pages of Google and Outlook.
- Same day, scenario 5 step 8: he could not find the registry's notice on a trademark (it sat on the Watch tab).
  Founder: "Yes show it on the mark's Overview". The panel "From the registry's bulletin" now sits on the Overview,
  and only there.
- Same day (migration 0212): Founder, on the registry's table page of issue 332: "Instead of the list page add the
  publication page that has oro selekt in it, and keep it with the documents page since we already has it". A
  trademark's Documents tab now lists, under "From the registry's bulletin", the page the registry printed the mark on
  (`watch.fn_record_publication_pages`); it opens the cut page Meesam already keeps and nothing is copied into the
  vault. Unchanged and asked of him: whether the table page of a registration notice should still open from Publications.
- Same day, scenario 5 step 11: adding the other applications of the same mark stopped at "Match your columns", which
  shows one example row, so he took it that only class 32 was added. The file is Meesam's own: the matching step is
  now skipped and the page opens on "Review and load" with every row listed (`lib/sameMark.ts`).
- Same day: "Select all" above the tick boxes of "Other applications of your marks" and of an agency's own marks in
  the bulletins (`components/TickAll.tsx`; Founder: "add 'select all' on top of the tick box's").
- Same day: the side menu's trademarks carry their class ("Class 29"), and marks of one name stand together, the
  lowest class first (Founder, after three "Oro Selekt" lines appeared: "add the class next to each so I know which is
  which, and when you list them put the lower class number on top"; `listNavMarks`, `groupSameNames`).
- Same day, scenario 6 step 3: an issue whose number was stored with Arabic words ("نشرة العلامات التجارية العدد 350")
  scrambled the line "Published by AE, issue …, 15 Sept 2026" on an alert. The issue number is now set apart from the
  text around it (Unicode isolates) on the alert and on the trademark's notices. The stored number itself is unchanged.
- Same day (migration 0213), scenario 6 step 4: the published goods of older issues still carried Meesam's reading
  fault "امآ" for "الأ" ("إدارة امآعمال التجارية"), so their items found no official wording while the same items as
  filed did. The stored goods are corrected, the earlier text kept. Still open from the same test: the registry's
  wording of the other class headings (class 29 seen) waits for a person's approval, and the German and Japanese
  offices' 2018 headings are not loaded, so those languages show heading parts as "registry's own wording".

### 14 Dec 2026

- A trademark's "Mark and classes" tab no longer repeats the goods as published above the mark's own goods (Founder,
  on a screenshot of that block: "remove this one", after asking why the goods stand in two places on one page). The
  goods are shown once, under "Classes and goods", with the language buttons; the published page is with the Documents.
  `watch.fn_record_published_goods` stays (unused by the page). Open: a note where the published goods differ from the
  record's (rule 13's advisory note) is not shown on this tab now.
- Same day: the line "Today's heading of class N in the official list" under a mark's goods table is no longer shown
  (Founder: "remove this also"); the table's own rows carry the official wording. `registry.fn_class_heading` stays.
- Same day, scenario 6 step 5 (migration 0214): the translator gave "مجموعة الحثبور (ذ.م.م)" as "Majmouat Al Hathbour
  (L.L.C)". Founder: "مجموعة should be Group". Third version of the translator's rules for names (`translate.ts`,
  RULES 3): the name itself stays in Latin letters, the ordinary words that say what kind of business it is (group,
  establishment, trading, consultancy, the legal form) are translated. The marks of alerts already raised are
  translated again; the stored line shows until then.
- Same day, plan review. Founder's rulings: production update 1 after all 13 scenarios (22 Dec); the automatic dark
  look is kept; "The UAE never issues a separate registration number" (confirmed); "Download my portfolio" after the
  pilot has opened, documents included, any holder of the account with the mark owner's approval of each download; a
  note where the published goods differ from the record's; a way to change a login's main e-mail ("Add it"); a "?"
  after an alef may be a lam-alef ("Yes it might be"). Recorded in CLAUDE.md and the plan sheet; the last three are
  still to build.
- Same day: the browser tab shows Meesam's own mark, the two orange squares of the logo, in place of the browser's
  globe (`apps/web/app/icon.svg`; `apple-icon.png` for a phone's home screen). Founder: "change the tab mark to the two
  orange squares under meesam logo".
- Same day (migration 0215), scenario 7 step 1: an agency office that confirmed its e-mail waited under Account
  verification and no one was told ("no email to staff to activate it"). The System Administrators now get an e-mail,
  "An account waits for verification", with the kind of account and a link to System Admin; no account details in it.
- Same day, scenario 7 step 6: on a trademark's Agencies tab the panel "Add an agency" held a button that did nothing
  and the line "arrive in the next step", left from an early build, so he could not appoint an agency for one mark
  from there. The panel now says where it is done and opens the Agencies page (owners only); the appointment itself
  stays in one place, where the trademarks an agency manages are ticked.
- Same day, scenario 7 step 6: on the Agencies page the tick boxes of the trademarks an agency will manage showed
  three "Oro Selekt" with numbers only ("I don't know which one is class 35 to select it"). Each trademark now shows
  its class there and in the Portfolio table, and marks of one name stand together, the lowest class first
  (`listPortfolio` gives `classes`; `groupSameNames` is shared).
- Same day (migration 0216), scenario 7 steps 8 and 9. Step 9: an instruction sent to an office's e-mail address
  could not be sent again with the power of attorney while its invitation waited. Sending again now updates the
  waiting invitation with what is attached; no second e-mail. Step 8: Timeline lines said "Edit: appointment_record"
  and "Edit: alert" ("does not show what"); they now say what happened (an agency manages or no longer manages the
  trademark; a watch alert reviewed, dismissed, opposition recorded), a change of the power of attorney's state is
  named, and a message's author is not printed twice. Not in the Timeline yet: a cross-border instruction sent.

**14 Dec 2026, an office that does not join Meesam (migration 0217).** The Founder asked, at scenario 7 step 9, what happens when the agent does not want to create a Meesam account. Until now the invitation waited with no end, no reminder and no word to the sender. Ruled: Meesam stays the only channel, "with 3 working days reminder and end after 7 days". Built: one reminder e-mail to the office on the third working day of the trademark's registry (09:00 registry-local; the hour is configuration), the invitation ends by itself seven days after it was sent and every user of the sender's account except a Viewer is told; the Instructions page and the trademark's Agencies tab show the end date, and ended invitations are listed under "Earlier instructions" for 90 days. Engineering choices to confirm: sending again to a waiting invitation does not restart the periods; an office that has started its account (even if Meesam has not verified it yet) is neither reminded nor ended; invitations that were already waiting start their periods on the day of this migration.

**14 Dec 2026 (evening), what a waiting invitation carries.** After sending an instruction again with the power of attorney, the Founder could not tell from the page whether the invitation carried it. The waiting invitation's line (Instructions page and the trademark's Agencies tab) now says what it carries: the power of attorney and the legal request by file name, and whether there is a message; or that it carries nothing. The same day he confirmed the three choices of migration 0217 (sending again does not restart the periods; an office that has started its account is neither reminded nor ended; invitations already waiting started their periods on 14 Dec).

**15 Dec 2026, owner pass on a trademark that is not active.** At scenario 7 step 11 the Founder asked whether the agency must activate a trademark before passing it, and "what if the agent want to send it to the owner to activate and pay?". The database already allowed a pass on a trademark that is not active, and after the hand-over either side may activate it (`core.fn_my_inactive`), but the page offered no way: before activation it shows three tabs only. The Agencies tab is now offered on a trademark that is not active to the agency's administrator or Agent, with the Owner pass panel and the take-back panel and nothing else (no instructions, no office list). RULING NEEDED: confirm that an agency may hand over a trademark before it is activated, the owner then activating and paying; and whether the pass e-mail should say that the trademark still needs activating.

**15 Dec 2026, Arabic e-mails laid out left to right.** The Founder issued an owner pass with the e-mail in Arabic; in his mail program it arrived aligned to the left with the Latin names pulling the sentences out of order. The direction was written only on the `<html>` element, which mail programs drop. It is now repeated on the content cell and on every paragraph (`dir` and `direction`/`text-align`), in the web service's and the worker's `mailHtml`, and an Arabic subject that opens with a Latin name is marked right-to-left (U+200F). This touches every e-mail Meesam sends, in both languages.

**15 Dec 2026, an owner pass that goes to the wrong owner (migration 0218).** At scenario 7 step 12 the Founder took IBEX back after the owner had activated it and asked what happens to the payment and how Meesam can lower such mistakes. Facts found: a take-back leaves the trademark active in the agency's account and nothing records which account paid; no rule exists (open, on the plan for 16 Dec; a refund rule belongs in the Terms of Use). Ruled the same morning: build guards 1 to 3, and for the first "a way to know the name of the account holder and link it to the email if he is a client with the agency". Built: (1) the pass form says whose address was typed when it belongs to a client the agency already acts for, asks for a second look otherwise, and needs a tick naming the trademark and the address before a pass is e-mailed; (2) the pass page shows "Owner named on the certificate"; (3) the pass page offers "This is not my trademark", which stops the pass and e-mails the agency's administrators and agents; the Owner pass panel then says it was declined. Narrowest reading: a "client" is an owner account with an accepted appointment that has not ended; the agency's own client list (`core.client`) carries no e-mail and is not used. Also this morning: the Owner pass is offered on a trademark that is not active (RULING NEEDED, see the note above).

**15 Dec 2026, the pass page says what became of a pass (migration 0219).** The Founder declined a pass (it worked: the agency's panel said so) and, opening its link again, read one sentence covering three cases. The page now says which: stopped because someone said the trademark is not theirs; already used; replaced by a newer pass or run out; or not a pass code at all. The same morning, on his word: "This is not my trademark" became one step (one button, the sentence beside it), is not offered to a signed-in agency, and the address on the pass form is checked by itself when the typing stops.

**16 Dec 2026, a line to confirm before staff tie a printed name.** On 15 Dec, at scenario 8 step 4, one wrong pick from the list of names tied a name printed on 13,954 marks to a test agency with no second look (untied at once). The Founder agreed to a confirm line: before the tie the page names the printed name, how many marks carry it and the agency, and the tie is made only once that line is ticked; a name that is not one of those offered (already tied, rarely printed, or spelled differently) gets a warning line. The route refuses a tie without the tick.

**16 Dec 2026, the opposition window's end is said on the form.** Adding a published mark by hand (scenario 8 step 8), the Founder saw the box "Opposition window ends" empty beside a publication date Meesam had filled from the bulletin. The date was always worked out after saving; the form just did not say it. The hint under the box now gives the date computed from the registry's profile (`watch.fn_opposition_deadline`) and says to type one only if the registry gave a different date. Where the registry's period is not verified nothing is computed and the earlier hint stays (rule 4). The same morning: an owner whose number is active elsewhere gets its own wording (ask the agency for an owner pass, or write to support).

**16 Dec 2026, the Dashboard with a large portfolio (migration 0220).** Scenario 8 step 9: with 5,000 trademarks loaded the import took about 1.5 minutes, Portfolio and one trademark about 2 seconds, and the Dashboard about 2 minutes, later "upstream error" while every service was online. First the two notes on the Dashboard were given a 4-second limit and each part's time was logged; the log named the note "other applications of the same mark" (it hit the limit; the main part took 123 ms). Cause: both notes matched a trademark's two numbers to published marks with a two-way IN that PostgreSQL cannot serve from the partial indexes on the number's key, so each trademark read every published mark of its registry. Fixed by writing the same match as one indexed equality per number and adding the two missing indexes; a test loads 5,000 trademarks and fails if either note needs more than 4 seconds. The same two-way IN is used in other functions that work on one trademark or one mark at a time (publications, misprints, certificate as a source); they are not slow today and are listed here to revisit if a page built on them is.

**16 Dec 2026, the two slow counts found and rewritten (migration 0221).** The short timing lines showed where the time went with 5,000 trademarks: the Dashboard's same-mark note 47 s (its 4-second limit did not stop it; why is not known), and in the frame of every page the activation counts 2.5 s. Both asked a question once per trademark. Migration 0221 asks each once for the account; the test loads 5,000 trademarks that are in the bulletins under one applicant and holds the note under 2 s and the counts under 0.5 s. The Dashboard now logs `dashboard.timing` and the frame `frame.timing` when their parts take more than 1.5 s. Page timing for every page with an e-mail to all System Administrators above 3 seconds was agreed by the Founder the same day and is to be built on 17 Dec.

**16 Dec 2026, the same-mark note, second step (migration 0222).** After 0221 the Founder timed the Dashboard at 5.2 s (from about 50 s); the frame no longer appears in the timing lines (under 1.5 s), and the same-mark note takes 3.9 to 4.0 s, at its 4-second limit, so it shows on one load and not on the next. The limit now holds (it did not before 0221; the function now runs with `jit = off`, which may be why, not proven). 0222 makes the two lookups go through their indexes whatever the planner estimates. The test database is too small to show the gain; the Founder's timing on staging is the proof.

**17 Dec 2026, System Admin, Feedback (scenario 9 step 2; migration 0223).** Two findings of the Founder. A screenshot attached to a note showed as a broken picture and its link answered 404: the place of the picture in the note was sent to the database as text and read as a key's name, so nothing was found; it is now sent as a number (the picture itself had been stored). And nothing said how many messages were new: the menu now carries a count beside Feedback, the page says how many are new and marks each with "New"; new means arrived since that login last opened the page, and opening the page is what marks them read. Open for his ruling: per login (as built) or one shared mark for all System Administrators.

**17 Dec 2026, feedback is acknowledged (Founder ruling: "Yes build the acknowledgement e-mail").** A signed-in user who sends a note from Feedback gets one e-mail in the page's language: Meesam received it, when, the words sent, the number of screenshots, and the form's own line that it is not a support channel. An acknowledgement, not a reply; nothing is sent to a Contact form visitor, whose address is typed by hand and not confirmed. A failure to send is logged and never fails the note.

**17 Dec 2026, MoET's new system and how the UAE bulletins reach Meesam (Founder's report and rulings).** MoET's new trademark system went live on 7 Dec 2026, with problems in the move from the old one. The bulletins are now daily and continue the old numbering; the download page is behind a login and no longer public, so the fetcher cannot take them. The Founder asked his agent to send the issues to gazettes@meesam.ae, the publications address; the first two messages (17 Dec, 08:21 and 08:22) carried ten ZIP files, issues 357 to 365 and one named 1. Rulings: (1) both ways, by hand and by e-mail, also on production, until a memorandum of understanding with MoET is signed (rule 7 of CLAUDE.md is updated; `INBOUND_MAIL_KEY` and `INBOUND_MAIL_SENDERS` are to be set on production by him at the production update); (2) a login of Meesam's own at MoET waits for his next meeting with MoET; (3) the basis for storing and showing a bulletin that is no longer public is to be found out. Not yet known: whether the new system's files have the layout the UAE reading rules expect.

**17 Dec 2026, the first file of MoET's new system was refused (Founder's test).** The e-mail route works on staging: ten ZIP files from his agent waited in the Publications inbox. Adding issue 357 to the UAE source failed with "That file is not what this registry publishes": the source is catalogued as a RAR archive of at least the old file's size, and the new system issues a ZIP of two to four megabytes. A source that publishes an archive now takes either archive (RAR or ZIP), recorded as what it is; the reader's opener handles both. On the same form the issue number is now offered from the file's name; the date is still read from the bulletin by the lead.

**17 Dec 2026, what MoET's new bulletin looks like (issue 357 of 8 Dec 2026, given by the Founder; the file is not kept in this repository).** One ZIP of three PDFs made by the registry's own system (clean text, no scan): an intro page (issue number and date), "Filed Accepted Trademarks" (6 marks, one to a page) and "Publication of trademark cancellation" (150 pages, 122 marks, all cancelled for non-renewal). Each entry is a two-language form with word labels, English on the left and Arabic on the right, no printed codes. What differs from the bulletin Meesam reads today: (1) the number is printed as AE/T/494401, where the old bulletin and the accounts' records carry 494401; read as it stands it would match no record; (2) an accepted mark carries no agent, no address and no e-mail of the applicant, only the applicant's name (sometimes in Arabic only), the mark, its kind, filing date, classes with goods in both languages, description and conditions; (3) each accepted mark prints its own objection period, 35 days, and its end date (12 Jan 2027 for 8 Dec 2026), where Meesam's UAE profile gives 30 days (7 Jan 2027); (4) the parts are fewer and named differently (three here against eleven), and a day's issue is small; (5) no "?" in place of a letter was seen in this issue. The UAE reading rules do not fit this form and must be written anew as data on the source; nothing of issue 357 is to be read until then. Open for the Founder: the objection period of the profile (30 or 35 days), and what becomes of the features that rest on the printed agent (an agency's own marks in the bulletins, Figures, the e-mail printed with a mark) now that the accepted marks print none.

**17 Dec 2026, all ten issues of MoET's new system looked at (files given by the Founder, not kept here).** Issue "1" is dated 7 Dec 2026 and numbers itself 1; issues 357 to 365 are dated 8 to 16 Dec, one every day, weekend days included. No file numbered 356 exists among them; issue 1 stands where 356 would be (to be confirmed with the agent). Parts seen across the ten: Trademark Bulletin Intro, Filed Accepted Trademarks (279 marks in nine issues, 6 to 65 a day), Publication of trademark cancellation, Renewal of Trademarks (a table), Trademark logo amendment publication, TM Change Representatives, Transfer of TM Ownership. The agent is printed only in "TM Change Representatives" (as "New Agent Name"); owners' addresses, and in an amendment a telephone and an e-mail, are printed in the notice parts. The objection period printed on the accepted marks is not one figure: 35 days on 8 Dec, 40 days from 9 to 14 Dec, 50 days on 15 and 16 Dec, each mark with its end date; one amendment notice prints "within 0 days". The Founder's word to set the UAE period to 35 days was given on the first issue alone and is NOT applied: reported back to him with the proposal that, for the new form, Meesam takes the end date the registry prints on the mark, and keeps 30 days for the old form. His other ruling of the day: both forms of the bulletin are to be handled, so that old issues remain readable.

**18 Dec 2026, MoET's new bulletin: wait (Founder rulings).** "Until I get all answers from the MoET, don't change date keep it 30 days"; "it's better for us to wait until they fix all the issues with the new system". So: the UAE profile keeps 30 days; the reading rules for the new form are not written yet; issues of the new form may be stored but are not read; the old form stays readable. A list of questions for MoET was given to him the same day (the objection period and why it moved, the missing issue 356 and issue 1, the agent no longer printed, the number's new form AE/T/, the parts to expect, the download behind a login and the terms of re-use, a login or a feed for Meesam, how long the daily rhythm and weekend issues will last). Consequence stated to him: while the new form is not read, the watch finds nothing in UAE issues published after 1 Dec 2026.

**18 Dec 2026, every page is timed (migration 0224; agreed by the Founder 16 Dec; promised for 17 Dec, built a day late).** Each page of the three areas (accounts, System Admin, Operations Console) measures itself in the person's browser: a page opened afresh, from the request to the page having loaded, and a page reached from another, from the click to the new page on screen. A page inside the expected time (3 seconds, `platform.page_timing_rule`) sends nothing. A slow one sends its address with every number and identifier written `:id`, the time and which of the two it was; the database refuses an address that still carries one. The worker's job `pages.slow` (every 10 minutes) e-mails all System Administrators the slow pages, a page once in 60 minutes at most; System Admin has a page Slow pages for the last seven days. The time is the person's own and includes their connection (said on the page): the Dashboard's server-side timing lines of 16 Dec stay beside it. Same day: the Backups page reads itself again while a copy is asked for or running (Founder: "why I have to refresh the page"), and the acknowledgement to a feedback note's writer now leaves a line in the log, since account A did not receive it and the cause is not found yet.

**18 Dec 2026, issue 356 is the file numbered 1 (Founder's screenshot of MoET's download page).** MoET's page lists "نشرة العلامات التجارية العدد 356", issued 07-12-2026 11:44; the file it gives is named "Publication - نشرة1" and its own pages say issue number 1. So no issue is missing between 355 and 357: when the new form is read, the file numbered 1 of 7 Dec 2026 is to be held as issue 356 (the number MoET's page gives it), with a note of what its pages print. The Founder's letter to MoET asks which number is right; it is written in his own name and does not mention Meesam (his word, 18 Dec: he is introducing Meesam at a higher level first).

**18 Dec 2026, correction: the new bulletin does print the agent (the Founder's screenshots).** The notes of 17 Dec say an accepted mark of the new form carries no agent. That was wrong: it was drawn from issue 357, whose six marks were all filed by their owners, and from a count of the form's labels, where the agent is not a label. The agent is named in the opening sentence of the entry ("... and request has been submitted by his agent: NAME", Arabic "وتم تقديمه من خلال وكيله: NAME"), and is left out when the owner filed for itself. Counted again over the nine issues: about three accepted marks in four name an agent (issue 358: 22 of 27; 365: 53 of 65). So the features that rest on the printed agent (an agency's own marks in the bulletins, Figures, the tie of a printed name) are not cut off by the new form; they wait only for its reading rules, which must take the agent from that sentence. What still stands: no address, telephone or e-mail of the applicant on an accepted mark. The Founder also reads the number's prefix "AE/T/" as the form used for the Madrid system; the question was taken out of his letter to MoET, with the ones on issue 356, on the old issues and on the applicant's address.

**18 Dec 2026, the page timing's first catch: Verify marks, 26 seconds (migration 0225).** Within the hour of being switched on, the timing listed four pages and the worker e-mailed the System Administrator (the Founder's screenshots): `/ops/verify` 26.0 s, `/feedback` 3.5 s, `/admin` 3.4 s, `/ops/weak-words` 3.1 s. The three near 3 s were pages opened afresh. Verify marks is a fault: its list counted, over every published mark, what the extraction says, on each visit. The list now reads in two parts, each timed in the log (`verify.timing`): the hundred issues with their counts from three new indexes, then what comparing produced for those hundred only (it was asked for every issue before the hundred were chosen). Which of the two parts held the 26 s is not known until it is measured on staging. Same morning: the restore test asked for by the Founder succeeded (242 tables in 367 s), and Back in the two staff areas returns to the page one came from (scenario 9, steps 3 and 4).

**18 Dec 2026, Verify marks, second step (migration 0226).** Timed by the Founder after 0225: 20 s by his own timer; the log's `verify.timing total=18532 counts=1448 compared=17084 issues=100`. So the counts are cured (1.4 s) and the 17 s are in "what comparing produced": the summary was asked once for each of the hundred issues, and each time counted the registry's watched trademarks again, one question per trademark (the test agency holds 5,000). One function now answers for the whole list and counts them once per registry; its test checks that it gives the same figures as the summary for one issue, for every issue held.

**18 Dec 2026, Verify marks confirmed; Figures reported slow.** Verify marks after 0226: 1.7 s by the Founder's timer (26 s, then 20 s). Scenario 9 step 5 run by him: no console page shows which account a match or an alert belongs to. The page timing's second e-mail reported `/ops/figures` at 24.0 s (and `/ops/pictures` at 3.1 s): the Figures page now writes `figures.timing total= figures= names= groups=` when its reads take more than 1.5 s, so the slow part is measured on staging before anything is changed. On Verify marks the line under Verified said "are being compared; the counts update within a minute" for every issue with accepted marks, also long after comparing ended: it now says so only while compare jobs wait, otherwise "{n} accepted as read, without a person".


**19 Dec 2026, Figures page (migration 0227).** Timed by the Founder: almost 17 s; the log's `figures.timing total=13355 figures=9968 names=3387 groups=0`. Both parts read every published mark of the registry (about 150,000 for the UAE), six times in all, opening each mark's whole reading to learn whether it is international and folding each agent name anew. The figures are now counted from a narrow copy of the published marks kept by Meesam (`watch.figures_mark`); the worker's job `figures.refresh` asks every ten minutes and the copy is made anew only when the number of marks or of waiting marks has changed, or once a day. The page says when the marks were last counted. So a figure can be up to ten minutes behind the published marks; the decisions about names, the registered agents and the re-use register are still read live. Also 19 Dec: issue 366, e-mailed by the Founder himself on 18 Dec, waits in the Publications inbox (so his address is among the named senders).

**19 Dec 2026, Figures page, second step (migration 0228).** Timed by the Founder after 0227: 9 s; the log's `figures.timing total=6257 figures=4059 names=2198 groups=0`. The copy had saved the reading of the marks, but each opening still folded every mark's agent name twice more (registered agent, filed by its own applicant) and counted the marks per name anew for the proposals. Both are now kept in the copy (`raw_fold`, `own`, and `watch.figures_unit`), and the page asks for the figures and the name proposals side by side. My guess of the same morning, that the remaining time was the browser drawing a long table, was wrong: the log showed 6.3 s on the server.


**19 Dec 2026, scenario 9 step 6, two findings of the Founder.** (1) The Staff list scrolled sideways: its seven columns are now four (status, two-step sign-in and last login are lines of one cell). (2) He opened the invitation of the new staff login in the browser where he was signed in as System Administrator, chose the password, and was back in his own login instead of the log-in page: accepting an invitation now signs out another login of the same browser. Figures: his choice A, left at 4 s.


**19 Dec 2026, Figures closed to reviewers (Founder ruling, scenario 9 step 6).** A login holding only the role Publication reviewer could open Figures and "Marks printed under one name" (without contact details and without the name decisions, as built). The test sheet expected them closed; no ruling had said so. Ruled: "Close Figures to reviewers". Both pages now open for the watch operations lead and System Administrators only, and the menu item is not offered to a reviewer. What else a reviewer sees in the console's side list is to be settled by him next.

**19 Dec 2026, a reviewer's side list (Founder ruling: "Agreed on the 4, keep only those when a reviewer log in").** A login holding only Publication reviewer sees Verify marks, UAE pairs, Reading and "My login and two-step sign-in". Registries, Release calendar, Publications inbox, Fetcher incidents, Pictures, Meanings, Weak words, Test bench, Re-use and data quality and Figures are neither offered nor opened (`leadOnly`); the console's first page, Registries, sends a reviewer to Verify marks. Within Reading a reviewer still cannot start a reading or type a misprint's reading: those were the lead's already.

**19 Dec 2026, scenario 10 step 1, Release calendar.** The Founder's screenshot: the page did not say how each source is collected, and it flagged the United Kingdom and Qatar as 29, 35 and 8 days late although they are outside the pilot. Each line now says the source's state under its stream (Running, By hand (temporary), Paused, Off…), and lateness is shown only for a source Meesam is collecting. Seen and left as it is, for his ruling: the UAE's line still says "Every 14 days" and expects 22 Dec, while MoET has published daily since 7 Dec; the rhythm is to change when MoET has settled its new system (his rulings of 17 and 18 Dec).

**19 Dec 2026, the UAE's rhythm (Founder ruling: "set it to daily (working days)"; migrations 0229, 0230).** The UAE's bulletin is expected every working day, counted by the UAE profile's own calendar (weekend Saturday and Sunday). With issue 357 of 8 Dec the latest one held, the calendar now expects 9 Dec and says how many days late that is: true, since issues 358 to 366 wait in the Publications inbox and are not added. Noted for him: in its first ten days MoET also published on weekend days (issues dated 12 and 13 Dec), so "working days" may prove too narrow. Also seen in his screenshots of the same morning: on staging the United Kingdom is collected by hand and Qatar and the United States are running, although the pilot is the UAE only; which sources are on at the pilot's opening is a production setting to settle on the go-live list.

**19 Dec 2026, likeness of meaning, seen by the Founder on issue 354 (scenario 10 step 10).** The reading of issue 354 raised 12 alerts, 9 of them for the three Oro Selekt records of account A: ASMACO GOLD and GOLD BULL POINT GOLD, each Medium, because "oro" is read as "gold". Two things. (1) The line said "The two marks mean the same: gold bull point", which is not true of Oro Selekt: it named the published mark's meaning as if it were shared. The alert now names each side's own meaning ("your trademark is read as …, the published mark as …"), and the e-mail says "a likeness of meaning with your trademark". (2) The level itself is for his ruling, nothing changed: one shared word between a meaning and the other mark's meaning or wording (80% as the first word of both) times the weight 0.75 reaches exactly Medium (60), so a common word such as "gold" alerts. Options put to him: leave it; lower `rules.meaning.weight` so that only a whole meaning alerts and one shared word is listed as Low; or add such words to the weak words.

**19 Dec 2026, likeness of meaning: only a whole meaning alerts (Founder ruling, option B; migration 0231).** `rules.meaning.weight` goes from 0.75 to 0.70 in a new version of the settings: one shared word (80%) gives 56, Low, listed on the Watch tab and not e-mailed; a whole meaning (100%) gives 70, Medium, as before. The nine alerts already raised for account A stay until issue 354 is compared again. Not measured on the test bench from here: the lead can run the bench's meaning pairs to see the effect. The weak word he added in step 11 was «الدولية», a real one, kept.

**19 Dec 2026, goods: several "?" together at a word's edge (Founder ruling "yes"; migration 0232).** Scenario 11 step 3 showed 38 goods lines waiting; about ten were a whole word with two "?" at its edge. Bulletin 331, page 602 (463977) prints "؛ ??بسكويت السمسم؛": lost marks, no letter missing. The run is read like one "?" under the same conditions. Still open from the same list: 438851 (issue 312, page 322) is printed "?خدمات" at a line's end and "التصميم" on the next line, and Meesam's reading joined them into one word ("خدماتالتصميم"): a lost line break in Meesam's own reading, not the registry's print; "?" between two words with no space (وسمعية?بصرية) not yet seen on a page; "?تابيوكا?" and "?بيتزا?" say "Read by rule" and still wait.

**19 Dec 2026, misprints: the holder is told the truth about a reading in use (scenario 11 steps 5 to 7; migration 0233).** For 493611 the reading was in use, borne out by a bulletin, yet the holder's page said "Meesam proposes to read it as … used once you confirm it". The page now says "Meesam reads it as" and that a source bears it out, for a reading in use; "proposes" stays for a proposal. The holder's "yes" on a reading already in use does not change its source (the bulletin stays the source); the staff line now adds "The holder said it is right", which it did not show. The count "confirmed by the owner or agent" still counts only readings whose source is the holder.

**19 Dec 2026, Figures: the sentence about the star (scenario 12 step 3).** The part "Registered agents" still said a printed name on the list "carries a star below", while no star has been drawn in the table since the Founder's word of 2 Dec 2026 (agents and owners stand in two lists). The sentence now says the name is placed in the Agents list.

**19 Dec 2026, Figures: no star for agents (Founder, scenario 12: "Remove the star from the agents, we will use the star later").** The last star drawn, before the line "292 names loaded …" of the part "Registered agents", is taken out. The star is kept free for a later use he will name; the style and the wordings stay in the code, unused.

**19 Dec 2026, the Founder's answers before scenario 13.** (1) 493611 was filed by Royal Brand Corporation: the record's "Agent of record: None, filed by the owner" is his own entry and is wrong; the note "Published by the registry; it matches your record" should not say "matches" beside a different agent (to do). (2) System Admin, Staff: the list fits, no sideways scrolling (seen by him). (3) Release calendar: the UAE line reads "Every working day", next expected 09 Dec 2026, last actual release 08 Dec 2026, 10 days late (seen by him); the rhythm stays "working days": MoET has not confirmed whether it publishes on Saturdays and Sundays. (4) Backups: the page updates by itself (seen by him, a copy asked at 13:59 shows "Copied"); its notice still said "Refresh this page in a minute" and now says the page shows the progress by itself. (5) Pilot's registries: "UAE only" on production at the opening (CLAUDE.md, working conventions). (6) The staff test tools on production: already ruled on 9 Dec 2026 ("for both": kept, nothing hidden); the plan line that still asked was closed.

**19 Dec 2026, a trademark's "Agent of record" (Founder: "I couldn't find Key facts"; 493611).** The line is not a field the holder types: it names the agency account on Meesam that acts for the trademark (`agent_of_record_account_id`). With none it read "None · filed by the owner", which claimed a fact Meesam does not know: 493611 was filed by Royal Brand Corporation, as the registry printed. It now reads "None on Meesam". Claude had wrongly told the Founder to change it by hand; there is nothing to change. Still to look at: whether the note "Published by the registry; it matches your record" should say what it compared.

**19 Dec 2026, staging data stays on staging (Founder ruling).** "Not transferring any trademarks was entered in staging for testing purpose to production, even mine." This is how the two environments already work (separate databases; an update carries code and migrations), and it is now a rule in CLAUDE.md. For his decision, not ruled: the staff's own reference work done in the console on staging is data too and does not travel by itself: the 48 readings typed from the page, the approved groups of agent names, the registry's list of 292 registered agents, the weak word added on 19 Dec, each source's state. It is either done again on production or carried by a deliberate, reviewed step. He also saw "None on Meesam" on 493611 (14:29).

**20 Dec 2026, scenario 13 step 1, Arabic (Founder: «غيرها الى نشرات», «صحح الأمور الخمسة الأخرى»).** From his eight Arabic screenshots of an owner account. (1) The ministry's bulletin is «نشرة», plural «نشرات» (its own footer: «نشرة العلامات التجارية»): the page title «المنشورات» and 18 other wordings that meant the bulletins now say «النشرات»; «منشورة» stays where it means "published". (2) One Arabic word for one thing: the registry is «مكتب التسجيل» everywhere (about 100 wordings said «السجل»), and «السجل» is left for a trademark's record and for the re-use register. (3) The side list cut a long Latin trademark name at its start in the Arabic view; the name now takes the direction of its own script (`dir="auto"`), so it is cut at its end. (4) A date already passed read «6- يوماً»: the chip now says "6 days overdue" / «متأخر 6 أيام», "Today" on the day, and Arabic takes the right form for 1, 2, 3 to 10 and 11 or more (`record.days.*`, `daysWording` in `components/ms.tsx`; `record.daysRemaining` is gone). (5) Every box where a file is chosen showed the browser's own "Choose File / No file chosen", which follows the device's language: `FileDrop` now draws its own button and file name in the page's language (`common.chooseFile`, `common.noFile`) once scripts run; without scripts it stays the plain file input. (6) The top bar of an individual owner showed the login's name as typed at sign-up although the account holds an Arabic name: it now shows the account's name in the page's language, as a company's does. Not changed: the staff's "Load past issues" box (`PastIssues.tsx`) keeps the browser's input.

**20 Dec 2026, the file box (Founder: "remove «لم يُختر ملف», after adding file show the file details").** The box writes nothing while no file is chosen. Once a file is chosen or dropped it shows the file's name and its size under the button (`common.fileKb`, `common.fileMb`); the Feedback page's screenshots keep their own list of names. `common.noFile` is gone.

**20 Dec 2026, three words of the Founder on the Arabic pages (scenario 13).** (1) The file box: the separate button is removed; the sentence in the box ("Choose a file, or drag it here.", or the page's own sentence) is itself the link that opens the file window (`file-drop__link`); `common.chooseFile` is gone. (2) The logo: "the two orange squares in the English not the same as in the Arabic, those will [be] the device mark for Meesam". In `apps/web/public/brand/meesam-ink.png` and `meesam-reversed.png` the two small squares that stood one under each "e" are replaced by the same pair that stands under «ميسم» (same size, same gap), centred under "ee". Only these two files were changed; the brand documents in `docs/02-brand` and any designer's source file still show the old squares and are his to update. (3) The side list on Arabic pages: a trademark name that is not in Arabic script stands at the left edge, and its class and country stay as they were, at the right (`nav-sub--latin`).

**20 Dec 2026, the logo again (Founder: "Increase the size of the English to equal to the Arabic"; "the letter «ي» look like «ل», make same size as the «س»").** In the two picture files the site and the e-mails show (`apps/web/public/brand/meesam-ink.png`, `meesam-reversed.png`): (1) the tall stem of the «ي» is now a tooth of the same height and width as the three teeth of the «س»; (2) the English word is drawn 1.2 times larger, on the Arabic word's baseline, so that its strokes and height sit close to the Arabic's (1.07 gives equal letter height with thinner strokes, 1.33 equal overall height; the Founder was shown the three); (3) the pair of squares under "ee" is the Arabic pair, unscaled, at the same height under the baseline. The pictures were reworked from the existing files, there being no drawing file in the repository: a designer's redrawing should replace them before the mark is filed or printed. The brand documents in `docs/02-brand` are unchanged.

**20 Dec 2026, the top bar without frames (Founder: "remove the frame and keep each as hyperlink"; "Unlink the S"; "make this in all Meesam").** In the bar of the three signed-in areas (accounts, Operations Console, System Admin) the name, Feedback, the language and Log out are plain links with no frame, underlined when pointed at; the square with the initial (or the account's logo) stands beside the name and is not part of a link. The public pages and the sign-in pages already had plain links; their "Create account" stays a button, the one main action there.

**20 Dec 2026, the Arabic review, first pass (Founder: "fix them").** Claude now sees staging itself, in the browser pane of the Founder's Claude desktop app, signed in by him as account A (reading only). Wording, 144 Arabic wordings: Meesam is masculine everywhere (seven said «ميسم تقرؤه», «تقترح ميسم» and the like); one spelling of the tanween, after the alef («ملفاً», «مرحباً»); counts no longer written «طلب(ات)» or «{n} يوم» whatever the number (the number now follows the noun: «الأيام المتبقية: {n}»); money written "AED 150" as the price pages write it, where two wordings said «درهماً». Pages: the public pages' header shows an individual owner's Arabic name; the nine stage names are shown whole, not cut with "…"; a time zone is named («توقيت الخليج») and not written "Asia/Dubai" (`lib/tz.ts`); a registry that keeps one number (`rules.numbers.one_number`, the UAE) no longer shows a registration number field on Certificate details (Founder, 14 Dec); a message's line in the activity names an individual owner once; the word «الفئة» in the side list is set in the page's font; on a phone the bar's links sit closer so the name is not cut. Left as they are and reported to him: stored file names of a UAE mark begin with "_" because item 43 says "an empty part stays empty" (// RULING NEEDED); an alert raised before the ruling of 19 Dec keeps the level it was raised with; "Price List v1.0" is the list's own name, held as data.

**20 Dec 2026, time zones (Founder: "Keep 10:46 غرينتش+4"; «توقيت الخليج» "only covers Oman and UAE").** The line under "Next dates" writes the registry's time zone as its distance from Greenwich («غرينتش+4», "GMT+4"), the same form as the times in the activity list, not as the zone's name (`lib/tz.ts`).

**20 Dec 2026, the Arabic review, second pass (owner account: Timeline, Messages, Agencies, Publications).** (1) Arabic letters set in the number font were drawn spaced apart (timeline dates, a message's line, class and number lines): on right-to-left pages the number font now falls back to the Arabic face for Arabic letters. (2) Bulletin file names on the Publications page, which mix Arabic and Latin, were scrambled by the line's direction: each name is now kept in one piece. (3) The timeline had three Arabic names («الخط الزمني», «السجل الزمني», «التسلسل الزمني»): it is «الخط الزمني» everywhere. (4) A message's line names an individual owner once.

**20 Dec 2026, three rulings of the Founder after the second pass.** (1) Stored file names ("Change it now"): for a one-number registry the name is `number_DDMMYY_TYPE.ext`; it was `_number_DDMMYY_TYPE.ext`, the first part of item 43's rule being always empty for the UAE. New files only; item 43 of the System Description needs this line added at its next version. (2) Alerts already raised keep their level ("keep them as raised"): no recomputation after the ruling of 19 Dec on meaning. (3) Publications page ("Yes"): the line for a mark says its page only («صفحة 650»); the registry's file name, which mixes Arabic and Latin, is no longer written (the issue's number stands in the row). Also: a date in the timeline reads day first in Arabic.

**20 Dec 2026, «اسم الخزانة» (Founder: an exact translation of "Vault name" that Arabic does not use here; "maybe «اسم الملف»").** The Documents column reads «اسم الملف في ميسم»: the words "in Meesam" keep it apart from the column «الملف» beside it, which is the name the file was uploaded with. The two other Arabic wordings that said «الخزانة» / «الخزنة» now say that the file is kept in Meesam. The English "Vault name" is unchanged. Seen by the Founder the same day: a new document on a UAE trademark is named `462101_201226_OTH.pdf`, without the leading "_".

**20 Dec 2026, the Arabic review, staff pages (System Admin and the first console pages; the Founder signed the pane in as System Administrator).** Fixed: a login's state on Accounts is in the page's language («محذوف», was "removed"); the note migration 0031 wrote in English on owner accounts is shown in the page's language (`admin.accounts.ownerAuto`); a backup's date stays on one line; the Release calendar writes a time zone as «غرينتش+4», the code kept as the cell's tooltip. Reported, not changed: on Registries the notes a person typed in English when setting a source (its rhythm, its re-use basis, "Collect by hand (temporary)") are data and stay as typed.

**20 Dec 2026, the Arabic review, last staff pages and the public pages.** Looked at and sound in Arabic: Pictures, Meanings, UAE pairs, Test bench, Fetcher incidents, Agents in the bulletins, the home page, Contact, Create account, a legal page. One fix: the draft banner of a legal page wrote the draft's date as "Nov 26, 2026" inside the Arabic sentence; it is now written as the page's language writes dates. Known and unchanged: the legal texts themselves are in English under an Arabic heading, with the page's own note that the Arabic text follows the legal review.

**20 Dec 2026, the Arabic review, the agency account (Dashboard, Bulk import, Clients, Your marks in the bulletins, Users).** All sound in Arabic. One fix: in the list of imports a Latin file name pulled the date's day in front of it; the name is now kept in one piece. Reported to the Founder for his word: 45 Arabic wordings put a number before a singular noun («8 علامة», «4 علامة»), which is right only from 11 up.

**20 Dec 2026, counts in Arabic (Founder ruling: "both B", the four forms for customers' and staff's wordings alike).** `t()` now picks a counted wording's form from the number: one, two, three to ten, eleven and more (`packages/i18n/src/index.ts`; the forms stand under `_forms` in `en.json` and `ar.json`, keyed by the wording's own key). 38 wordings have their forms, in Arabic («علامة واحدة», «علامتان», «8 علامات», «11 علامة», with the adjective and the verb agreeing) and in English ("1 trademark", "2 trademarks", in place of "trademark(s)"). Ten wordings that carry two numbers, or whose number is filled in later in the browser, are written noun first («العلامات: 8»), which is right for any number.

**20 Dec 2026, one more name for the registry.** Six Arabic wordings (the agency's "Your marks in the bulletins" and its staff page) said «مكتب العلامات»; they say «مكتب التسجيل» like the rest.

**20 Dec 2026, Agents in the bulletins: a printed name found from Latin letters (plan row 144; the Founder's finding of 15 Dec, for the pilot).** Typing "Royal Brand Corporation" found nothing, because the UAE bulletins print agents' names in Arabic. When the box holds Latin letters, the page now proposes the printed names it may stand for, most likely first, each with its number of marks; pressing one puts it in the box, and the confirm line and its tick follow as before. How: most agents' names are English names written in Arabic letters, so both spellings are reduced to the consonants they share and compared word by word (`apps/web/lib/nameSearch.ts`); a short list covers the ordinary words the bulletins translate («مكتب», «الملكية الفكرية», «العلامات»). It is an aid to a person's choice: nothing is tied without the tick. The page now offers the 3,000 most printed free names (it was 400). Also: the choice box on "Names printed in more than one way" no longer cuts its words (row 183).

**20 Dec 2026, managing feedback (plan row 154; Founder: "agreed", and he will look for best practices that fit Meesam; migration 0234).** On System Admin, Feedback, each message now has a state (New, Being handled, Done), a kind (Fault, Wish, Question, Praise), the System Administrator who took it and a private note, set in the message's own row; the list is found by state, kind and words, and the panel counts the three states. The handling is kept in `platform.feedback_handling`, apart from the message, because an account may read and change its own feedback rows and must not see the staff's note. The writer is told nothing new. What he finds on best practice is to be added to this base.

**20 Dec 2026, System Admin, Accounts in Arabic (the Founder's two screenshots, 13:22).** (1) The note "Verified by owner pass issued by account <id>", which the database writes in English with the agency's identifier, is shown in the page's language with the agency's name. A note a person typed ("Founder test account, approved 16 Nov 2026") stays as typed. (2) The table's columns were so narrow that a word broke in its middle («شرك/ة») and a kind, a country and a date ran over three lines: the columns now take the width their words need. (3) Each login is on its own lines, the name with its state and then the address in one piece (an address was broken at its hyphen, and "removed" stood on a line of its own).

**20 Dec 2026, no Feedback link on System Admin's top bar (Founder: "we don't need it for the admin account").** The link "Feedback" at the top of every signed-in page (11 Dec 2026) is for owners and agencies; the System Admin area no longer carries it. The side list's "Feedback", where staff read and manage the messages, stays. The Watch Operations Console never carried the link.

**21 Dec 2026, Agents in the bulletins: one office printed under several names (plan row 145; Founder, 15 Dec 2026).** When staff choose a printed name to tie, the page now lists under the confirm line the other free names of the same office, each with its own tick and none ticked: (a) the names a person approved as one office on Figures (`agent_name_decision`), and (b) the names that differ only in the company-form words or their dots (`watch.fn_agent_core`), unless a person ruled both apart. A ticked name is tied to the same agency with the chosen one. Nothing is tied by itself, one account per name stays, and no migration was needed. `// RULING NEEDED`: whether tying one name of an approved group should tie the whole group without ticks; the narrowest reading (ticks) is built.

**21 Dec 2026, marks added from the bulletins: one client, one name (plan row 146; Founder, 15 Dec 2026, scenario 8 step 5; migration 0235).** The import file Meesam prepares from an agency's marks in the bulletins now writes one name in the Client column for one applicant, however the bulletins spell it (spaces, dots, capital letters, Arabic letter forms): the agency's own client of that name if it has one, else the spelling printed whole most often. A name printed with a "?" is replaced only where a source bears a reading out ("no source, no correction"); otherwise it stays as printed. The list the agency ticks still shows the applicant as printed, the print itself never changes, and the agency still reviews the file before loading. Not built: offering an existing client when a name is only *nearly* the same (a word more or less); that needs a choice on the review page and his word.

**21 Dec 2026, tying an approved group (Founder ruling: "Yes", plan row 145).** Tying one printed name of a group approved as one office on Figures now ties the other free names of that group with it, without ticks; they are listed under the confirm line before the tie is made. Names that only look alike keep their ticks. Recorded in CLAUDE.md (rule 13).

**21 Dec 2026, "the same client or a different one?" on the import review page (Founder rulings: "A. Ask", "B. Yes", "Point 4: agree"; plan row 146; migration 0236).** When an agency's file (its own upload or its marks from the bulletins) names a client that is new to its list and nearly the same as a client it already has, or as another new name of the same file, the review page asks, one question per name: "The same client" or "A different client". Near means: only the company form differs (asked too, by his ruling A), one word more or less, or one letter (names of eight letters or more). A name not answered is added as a new client; the load is never held. Answers are kept per agency (`core.client_alias`, `core.client_apart`) and a pair is not asked again. Twenty questions are shown at most. Only the agency's own client list is compared. Ruled and not built: "Join two clients" on the Clients page, after the pilot has opened (B). To be tested (Point 4): one owner account holding trademarks passed by two different agencies.

**21 Dec 2026, "Join two clients" on the agency's Clients page (Founder: "B. Yes", then "why not earlier?"; migration 0237).** Under "Your own client list" an agency user other than a Viewer chooses two clients, ticks the line that says they are one, and joins them: the first's trademarks move under the second, the first name is kept as another spelling of the second, and the first entry leaves the list. There is no undo on the page. Built before the pilot on his word, in place of the date first proposed (after the pilot's opening).

**21 Dec 2026, import review counted a remembered spelling as a new client (found by the Founder, scenario 14, 07:45).** "Of those, new to your client list" said 3 where 1 was right: two of the names were spellings the agency had already said are its clients (one by "the same client", one by a join). Only the count was wrong; the questions and the load were right. The count now leaves such spellings out.

**21 Dec 2026, scenario 14 part A (one owner, two agencies), run by the Founder.** Two agencies each issued an owner pass to the same owner; both attached; the owner's Portfolio and Agencies show each trademark under its own agency, and the second agency's appointment was made by the pass for its one trademark. Ruling the same morning: "B. The owner may give one trademark to several agencies" (as built; recorded in CLAUDE.md). Fault found: the agency's own client list counted "0 trademark(s)" for the client after the hand-over (migration 0238), and the wording for a count of 0 still read "trademark(s)" (now "0 trademarks").

**21 Dec 2026, cross-border instructions in the Timeline (plan row 136; migration 0239).** A trademark's Timeline now says in words when a cross-border instruction was sent, accepted, declined or ended (it was audited already, but read "Edit: cross_border_instruction"), and when an office that is not on Meesam was invited, the invitation withdrawn, ended by Meesam after its period, or turned into an instruction. An invitation's line carries its state only, never the office's address or the message. The invitation of 14 Dec gets its lines by the migration.

**21 Dec 2026, a note where the published goods differ from the record's (plan row 126; Founder, 14 Dec 2026: "With the note").** On a trademark's Overview, the note "Registry shows something different" gains a line "Goods and services: the registry published a wording that is not the same as your record's", with a link to "Mark and classes", where both stand side by side. Compared letter for letter, whatever the spaces, punctuation and the Arabic letters written two ways; nothing is said when the record holds no goods, or when the print carries a "?" (the misprint note speaks of that). A note only: the record is not changed.

**21 Dec 2026, a user changes the e-mail address of his own login (plan row 86; Founder, 14 Dec 2026: "Add it"; migration 0240).** Account Settings has a new part, "Change the e-mail address of this login": the new address and the current password. The new address is used only after the link Meesam sends to it is pressed (24 hours, single use). The old address is told twice: when the change is asked for (so that the holder can change the password if it was not him) and when it is made; those e-mails never name the new address. An address another login already has is not taken, and the page says the same in both cases. The password, the sessions and two-step sign-in stay as they are. Not for staff logins (their page is System Admin, "My login").

**21 Dec 2026, Operations Console, "Class headings" (plan row 105; migration 0241).** A page for the watch operations lead and System Administrators: choose an edition and a class, see the official heading part by part (English and French), type the registry's own wording, say which part it stands for and on what the pairing rests, and approve. The approved wordings are listed with who approved them and can be taken away. Class 35's four pairings of 12 Dec are listed there. Only classes whose earlier-edition heading Meesam holds can be chosen (42 classes of NCL 11-2018; 5, 29 and 45 are not loaded yet).

**21 Dec 2026, three more readings of the registry's "?" (plan rows 75 and 178; migration 0242).** (1) In a name or a mark's wording, a "?" straight after an alef may be a lam-alef the registry lost, not only the alef's hamza (Founder, 14 Dec 2026: "Yes it might be"): Meesam reads the lam-alef only where the hamza reading gives a word the registry never prints whole and the lam-alef reading gives one it prints at least twice. (2) In goods, a word wrapped in "?" on both sides that ends in an alef ("?تابيوكا?", "?بيتزا?") loses its marks like any other wrapped word; the alef at its end had held it back. (3) In goods, one "?" between two words the registry prints whole, with no space ("خدمات?التصميم", 438851, where the "?" ends a printed line), is read as the two words and never as one. Readings (1) and (3) are proposals until a source bears them out; (2) is the lost-marks reading ruled on 8 and 19 Dec. The print is never rewritten. `// RULING NEEDED` for the Founder: reading (3) is new and rests on one printed page.

**21 Dec 2026, row 178 ruled (Founder: "A").** The reading of a "?" standing between two words the registry prints whole as a lost space or comma (migration 0242, `watch.fn_print_two_words`) stays as built; it is recorded in CLAUDE.md rule 13. The Founder tried the e-mail change on staging (plan row 86): the notice to the old address arrived; its first English sentence was reworded ("Somebody who signed in ... has asked").

**21 Dec 2026, one Gmail mailbox, one address (migration 0243; Founder: "B").** Trying the e-mail change, the Founder moved account A's login to an address that differed from another login's only by a dot; Meesam took them for two addresses and Gmail delivered both to one mailbox. Ruled "B": for Gmail only, such addresses are one. Built as data plus a key (`core.email_dotless_domain`, `core.fn_email_key`) and a trigger on `core.app_user`, so that sign-up, invitations and the e-mail change all refuse it; googlemail.com is listed as Gmail's older name. Not done: sign-in still looks a login up by the address as stored, so a person types the address the way the login holds it; a "+tag" is not folded; logins that already differ only by dots are left as they are. Known gap, not ruled: another login's backup address is not looked at when a main address is taken.

**21 Dec 2026, the e-mail change says at once when an address is taken (Founder).** He tried the Gmail rule: the page said a link had been sent, the old address was told, and no link came. Ruled: check the new address first and say so at the box. `requestEmailChange` now answers `taken` and sends nothing (neither the notice nor the link); the wording is `settings.errors.emailTaken`, and the answer to a request (sent or refused) is shown inside the section "Change the e-mail address of this login". This replaces the quiet answer of 0240 and 0243 on the page; the database functions still answer `quiet`. Consequence accepted: a signed-in user who knows his own password can learn from this box that an address has a login, as sign-up already tells anyone.

**21 Dec 2026, the line under a refused box is larger (Founder: "enlarge it so it can be seen").** He did not notice "Too many tries in a short time" under the new e-mail address box. `.field-error` in `globals.css`: 15px, bold, on the soft red ground of the page's error notes; it applies to every form of Meesam, since all use the same `Field`.

**21 Dec 2026, "Compare them" now shows the comparison (plan row 126; Founder: "I couldn't found what is wrong").** The goods note on Overview led to Mark and classes, which showed only the record's own wording. The tab now carries, under the classes, a note `#compare-goods` with the wording as published, the record's own, and the items each side has that the other has not (`goodsDiff` in `apps/web/lib/goodsCompare.ts`); the link leads there. A note only; nothing is changed (rules 6 and 13).

**21 Dec 2026, a class label is not a difference of goods (plan row 126).** On Oro Selekt the comparison showed that the record's wording differed from the published one only by the label "للفئة : 35 -" in front of its first item, taken from the certificate. A label that only names the class ("للفئة : 35 -", "الفئة 35:", "Class 35:") is now left out of the comparison (`CLASS_LABEL` in `goodsCompare.ts`), so no note is raised for it; the record itself is not touched.

**21 Dec 2026, row 178 corrected from the printed page (migration 0244; Founder: "A").** On the console the line of 438851 was still "Waiting, not read yet": migration 0242 had assumed "خدمات?التصميم". The page (issue 312, page 322), opened by the Founder, prints "؛ ?خدماتالتصميم": the "?" in front, the two words with no space, nothing between them. New reading, ruled "A": `watch.fn_print_run_together`, one cut only, both words printed whole at least twice, a proposal until a source bears it out. `fn_print_two_words` of 0242 is left in place and rests on no page seen; the Founder may have it taken out. Lesson kept: a reading rule is written from the printed page, not from Meesam's text of it.

**21 Dec 2026, "End appointment" asks first (Founder: "Confirmation is not asked after I pressed End appointment").** Scenario 14, ending one of two appointments: the owner's press ended Upang's appointment at once. On Agencies (owner) and Clients (agency) the button now opens a line to tick, "Yes, end the appointment with {name}", and a second button "End it now"; the route refuses an appointment in force without the tick (`links.errors.endConfirm`). A request not yet accepted is still withdrawn by one press. "End instruction" is unchanged. The same test showed the ruling "One trademark, several agencies" working: one trademark ticked for two agencies, each agency seeing only its own, and the other agency keeping it when one appointment ended.

**21 Dec 2026, a way to see the lam-alef readings (plan row 75; Founder: "B").** Row 75 had passed only tests on made-up words, as row 178 had before its printed page proved it wrong. The console's Reading page, under "Names printed with a ?", now has a link that lists the names and wordings whose "?" after an alef was read as a lam-alef (`listPrintFixes(..., "lamalef")`), so that a person can open one against its printed page. A view only; an empty list says no stored line was read that way.

**21 Dec 2026, an invitation to open an account while sign-up is closed (migration 0245; Founder: "Start now and do A").** The Founder wants his own agent to open an agency account on production before launch, add his marks and send him the owner passes, so that the pilot's main path is run for real. Sign-up on production is closed for everyone (`SIGNUP`), an invited agent included. Built: on System Admin, Accounts, a System Administrator invites one address; Meesam e-mails a link (`/create-account?invite=…`) that opens the two sign-up pages and the register route for that address only, once, for `SIGNUP_INVITE_DAYS` days (14 when unset). The e-mail box of the form is filled and cannot be changed; another address is refused. An address that already has a login is not invited; inviting again replaces the waiting link; a waiting invitation can be withdrawn. Not changed: the invitations an owner sends its agency, an agency its owner, and an instruction's invitation still meet closed sign-up. For the Founder to try on staging, where sign-up is open: the invitation's e-mail and link work there too, but the gate itself can be seen only where sign-up is closed.

**22 Dec 2026, the Timeline's appointment lines (migration 0246; Founder: "fix the appointment lines").** After scenario 14, Oro Selekt's Timeline held two identical lines "an agency now manages this trademark" and none for the ending of the second agency's appointment. Causes found in the code: the audit stores an edit once per counterparty (two agencies, two rows); the line never named the agency; ending an appointment changed `core.appointment` alone. Now: the Timeline shows an edit once; the line names the agency, and only to the appointment's own parties, so an agency reads nothing of another agency's appointment; a trigger takes the trademarks off an ended appointment, which writes "no longer manages this trademark" on each, and earlier endings get the missed line dated at their end. Noticed, not changed: the in-app notice "record edited" still goes to every counterparty of a trademark, so an agency is told that something changed when the owner ticks the trademark for another agency; it names no agency.

**22 Dec 2026, rulings of the morning.** "How to" guide: both a guide inside Meesam and a file with the invitation; apart from Help; one per account type, shown after sign-in (plan row 210; not built). Plan dates: the pilot stays 15 January, the production rows come first, and his own marks reach production through his agent (rows 46 and 47 swapped). Seen by him on staging: the appointment lines of 0246 and the invitation e-mail of 0245 in both languages. Measured for production update 1: production is at 0086; the update carries 0087 to 0246 and thirteen settings production never had (among them `EMBEDDINGS_URL`, `INBOUND_MAIL_KEY`, `INBOUND_MAIL_SENDERS`, `SIGNUP_INVITE_DAYS`); `TEST_DATA_CLEAR` and `FILING_REQUEST` stay unset there.

**22 Dec 2026, plan row 186 ruled: "go for C".** Production is filled once from staging's published data and staff reference work, nothing of any account. To be built as one reviewed step and run on the Founder's word after production update 1; not built yet.

**22 Dec 2026, four rulings (plan rows 142, 148, 129, 74) and one parked (187).** Take-back alone only before the owner has paid; a number activated first by another account is settled by support on proof; closing an account as proposed on 14 Dec; the order of the goods languages. None is built yet. The second system for market studies is parked until after the pilot opens. Test sheet: results already earned inside scenarios 5 to 13 were recorded on the Tests tab.

**22 Dec 2026, production update 1 (Founder's word at 10:26).** `main` moved from 8b5f0a3 to 8f1be35 as a fast-forward; CI on `main` passed; worker-prod ran migrations 0087 to 0246 in its pre-deploy step and deployed; web-prod deployed; the Founder's check page showed every line ok, sign-up closed, version 8f1be35. Before it he created `embeddings-prod` in Railway (branch `main`, Wait for CI, `RAILWAY_DOCKERFILE_PATH`, `PORT=8000`, sealed `HF_TOKEN` of its own) and set `EMBEDDINGS_URL` on web-prod and worker-prod. The new embeddings build started but failed Railway's health check: the service listened on `::`, which is IPv6 only, and the check came over IPv4. The health check was removed on embeddings-prod for now and the new version went Active; the Dockerfile now starts uvicorn with an empty host (both kinds of address). To do: put the health check back on embeddings-prod once that version is on production.

**23 Dec 2026, closing an account, the staff's part (migration 0247; Founder rulings 22 Dec).** System Admin, Accounts has two new panels for System Administrators: "Close an account" (choose the account, write why, tick, close) and "Closed accounts" (reopen within 30 days). The closing uses the marks Meesam already has (account removed as in 0201, logins removed as in 0012, trademarks removed as in 0110, appointments ended, the other party told by the existing notice). Not built yet: the account's own administrator closing it after an e-mail confirmation. Open for the Founder: on reopening, a trademark whose number another account activated meanwhile stays out and is counted for the staff, where his ruling says the copy stays but cannot be activated. Also 23 Dec: he chose "A" (UAE only) again after asking why the US and Türkiye sources should not keep running, and "After the pilot we select which registries next"; he paused both on production.

**23 Dec 2026, a reopened account lost its trademark (migration 0248; Founder: "Round 2 failed, the mark lost").** On staging he closed and reopened an account with one trademark, and it came back with none. Cause: 0247 left out every trademark whose number is on an active trademark of another account, and this one was a copy that was not active, of a number active in his main test account. The reopening now puts back everything the closing removed; only a trademark that was active, and whose number another account activated in the meantime, changes: it comes back not active, as he ruled on 22 Dec. The left-out trademark on staging is put back by the migration. Also the same morning, from his remarks: accounts are found by a search box, and an account is closed from its own line, the form opening on a line of its own across the table.

**23 Dec 2026, Round 2 of closing an account passed; the Dashboard no longer says "No trademarks yet" over a waiting trademark.** After 0248 the Founder found his trademark back and ran the round again: "tested it's working fine". His screenshot showed the Dashboard of an account whose only trademark is not active saying "No trademarks yet": it now says how many trademarks are in the account and not active, with a link to Portfolio, and the box reads "No active trademarks yet".

**23 Dec 2026, production update 2 (Founder: "yes").** `main` moved from 8f1be35 to c46ff30 as a plain forward step, seven changes: closing and reopening an account (migrations 0247, 0248), the Accounts page with its search box, the Dashboard's wording over trademarks that are not active, and the picture service listening on both kinds of address. CI on main passed; web-prod, worker-prod and embeddings-prod deployed. Code and migrations only; nothing of staging's data. Still to do: the Founder checks the pages, closes his Wahaat account on production, and the health check goes back on embeddings-prod (plan row 212).

**23 Dec 2026, the filling job is built (migration 0249; `apps/worker/src/fill.ts`; System Admin, Filling).** Founder: "continue". A System Administrator asks for a rehearsal, which does everything inside one step and undoes it, keeping the counts table by table, and then, once, for the filling. The job reads staging through two worker settings entered by the Founder and removed afterwards (`FILL_SOURCE_DATABASE_URL`, the direct link, read-only; `FILL_SOURCE_PUBLICATIONS_*`, staging's publications bucket). It translates registries by code and sources by registry and stream (their identifiers differ between the two sides), records the asking login where a row names who decided, leaves empty what points at an account or a trademark, carries a row only where what it points at came, and adds only where no row of the same identity exists. Rows are added with triggers off, so nobody is told and no comparison is queued; reading what arrived against production's trademarks is a separate step for his word. Not yet run anywhere.

**23 and 24 Dec 2026, the filling's first two rehearsals (staging reading itself; run by the Founder).** Both ended well in about five minutes, adding nothing, as they must. Read for the UAE: 129 bulletins, 147,990 marks, 232,607 notices, 73,090 words printed whole, 20,930 printed e-mails, 3,058 decisions on agent names, 292 registered agents, 283 readings, 15 versions of the levels, and the bench (33,698 pairs, 16,368 pictures, 99,720 results). The first named 16,497 files and so showed that the marks' own pictures and cut pages were not counted (their keys are inside `extraction`); fixed, and the second named 128,804. Staging's worker carries five temporary `FILL_SOURCE_*` settings. Still unproven: adding rows and translating identifiers, which only a rehearsal on production reading staging exercises.

**24 Dec 2026, production update 3 (Founder: "start").** `main` moved from c46ff30 to e7016a5 as a plain forward step, nine changes: the one-time filling's job, its request and record (migration 0249) and the page System Admin, Filling; the Dashboard and Filling page fixes; notes. CI on main passed; web-prod, worker-prod and embeddings-prod deployed. Code and one migration only. The filling has not run on production: its settings are not entered yet.

**24 Dec 2026, production update 4 (Founder: "yes").** `main` moved from e7016a5 to 36accd8, four changes to the filling only, code only: each file is copied through the disk, the link to staging's database is encrypted when it comes from outside and may be given as parts (`FILL_SOURCE_PGHOST`, `FILL_SOURCE_PGPORT`, `FILL_SOURCE_PGPASSWORD`; user `postgres` and database `railway` unless set). CI passed; the production services deployed. The same morning the Founder gave staging's database a public address for the filling (Railway, Postgres-staging, Add Public Access; to be removed afterwards) and entered seven temporary settings on worker-prod. A database's read-only user was not used: row-level security would show it empty tables.

**24 Dec 2026, the filling's first rehearsal on production and update 5 (Founder: "yes").** The rehearsal, production reading staging over the public address, ended well in under 17 minutes and undid itself: 126 of 129 bulletins, 144,120 marks, 224,999 notices and the rest would be added; what belongs to the 3 bulletins production holds is left. It showed three things, fixed and moved to production as update 5 (`main` to 5f4fd0595c06106cf0acb3667334c4d14e77170e, code only): bench results follow pairs production holds under other identifiers (`_map_pair`, by source and ref), the first weak-words line is not added twice, and the report says whether the levels in force agree.

**24 Dec 2026, production is filled (Founder pressed Fill now at 09:12; ended well by 09:32).** After a fresh backup with a restore test (08:17), a first try copied 128,802 of 128,804 files and stopped on one, adding nothing; update 6 (`main` to 682b6f7) made a file that staging's own storage lacks a named exception instead of a stop, and the second try found 128,803 files in place, copied the last, and added: 126 UAE bulletins (production held 3), 144,120 marks, 224,999 notices, 63,715 words printed whole, 283 readings, 20,930 printed e-mails, 3,058 decisions on agent names, 292 registered agents, 9 contact details, and the bench (28,823 pairs, 16,368 pictures, 99,720 results). The levels in force were identical on both sides (version 15). `platform.fn_fill_request` now refuses another filling. To close: the `FILL_SOURCE_*` settings on both workers and the public address of staging's database. Not done by the filling, on purpose: comparing what arrived with production's trademarks, and showing the UAE bulletins to accounts.

**25 Dec 2026, an issue added by hand can be corrected (migration 0250).** The Founder, adding MoET's daily issues on production, asked how to fix a wrong issue date. There was no way: the same file is refused a second time. The watch operations lead now corrects the number and date on the Publications inbox, on the issue's own line ("Correct the number or date"), as long as nothing has been read from the issue; the earlier values stay in its log. MoET printed "1" inside its first new-form bulletin; its file name and the next issue (357) show it is 356, and it is held as 356.

**25 Dec 2026, MoET's new-form issues on production, and the catch-up after the filling (migration 0251).** The Founder added issues 356 and 358 to 373 on production by hand (357 was held), stored and not read; six dates entered one day early were corrected with the new correction (update 7, main at 322d3d7) from MoET's own first pages. MoET's rhythm since 7 Dec: one issue a day, weekends included, none on 18 Dec. Its first page prints the number and the date as text. Migration 0251 compares, once, the trademarks that were already active on production before the filling with what the filling brought (his choice "A").

**25 Dec 2026, MoET by telephone (the Founder's account; written reply awaited).** The opposition period is still 30 days and MoET will return to it; the longer periods printed since 7 Dec were given for the holidays and the new system's faults. His ruling until then: "we will stick to the date in each print". The issue's date is the printed one; the layout stays; the issues since 7 Dec stand as published; a bulletin carries only the parts that have entries that day; one number per mark stays; "AE/T/…" is MoET's internal number now shown. Not settled: the rhythm, public access, a way to receive the bulletins (to be discussed when they meet; Meesam is still not named to MoET), his own mark's fee. Issue 355 was read on production the same morning (1,154 marks).

**25 Dec 2026, MoET's new form is read by rules (migration 0252, `apps/worker/src/watch/pairs.ts`).** On the Founder's word after MoET's telephone answers. An issue since 7 Dec is an archive of one file per part; the accepted marks are a two-language form that ends with the time to oppose and its last day. A new layout, `pairs`, reads it from the file as made; all of the form is settings on the UAE source (`accepted_2026`). Checked against his copies of issues 357 to 373: 619 notices, as many as each file counts, all complete. Printed periods: 35 days in issue 357, 40 in 358 to 363, 50 from 364. Not yet: the other parts (renewals, cancellations, changes of logo, owner's details, representatives, transfers), the printed last day shown in place of Meesam's reckoning, the mark pictures of the new files, the issue's number and date read from its first page.

- 26 Dec 2026: accepting the marks of a current issue was very slow on staging (issue 358: more than twelve minutes for 27 marks; issue 359 stopped at the new three-minute limit). The reading by labels now gives the accepting step three minutes and writes on the reading's card where it stopped; the place was `watch.fn_same_mark_tell`, made to go by its indexes in migration 0254. A reading no longer counts marks that were kept as already accepted. Production's issue 355 (read 25 Dec, before this) is to be checked for marks still waiting.

- 26 Dec 2026, from production's worker log: (1) a reading of issue 354 waited more than half an hour because one job was cutting the pages of all 1,154 marks of issue 355; a whole issue's pages are now cut 100 marks at a time, the rest queued behind every other job. (2) The nightly housekeeping could not make partitions ahead (migration 0255).

- 26 Dec 2026, Founder ruling "Go for C": the note "Publications still under review" is taken off the accounts' Watch alerts page; what is not read yet is shown to staff only. Also that day: production updates 9 to 11 (his merges on GitHub), MoET's new-form issues 357 to 374 read on production with the day each prints.

- 26 Dec 2026, Founder ruling: Türkiye is switched on in production alongside the UAE; all other registries stay off until after the pilot. Its opposition period is still to be verified from the office's own text.

**26 Dec 2026, the pictures of MoET's new form (plan row 232, first part).** Checked on the Founder's own files of the seventeen issues 357 to 373 (609 notices): with the old cutter the ministry's heading became the first mark's picture, a notice took the picture of the notice before it where they share a page, and an applicant's logo used on three marks or more was dropped. The worker now finds a notice's picture by where it stands (`apps/worker/src/watch/pictures.ts`: `pictureAt`, `placesIn`, `imagesIn`; `mark-pictures.ts`: `byPosition`), for a form whose settings say so (`forms[].picture.by = "position"`, migration 0257); in the check every one of the 609 notices got the image inside its own notice. The sweep of page pictures counts different applicants. The old form and every other registry are cut as before.

**26 Dec 2026, later: the first re-cut on staging was wrong.** The Founder's look at issue 358 showed 18 pictures for 27 marks. Cause: `byPosition` took each picture out of its page alone, and `pdfimages` numbers images from the first page of the run, so the number from the listing named no file. It now cuts the stretch it listed (proved on issue 358: the six pictures looked at are each mark's own). Migration 0258 starts the marks again.

**26 Dec 2026, a strip on staging.** The Founder looked at production's Pictures page while testing staging; nothing on a page told the two apart. `ENV_BAND=staging` on the staging web service shows one strip at the top of every page (`apps/web/app/[locale]/layout.tsx`, wording `envBand.staging`). Unset on production.

**26 Dec 2026, the sweep and the new form (0260).** On staging issue 359 kept 51 pictures of 56 and the five were not tried again (refused twice by the sweep of page pictures); the file gives all 56 a picture and no two applicants of it share a fingerprint. The sweep's kept fingerprints come from the old rule (five marks, whoever filed them). Marks of a form that finds its pictures by position are now left alone by the sweep. Open, for the old form: fingerprints kept under the old rule may hold real logos of applicants that file often; not looked at yet.
