"use client";

/** "Select all" over a column of tick boxes: ticks or clears every box of that name in the same form (Founder, 13 Dec 2026). */
export function TickAll({ name, label }: { name: string; label: string }) {
  return (
    <label className="ms-cap" style={{ whiteSpace: "nowrap", display: "inline-flex", gap: 6, alignItems: "center" }}>
      <input type="checkbox" aria-label={label} onChange={(e) => {
        const on = e.currentTarget.checked;
        e.currentTarget.form?.querySelectorAll<HTMLInputElement>(`input[type="checkbox"][name="${name}"]`).forEach((b) => { b.checked = on; });
      }} />
      {label}
    </label>
  );
}
