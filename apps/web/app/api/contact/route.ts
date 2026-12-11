import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession, requestMeta } from "@/lib/session";
import { EMAIL_RE, withinLimits } from "@/lib/auth";
import { addContact, CONTACT_TOPICS, notifyStaffOfFeedback, type ContactTopic } from "@/lib/public";
import { sendContactReceivedMail } from "@/lib/mail";

export const runtime = "nodejs";

/**
 * The public Contact form (migration 0163; Founder ruling 6 Dec 2026). Anyone may write, signed in or not. Against
 * spam: a field people never see (filled only by robots: the message is dropped and the visitor sees "sent"), and at
 * most 3 messages an hour per e-mail address and 10 per network address. The database checks every field again.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const back = `/${locale}/contact`;
  if (String(form.get("website") ?? "").trim() !== "") return go(req, back, { sent: "1" });
  const name = String(form.get("name") ?? "").replace(/\s+/g, " ").trim();
  const email = String(form.get("email") ?? "").trim().toLowerCase();
  const topicRaw = String(form.get("topic") ?? "");
  const body = String(form.get("body") ?? "").trim();
  if (name.length < 2 || name.length > 120) return go(req, back, { error: "name" });
  if (!EMAIL_RE.test(email) || email.length > 254) return go(req, back, { error: "email" });
  if (!CONTACT_TOPICS.includes(topicRaw as ContactTopic)) return go(req, back, { error: "topic" });
  if (body.length < 5 || body.length > 4000) return go(req, back, { error: "length" });
  const meta = await requestMeta();
  if (!(await withinLimits([[`contact:email:${email}`, 3, 60], [meta.ip ? `contact:ip:${meta.ip}` : null, 10, 60]]))) return go(req, back, { error: "limit" });
  try {
    await addContact({ name, email, topic: topicRaw as ContactTopic, body, locale }, await getSession().catch(() => null));
    // the writer is told it arrived and the System Administrators that one waits (Founder, 11 Dec 2026); neither failing undoes the message
    await Promise.allSettled([
      sendContactReceivedMail(email, name, locale, topicRaw),
      notifyStaffOfFeedback("contact", topicRaw),
    ]);
    return go(req, back, { sent: "1" });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "contact", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { error: "generic" });
  }
}
