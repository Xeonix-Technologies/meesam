"use client";

import { useEffect, useState } from "react";

/**
 * "Back" at the top of a staff page (Founder, 7 Dec 2026: "in operations console I don't have back button, I only have
 * it in the main browser"): goes to the page the person came from, as the browser's own button does. Shown only when
 * there is a page to go back to.
 */
export function BackButton({ label }: { label: string }) {
  const [can, setCan] = useState(false);
  useEffect(() => { setCan(window.history.length > 1); }, []);
  if (!can) return null;
  return (
    <div className="no-print">
      <button type="button" className="ms-link back-btn" onClick={() => window.history.back()}><span aria-hidden="true" className="back-btn__arrow">←</span> {label}</button>
    </div>
  );
}
