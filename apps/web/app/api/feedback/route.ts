import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { addFeedback, attachToFeedback, notifyStaffOfFeedback } from "@/lib/public";
import { putObject, vaultConfig } from "@/lib/s3";

export const runtime = "nodejs";

/** Screenshots with a note (Founder, 11 Dec 2026): three pictures at most, 5 MB each; the file's first bytes decide what it is, never its name. */
const MAX_SHOTS = 3;
const MAX_SHOT_BYTES = 5 * 1024 * 1024;
function pictureKind(b: Buffer): { ext: "png" | "jpg" | "webp"; type: string } | null {
  if (b.length > 8 && b.readUInt32BE(0) === 0x89504e47) return { ext: "png", type: "image/png" };
  if (b.length > 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { ext: "jpg", type: "image/jpeg" };
  if (b.length > 12 && b.toString("ascii", 0, 4) === "RIFF" && b.toString("ascii", 8, 12) === "WEBP") return { ext: "webp", type: "image/webp" };
  return null;
}

/** Feedback from a signed-in user (ruling R11; migration 0077): the account and user come from the session, never from the form. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/contact`);
  const back = `/${locale}/feedback`;
  const body = String(form.get("body") ?? "").trim();
  if (body.length < 5 || body.length > 4000) return go(req, back, { error: "length" });
  // the pictures are checked before anything is saved, so that a refused picture does not leave a note behind
  const shots: Array<{ body: Buffer; name: string; ext: string; type: string }> = [];
  for (const f of form.getAll("shots")) {
    if (!(f instanceof File) || f.size === 0) continue;
    if (shots.length >= MAX_SHOTS) return go(req, back, { error: "shotsCount" });
    if (f.size > MAX_SHOT_BYTES) return go(req, back, { error: "shotsSize" });
    const bytes = Buffer.from(await f.arrayBuffer());
    const kind = pictureKind(bytes);
    if (!kind) return go(req, back, { error: "shotsType" });
    shots.push({ body: bytes, name: f.name.slice(0, 120), ...kind });
  }
  try {
    const r = await addFeedback(session, body, String(form.get("page") ?? "").slice(0, 200) || null, locale);
    if (r === "limit") return go(req, back, { error: "limit" });
    let lost = false;
    if (shots.length) {
      try {
        const kept: Array<{ key: string; name: string; type: string; size: number }> = [];
        for (const [i, shot] of shots.entries()) {
          const key = `_feedback/${r.id}/${i + 1}.${shot.ext}`;
          await putObject(vaultConfig(), key, shot.body, shot.type);
          kept.push({ key, name: shot.name, type: shot.type, size: shot.body.length });
        }
        lost = !(await attachToFeedback(session, r.id, kept));
      } catch (e) {
        lost = true;
        console.error(JSON.stringify({ level: "error", at: "feedback.shots", message: (e as Error).message }));
      }
    }
    await notifyStaffOfFeedback("feedback", null);
    // the writer is told that the note arrived (Founder ruling 17 Dec 2026); a failure to send never fails the note
    try {
      const { sendFeedbackReceivedMail } = await import("@/lib/mail");
      await sendFeedbackReceivedMail(session.email, session.userName, locale === "ar" ? "ar" : "en", body, lost ? 0 : shots.length);
      console.log(`feedback.received sent to the writer (${session.email ? "address known" : "NO ADDRESS"})`);
    } catch (e) {
      console.error(JSON.stringify({ level: "warn", at: "feedback.received", message: (e as Error).message }));
    }
    return go(req, back, { saved: lost ? "noShots" : "1" });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "feedback", message: (e as Error).message }));
    return go(req, back, { error: "generic" });
  }
}
