"use client";

import Link from "next/link";

/**
 * "Forgot your password?" on the login page. The address already typed there goes with the visitor to the reset
 * page, so it is not asked for twice (Founder, 11 Dec 2026; the pages ruling of 29 Nov 2026: no step that asks what
 * Meesam can work out itself). Without scripts it is the plain link it always was.
 */
export function ForgotLink({ href, label }: { href: string; label: string }) {
  return (
    <Link href={href} className="muted" onClick={(e) => {
      const typed = (document.getElementById("email") as HTMLInputElement | null)?.value.trim() ?? "";
      if (!typed || typed.length > 254) return;
      e.preventDefault();
      window.location.assign(`${href}?email=${encodeURIComponent(typed)}`);
    }}>{label}</Link>
  );
}
