"use client";
import { useEffect, useRef } from "react";
import { usePathname } from "next/navigation";

/**
 * Times every page as the person in front of it lives it, and tells Meesam when one took longer than expected
 * (Founder, 16 Dec 2026; migration 0224). Two moments are measured: a page opened afresh (from the request to the
 * page having loaded) and a page reached from another one (from the click to the new page being on screen).
 * What is sent is the page's address with every number and identifier taken out, the time, and which of the two it
 * was: nothing of what the page shows, and nothing at all when the page was on time.
 */
export function PageTiming({ expectedMs }: { expectedMs: number }) {
  const pathname = usePathname();
  const clicked = useRef<number | null>(null);
  const first = useRef(true);

  useEffect(() => {
    // a click on a link of this site starts the clock for the page it leads to
    const onClick = (e: MouseEvent) => {
      const a = (e.target as Element | null)?.closest?.("a[href]") as HTMLAnchorElement | null;
      if (!a || a.target === "_blank" || e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return;
      try { if (new URL(a.href).origin !== window.location.origin) return; } catch { return; }
      clicked.current = performance.now();
    };
    document.addEventListener("click", onClick, true);
    return () => document.removeEventListener("click", onClick, true);
  }, []);

  useEffect(() => {
    if (first.current) {
      first.current = false;
      const report = () => {
        const nav = performance.getEntriesByType("navigation")[0] as PerformanceNavigationTiming | undefined;
        const ms = nav && nav.loadEventStart > 0 ? nav.loadEventStart - nav.startTime : performance.now();
        send(pathname, ms, "open", expectedMs);
      };
      if (document.readyState === "complete") report();
      else window.addEventListener("load", report, { once: true });
      return;
    }
    const from = clicked.current;
    clicked.current = null;
    if (from === null) return;
    // two frames on, the new page is on screen
    requestAnimationFrame(() => requestAnimationFrame(() => send(pathname, performance.now() - from, "move", expectedMs)));
  }, [pathname, expectedMs]);

  return null;
}

/** The address as it is kept: no language, and every part that is a number or an identifier written ":id". */
export function pagePattern(pathname: string): string {
  const parts = pathname.split("/").filter(Boolean);
  if (parts[0] === "en" || parts[0] === "ar") parts.shift();
  const out = parts.map((p) => (/^[a-z_-]+$/.test(p) ? p : ":id"));
  return `/${out.join("/")}`.slice(0, 120);
}

function send(pathname: string, ms: number, nav: "open" | "move", expectedMs: number): void {
  // a tab left in the background, or a clock that makes no sense, says nothing about the page
  if (!Number.isFinite(ms) || ms < expectedMs || ms > 600000 || document.visibilityState !== "visible") return;
  const body = JSON.stringify({ path: pagePattern(pathname), ms: Math.round(ms), nav });
  try {
    if (!navigator.sendBeacon?.("/api/timing", new Blob([body], { type: "application/json" }))) void fetch("/api/timing", { method: "POST", body, headers: { "content-type": "application/json" }, keepalive: true });
  } catch { /* a page that cannot report is not made slower for it */ }
}
