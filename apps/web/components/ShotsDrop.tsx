"use client";
import { useEffect, useState } from "react";
import { FileDrop } from "./FileDrop";

/**
 * Screenshots for a feedback note (Founder, 11 Dec 2026): dropped on the box, chosen from the computer, or pasted
 * (a screenshot just taken is on the clipboard: Ctrl+V anywhere on the page puts it in the box). The names of the
 * pictures waiting are listed; the server checks their kind, size and number.
 */
export function ShotsDrop({ id, name, hint, max, waiting, choose, none }: { id: string; name: string; hint: string; max: number; choose?: string; none?: string; /** "{n} picture(s) ready to send:" */ waiting: string }) {
  const [names, setNames] = useState<string[]>([]);
  useEffect(() => {
    const input = document.getElementById(id) as HTMLInputElement | null;
    if (!input) return;
    const show = () => setNames(Array.from(input.files ?? []).map((f) => f.name));
    const paste = (e: ClipboardEvent) => {
      const got = Array.from(e.clipboardData?.files ?? []).filter((f) => f.type.startsWith("image/"));
      if (!got.length) return;
      e.preventDefault();
      const take = new DataTransfer();
      for (const f of [...Array.from(input.files ?? []), ...got].slice(0, max)) take.items.add(f);
      input.files = take.files;
      input.dispatchEvent(new Event("change", { bubbles: true }));
    };
    input.addEventListener("change", show);
    document.addEventListener("paste", paste);
    return () => { input.removeEventListener("change", show); document.removeEventListener("paste", paste); };
  }, [id, max]);
  return (
    <div>
      <FileDrop id={id} name={name} hint={hint} choose={choose} none={none} accept=".png,.jpg,.jpeg,.webp" multiple />
      {names.length ? <p className="ms-cap" role="status">{waiting.replace("{n}", String(names.length))} <bdi>{names.join(", ")}</bdi></p> : null}
    </div>
  );
}
