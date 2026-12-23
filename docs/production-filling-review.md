# Filling production once from staging: what crosses and what does not (for the Founder's review)

Status: **reviewed by the Founder 23 Dec 2026, every question ruled. Being built on staging; nothing has run on production.** Founder ruling 22 Dec 2026: "go for C".
Production is filled one time, on his word, with staging's published data and staff reference work.
Every account, trademark, client, document, alert and answer is left out. The step is reviewed before it runs.

## 1. Crosses (what registries published, as Meesam read it)

| What | Tables |
|---|---|
| Sources and their state | `watch.publication_source`, `watch.publication_schedule`, `watch.reuse_register` |
| Bulletins held | `watch.publication_issue`, with each bulletin's file copied from staging's bucket to production's |
| Marks and notices as read | `watch.published_mark`, `watch.published_mark_default`, `watch.published_notice`, `watch.read_part` |
| Pictures of published marks | `watch.page_image`, with the picture files copied between the buckets, and their picture vectors |
| Readings of a "?" in the print | `watch.print_word`, `watch.print_vocab`, `watch.print_fix` (only readings borne out by a bulletin, the official list, or typed from the page by staff) |
| E-mail printed with a mark | `watch.mark_email` (as printed and as corrected by staff), `watch.mark_email_change` |
| Meanings and logo words of published marks | kept with the published mark's reading |

## 2. Crosses (staff reference work)

| What | Tables |
|---|---|
| Approved groups of agent names, names decided to be different, agent or owner | `watch.agent_name_decision`, `watch.agent_name_apart`, `watch.agent_name_kind`, `watch.agent_known`, `watch.agent_form_word` |
| The registry's list of registered agents (names only) | `watch.registered_agent` |
| Weak words and the comparison levels in force | `watch.engine_config`, `watch.threshold`, `watch.weak_words_change`, `watch.word_equiv` |
| Goods and services lists | `registry.nice_*` (most arrive by migration already; the loaded lists are compared and completed) |

## 3. Left out (an account's, or made from an account's records)

`core.*` in full (accounts, logins, trademarks, clients, documents, appointments, passes, messages, payments);
`watch.alert`, `watch.candidate`, `watch.record_match`, `watch.record_meaning`, `watch.record_news`, `watch.watch_scope`,
`watch.alert_feedback`, `watch.same_mark_dismissed`, `watch.own_filing_suppression`, `watch.retro_report`,
`watch.print_fix_answer` (a holder's answer), `watch.agent_link` (ties a printed name to an account),
`watch.training_pair` rows made from a trademark record; `platform.*` in full (audit, notifications, feedback, imports, jobs).

A reading of a "?" whose only source is a holder's confirmation is left out with that answer.

## 4. Left out (staging's own working data)

Fetch and read logs (`watch.fetch_run`, `watch.fetch_incident`, `watch.read_run`, `watch.comparison_run`, `watch.logo_run`,
`watch.meaning_run`), the publications inbox (`watch.mail_intake`), `watch.read_test`, and the Figures page's saved state. (The test bench crosses: Section 5.)

## 5. The Founder's answers (23 Dec 2026)

1. **Contact details staff added for a printed name** (`watch.agent_contact`): "Cross".
2. **The test bench:** "C": everything crosses (`watch.bench_*`, `watch.eval_pair`, `watch.label_pair`, with the public sets' pictures and the UAE pairs judged by staff). He asked "Are you sure we will not need the test bench anymore?"; it is needed, and production then also holds a second copy.
3. **Other registries' bulletins:** "on pilot only UAE, more later"; asked whether staging's bulletins of the other registries should cross too, paused: "No". They stay on staging; what production already holds of them stays, paused; nothing is removed.
4. **Issues production already holds:** "leave them". Only the issues it lacks are added.

The readable copy for him is the Claude Doc "Meesam — Filling production once: review list".

## 6. How it runs (proposed)

1. A rehearsal on a copy first: the filling is run against a restored copy of production's backup, and the counts are shown to the Founder.
2. A fresh backup of production, restore tested, on the Backups page.
3. The filling, on his word, in one transaction: either all of it arrives or none.
4. A count page for him: bulletins, marks, notices, pictures on staging and on production, side by side.
5. After it, production's own watch runs on what arrived only for trademarks activated on production; no alert is e-mailed for a past issue (ruling of 29 Nov 2026).

## 7. Build notes (started 23 Dec 2026, on the Founder's "Start building the filling")

Found on mapping the tables that cross:

1. **Who did it.** Almost every table that crosses records the staff login that made the decision or added the file
   (`core.app_user`). Staging's staff logins do not exist on production and logins never cross. The filling therefore
   carries the work and leaves "who" empty, with a note on each carried row that it came from staging's filling and when.
   **Ruled 23 Dec 2026: "my name".** Where a carried row records the staff login that decided or added it, the Founder's
   production staff login is recorded as the one who brought the work in; each carried row is also listed in the
   filling's own log with the day it came.
2. **A published mark's ties to an account** (`watch.published_mark` points at `core.account`, `core.record`): never carried;
   production works its own ties out from the trademarks activated there.
3. **`watch.read_part` hangs on `watch.read_run`**, a log that was to stay on staging: the runs of the issues that cross
   are carried with them, as the record of how each issue was read.
4. **Order:** sources and register, then issues, marks, notices, parts, pictures; then readings and e-mails; then the
   staff's reference work; then the bench. Each row keeps its staging identifier, so a second run adds nothing twice.
5. **Files:** bulletin files and pictures are copied from staging's storage to production's; a row whose file did not
   arrive is not carried.
6. **Where the Founder decided the agent waits** (23 Dec: "B"): his agent is invited after the filling.

7. **How the filling knows what to change (decided 23 Dec, after a first attempt to list the columns from the migration
   files gave wrong answers):** it asks production's own database which columns of each crossing table point at a
   login, an account, a trademark record or a file, at the moment it runs. A column pointing at a login gets the
   Founder's production staff login; one pointing at an account or a trademark record is left empty; a file column
   has its file copied. The rehearsal prints that list, table by table, for the Founder to read before the real run.
8. **How it runs:** a job on production's worker, started by a System Administrator from a staff page, first as a
   rehearsal (everything is done inside one step that is then undone, and the counts are shown), then for real.
   It needs two settings on worker-prod that the Founder enters in Railway and removes afterwards: a read-only link
   to staging's database and read access to staging's publications storage.
