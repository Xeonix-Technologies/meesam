# Filling production once from staging: what crosses and what does not (for the Founder's review)

Status: **draft for review, 23 Dec 2026. Nothing has been built or run.** Founder ruling 22 Dec 2026: "go for C".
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
`watch.meaning_run`), the publications inbox (`watch.mail_intake`), the test bench (`watch.bench_*`, `watch.eval_pair`,
`watch.label_pair`, `watch.read_test`), and the Figures page's saved state.

## 5. Questions for the Founder

1. **Contact details staff added for a printed name** (`watch.agent_contact`): cross, or leave on staging? They are staff's own notes, never shown to an account.
2. **The test bench** (the lead's pairs, the public sets): leave on staging (proposed), or bring it to production too?
3. **Other registries' bulletins** (US, Türkiye and the rest held on staging): the pilot is "UAE only". Proposed: carry the UAE's only; the others stay on staging until a registry is chosen.
4. **Production already holds some issues** (UAE to 1 Dec, some US and Türkiye). Proposed: an issue production already holds is left as it is; only issues it lacks are added.

## 6. How it runs (proposed)

1. A rehearsal on a copy first: the filling is run against a restored copy of production's backup, and the counts are shown to the Founder.
2. A fresh backup of production, restore tested, on the Backups page.
3. The filling, on his word, in one transaction: either all of it arrives or none.
4. A count page for him: bulletins, marks, notices, pictures on staging and on production, side by side.
5. After it, production's own watch runs on what arrived only for trademarks activated on production; no alert is e-mailed for a past issue (ruling of 29 Nov 2026).
