"use client";
import { useEffect, useRef, useState, type DragEvent, type InputHTMLAttributes, type ReactNode } from "react";

/**
 * A file field that also takes a file dragged onto it (Founder, 29 Nov 2026). It is the ordinary file input with a
 * frame around it; without scripts it is a plain file input. With `auto` the form is sent as soon as a file is
 * chosen or dropped, so that uploading needs no second button. The server still checks type and size.
 */
export function FileDrop({ hint, auto, busyHint, folderHint, kb, mb, ...input }: { hint: string; auto?: boolean; busyHint?: string; /** once scripts run, the browser's own "Choose File / No file chosen", which follows the device's language and not the page's, is not drawn: the sentence in the box is the link that opens the file window, and nothing else is written while no file is chosen. Once one is, its name and size are shown (Founder, 20 Dec 2026), the size in the wording given here ("{n} KB", "{n} MB") */ kb?: string; mb?: string; /** said when a folder is dropped: a folder cannot be sent, and the browser answers the form with an error page of its own (seen 5 Dec 2026) */ folderHint?: string } & Omit<InputHTMLAttributes<HTMLInputElement>, "type">) {
  const ref = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const [busy, setBusy] = useState(false);
  const [folder, setFolder] = useState(false);
  // the page's own button takes the place of the browser's only once scripts run: without them it stays a plain file input
  const [own, setOwn] = useState(false);
  const [picked, setPicked] = useState<Array<{ name: string; size: number }>>([]);
  useEffect(() => {
    setOwn(true);
    const el = ref.current;
    if (!el) return;
    const show = () => setPicked(Array.from(el.files ?? []).map((f) => ({ name: f.name, size: f.size })));
    show();
    el.addEventListener("change", show);
    return () => el.removeEventListener("change", show);
  }, []);
  const send = () => { if (auto && ref.current?.files?.length && ref.current.form) { setBusy(true); ref.current.form.requestSubmit(); } };
  const drop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setOver(false);
    const files = e.dataTransfer?.files;
    if (!ref.current || !files || files.length === 0 || busy) return;
    // a folder is not a file: it is left out and the person is told, the field keeps what it had
    const dirs = new Set<number>();
    Array.from(e.dataTransfer?.items ?? []).forEach((it, i) => { if (it.kind === "file" && it.webkitGetAsEntry?.()?.isDirectory) dirs.add(i); });
    const real = Array.from(files).filter((_, i) => !dirs.has(i));
    setFolder(dirs.size > 0);
    if (real.length === 0) return;
    // one file unless the field takes several
    const take = new DataTransfer();
    for (const f of real.slice(0, input.multiple ? real.length : 1)) take.items.add(f);
    ref.current.files = take.files;
    ref.current.dispatchEvent(new Event("change", { bubbles: true }));
    send();
  };
  return (
    <div onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={drop}
         className={over || busy ? "file-drop file-drop--over" : "file-drop"} aria-busy={busy}>
      <input ref={ref} type="file" {...input} className={own ? `${input.className ?? ""} file-drop__native`.trim() : input.className} onChange={(e) => { input.onChange?.(e); send(); }} />
      {own && kb && mb && picked.length ? (
        <ul className="file-drop__files" role="status">
          {picked.map((f, i) => <li key={i}><bdi className="file-drop__name">{f.name}</bdi><span className="file-drop__size">{f.size >= 1048576 ? mb.replace("{n}", (f.size / 1048576).toFixed(1)) : kb.replace("{n}", String(Math.max(1, Math.round(f.size / 1024))))}</span></li>)}
        </ul>
      ) : null}
      {/* the sentence itself opens the file window (Founder, 20 Dec 2026: no separate button; "Choose a file, or drag it here" is the link) */}
      {own && !busy
        ? <button type="button" className="file-drop__hint file-drop__link" onClick={() => ref.current?.click()}>{hint}</button>
        : <div className="file-drop__hint" role={busy ? "status" : undefined}>{busy ? busyHint ?? hint : hint}</div>}
      {folder && folderHint ? <div className="file-drop__hint file-drop__hint--warn" role="alert">{folderHint}</div> : null}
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
