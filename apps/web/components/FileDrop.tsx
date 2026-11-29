"use client";
import { useRef, useState, type DragEvent, type InputHTMLAttributes } from "react";

/**
 * A file field that also takes a file dragged onto it (Founder, 29 Nov 2026: "for uploading documents, images etc.
 * can we add drag and drop also"). It is the ordinary file input with a frame around it: choosing a file by the
 * button works as before, and without scripts it is a plain file input. The server still checks type and size.
 */
export function FileDrop({ hint, ...input }: { hint: string } & Omit<InputHTMLAttributes<HTMLInputElement>, "type">) {
  const ref = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const drop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setOver(false);
    const files = e.dataTransfer?.files;
    if (!ref.current || !files || files.length === 0) return;
    // one file unless the field takes several
    const take = new DataTransfer();
    for (const f of Array.from(files).slice(0, input.multiple ? files.length : 1)) take.items.add(f);
    ref.current.files = take.files;
    ref.current.dispatchEvent(new Event("change", { bubbles: true }));
  };
  return (
    <div onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={drop}
         style={{ border: over ? "2px solid currentColor" : "2px dashed currentColor", borderRadius: 10, padding: "14px 12px", opacity: over ? 1 : 0.85 }}>
      <input ref={ref} type="file" {...input} />
      <div className="ms-cap" style={{ marginTop: 6 }}>{hint}</div>
    </div>
  );
}
