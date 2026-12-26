-- 0252 — MoET's bulletin since 7 Dec 2026: the accepted marks are read by rules
-- Founder, 25 Dec 2026, after his telephone talk with MoET (the layout stays; the issues since 7 Dec stand as
-- published) and his word "continue": the reading rules for the new form are written. Each issue is now an archive
-- of separate files, one per part; "Filed Accepted Trademarks" prints every mark on a form in two languages side by
-- side, and closes it with the time to oppose and its last day. The worker reads such a form with layout "pairs"
-- (apps/worker/src/watch/pairs.ts); everything about the form is the settings below. The file is read as MoET made
-- it (`prepare: none`); the old form's settings are untouched, so the issues up to 355 are read as before.
-- The names are taken from the Arabic half of the opening sentence, as the old form printed them, and the names of
-- the English half are kept beside them; where one half prints a dash the other half's name stands.
-- Checked outside the worker against the Founder's own copies of issues 357 to 373: 619 notices, the number each
-- file itself counts, every one complete. The other parts (renewals, cancellations, changes) are not read yet.
-- Settings only.
BEGIN;

UPDATE watch.publication_source s
   SET fetch_spec = jsonb_set(s.fetch_spec, '{read,forms}', (s.fetch_spec -> 'read' -> 'forms') || jsonb_build_array($f$
{
  "key": "accepted_2026",
  "kind": "marks",
  "layout": "pairs",
  "title": "FiledAcceptedTrademarks",
  "start": "The Trademark department announces",
  "pairs": {
    "value_from": 128,
    "other_from": 298,
    "empty": "-",
    "opening": [
      {
        "field": "applicant",
        "after": "مقدمالطلب:",
        "before": "بطلبتسجيل",
        "half": "other"
      },
      {
        "field": "agent",
        "after": "وكيله:",
        "half": "other"
      },
      {
        "field": "applicant_en",
        "after": "theapplicant:",
        "before": "hasrequested"
      },
      {
        "field": "agent_en",
        "after": "hisagent:"
      }
    ],
    "table": {
      "head": "Classnumber|رقمالفئة/",
      "columns": [
        {
          "field": "goods_en",
          "to": 210
        },
        {
          "field": "goods",
          "to": 400
        },
        {
          "field": "classes",
          "to": 9999
        }
      ]
    },
    "closing": [
      {
        "field": "oppose_days",
        "pattern": "within(\\d+)days"
      },
      {
        "field": "oppose_until",
        "pattern": "endon(\\d{2}-\\d{2}-\\d{4})"
      }
    ],
    "fallback": {
      "applicant": "applicant_en",
      "agent": "agent_en"
    },
    "derive": [
      {
        "field": "classes",
        "from": "goods",
        "pattern": "رقمالفئة:(\\d{1,2})"
      }
    ],
    "same": [
      [
        "goods_en",
        "goods"
      ]
    ]
  },
  "labels": [
    {
      "label": "The trademark:",
      "field": "mark"
    },
    {
      "label": "Filed with number:",
      "field": "number"
    },
    {
      "label": "Filing date:",
      "field": "filed"
    },
    {
      "label": "Priority Number:",
      "field": "priority_no"
    },
    {
      "label": "Request Date:",
      "field": "priority_date"
    },
    {
      "label": "Nationality:",
      "field": "priority_country"
    },
    {
      "label": "Trademark Name:",
      "field": "name"
    },
    {
      "label": "Trademark Translation:",
      "field": "translation"
    },
    {
      "label": "Request Type:",
      "field": "request_type"
    },
    {
      "label": "Trademark Type:",
      "field": "type"
    },
    {
      "label": "Trademark description:",
      "field": "description"
    },
    {
      "label": "Stipulations:",
      "field": "stipulations"
    },
    {
      "label": "Publication number:",
      "field": "publication_no"
    },
    {
      "label": "Publication date:",
      "field": "published"
    }
  ],
  "skip": [
    "Trademark Details",
    "Priority data",
    "Filed Accepted Trademarks",
    "This is to distinguish the goods or services falling into the categories:"
  ],
  "end": "Anyone who has an objection",
  "prepare": "none"
}
$f$::jsonb)), updated_at = now()
  FROM registry.registry g
 WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin' AND s.fetch_spec -> 'read' ->> 'method' = 'labels'
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') f WHERE f ->> 'key' = 'accepted_2026');

COMMIT;
