-- 0127 — The bulletin's picture taken as a mark's image is marked as such (Founder ruling 30 Nov 2026).
-- Ruling: the picture the registry printed is enough as the "clear image" for activation once the owner or the agency
-- has approved it, and Meesam keeps reminding them to add their own for the watch. From this version the application
-- writes {"source": "registry_bulletin"} on the image's document row when the picture is taken (core.document.extracted,
-- which an image never used). This migration marks the pictures taken on 30 Nov 2026 before the mark existed: at that
-- time the application filed them under the fixed name "bulletin.png". No schema change.
UPDATE core.document d
   SET extracted = jsonb_build_object('source', 'registry_bulletin')
 WHERE d.doc_type = 'IMG' AND d.file_name = 'bulletin.png' AND d.extracted IS NULL
   AND EXISTS (SELECT 1 FROM core.record r WHERE r.mark_image_doc_id = d.id);
