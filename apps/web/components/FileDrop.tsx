"use client";
import { useRef, useState, type DragEvent, type InputHTMLAttributes, type ReactNode } from "react";

/**
 * A file field that also takes a file dragged onto it (Founder, 29 Nov 2026). It is the ordinary file input with a
 * frame around it; without scripts it is a plain file input. With `auto` the form is sent as soon as a file is
 * chosen or dropped, so that uploading needs no second button. The server still checks type and size.
 */
export function FileDrop({ hint, auto, busyHint, ...input }: { hint: string; auto?: boolean; busyHint?: string } & Omit<InputHTMLAttributes<HTMLInputElement>, "type">) {
  const ref = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const [busy, setBusy] = useState(false);
  const send = () => { if (auto && ref.current?.files?.length && ref.current.form) { setBusy(true); ref.current.form.requestSubmit(); } };
  const drop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setOver(false);
    const files = e.dataTransfer?.files;
    if (!ref.current || !files || files.length === 0 || busy) return;
    // one file unless the field takes several
    const take = new DataTransfer();
    for (const f of Array.from(files).slice(0, input.multiple ? files.length : 1)) take.items.add(f);
    ref.current.files = take.files;
    ref.current.dispatchEvent(new Event("change", { bubbles: true }));
    send();
  };
  return (
    <div onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={drop}
         className={over || busy ? "file-drop file-drop--over" : "file-drop"} aria-busy={busy}>
      <input ref={ref} type="file" {...input} onChange={(e) => { input.onChange?.(e); send(); }} />
      <div className="file-drop__hint" role={busy ? "status" : undefined}>{busy ? busyHint ?? hint : hint}</div>
    </div>
  );
}

/**
 * The mark's image and the place to change it are one box (Founder, 29 Nov 2026: "make the space that shows the mark
 * image the same one where I can upload or drop the image"): the image shows inside the frame, and a file dropped on
 * it, or chosen by clicking it, is uploaded at once.
 */
export function ImageDrop({ action, locale, hint, busyHint, accept, children }: { action: string; locale: string; hint: string; busyHint: string; accept: string; children?: ReactNode }) {
  const ref = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const [busy, setBusy] = useState(false);
  const send = () => { if (ref.current?.files?.length && ref.current.form) { setBusy(true); ref.current.form.requestSubmit(); } };
  return (
    <form method="post" action={action} encType="multipart/form-data">
      <input type="hidden" name="locale" value={locale} />
      <label className={over || busy ? "image-drop image-drop--over" : "image-drop"} aria-busy={busy}
             onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)}
             onDrop={(e) => { e.preventDefault(); setOver(false); const f = e.dataTransfer?.files; if (!ref.current || !f?.length || busy) return; const take = new DataTransfer(); take.items.add(f[0]!); ref.current.files = take.files; send(); }}>
        {children}
        <span className="image-drop__hint" role={busy ? "status" : undefined}>{busy ? busyHint : hint}</span>
        <input ref={ref} type="file" name="file" accept={accept} required onChange={send} className="image-drop__input" />
      </label>
    </form>
  );
}
