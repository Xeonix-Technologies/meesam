"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";

/** Feedback, reachable from the top of every signed-in page (Founder, 11 Dec 2026), carrying the page it was pressed on. */
export function FeedbackLink({ locale, label }: { locale: string; label: string }) {
  const path = usePathname() ?? "";
  if (path.endsWith("/feedback")) return null;
  return <Link href={`/${locale}/feedback?from=${encodeURIComponent(path.slice(0, 200))}`} className="ms-btn ms-btn--quiet ms-fb">{label}</Link>;
}
