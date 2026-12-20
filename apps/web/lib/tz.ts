/**
 * A time zone's name as people say it ("Gulf Standard Time", «توقيت الخليج») in place of its code ("Asia/Dubai"),
 * which read as English in the middle of an Arabic sentence (Founder's review of the Arabic pages, 20 Dec 2026).
 * The code itself is returned where the name is not known.
 */
export function tzLabel(timezone: string, locale: string): string {
  try {
    const parts = new Intl.DateTimeFormat(locale === "ar" ? "ar" : "en-GB", { timeZone: timezone, timeZoneName: "long" }).formatToParts(new Date());
    return parts.find((p) => p.type === "timeZoneName")?.value ?? timezone;
  } catch {
    return timezone;
  }
}
