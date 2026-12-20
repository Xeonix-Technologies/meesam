/**
 * A time zone written as its distance from Greenwich ("GMT+4", «غرينتش+4») in place of its code ("Asia/Dubai"),
 * which read as English in the middle of an Arabic sentence (Founder's review of the Arabic pages, 20 Dec 2026).
 * Not the zone's name: "Gulf time" covers only the UAE and Oman, and the times beside it are already written this
 * way (Founder, 20 Dec 2026: "Keep 10:46 غرينتش+4"). The code itself is returned where the offset is not known.
 */
export function tzLabel(timezone: string, locale: string): string {
  try {
    const parts = new Intl.DateTimeFormat(locale === "ar" ? "ar" : "en-GB", { timeZone: timezone, timeZoneName: "shortOffset" }).formatToParts(new Date());
    return parts.find((p) => p.type === "timeZoneName")?.value ?? timezone;
  } catch {
    return timezone;
  }
}
