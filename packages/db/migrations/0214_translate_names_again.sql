-- 0214 (Founder, 14 Dec 2026, scenario 6 step 5: "مجموعة should be Group not Majmouat Al Hathbour (L.L.C)"): the
-- translator's rules for names changed (worker, RULES 3: the ordinary words of a company's name are translated, the
-- name itself is not). The published marks of alerts already raised are translated again under the new rules, for the
-- languages of the accounts that hold the alerts; the stored translation is shown until the new one replaces it.
-- Nothing else is translated again: other marks get the new rules when they are next asked for.
BEGIN;

SELECT platform.enqueue_job('watch.translate', jsonb_build_object('issue_id', pm.issue_id, 'mark_id', pm.id, 'lang', x.lang), now(), 'watch.translate:' || pm.id || ':' || x.lang || ':r3')
  FROM (SELECT DISTINCT c.published_mark_id, a.account_id, a.registry_id FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id) a
  JOIN watch.published_mark pm ON pm.id = a.published_mark_id AND pm.registry_id = a.registry_id,
       LATERAL (SELECT DISTINCT left(u.locale::text, 2) AS lang FROM core.app_user u WHERE u.account_id = a.account_id AND u.status = 'active') x
 WHERE x.lang ~ '^[a-z]{2}$' AND pm.extraction -> 't' -> x.lang ->> 'rules' IS DISTINCT FROM '3';

COMMIT;
