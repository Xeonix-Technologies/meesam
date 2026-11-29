"use client";
import { useRef, useState, type DragEvent } from "react";

/**
 * "Load past issues" (Founder rulings 29 Nov 2026; migration 0118): the watch lead drops the folders of past
 * bulletins, as taken out of the registry's archives, many at a time. The files are grouped by the issue number of
 * the nearest folder that carries one (a folder kept inside another issue's folder is its own issue; a file whose
 * name carries another number stays with its folder), else of the file name; the same file found twice is taken
 * once. Each issue is packed here into one archive (zip, stored without compression) and sent
 * on its own, one after another, so that no single upload is larger than one issue. The issue date is proposed from
 * the date of the introduction file and can be corrected before loading. The server checks the role and the date.
 */
export interface PastLabels { drop: string; choose: string; source: string; issue: string; files: string; size: string; date: string; state: string; load: string; none: string;
  waiting: string; packing: string; sending: string; done: string; completed: string; already: string; noNumber: string; reason: string; errors: Record<string, string> }
interface Row { no: string; files: File[]; bytes: number; date: string; state: "waiting" | "packing" | "sending" | "done" | "completed" | "already" | "error"; problem?: string; detail?: string }
const settled = (r: Row) => r.state === "done" || r.state === "completed" || r.state === "already";

const CRC = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
const crc32 = (b: Uint8Array) => { let c = 0xffffffff; for (let i = 0; i < b.length; i++) c = CRC[(c ^ b[i]!) & 0xff]! ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const ymd = (ms: number) => { const d = new Date(ms); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`; };
const numbersIn = (text: string) => Array.from(text.matchAll(/(?:No\.?\s*|العدد\s*)(\d{2,4})/gi), (m) => m[1]!);
/** The issue a file belongs to: the number of the nearest folder that carries one, else the number in the file's own name. */
const issueOf = (path: string, name: string) => {
  const folders = path.split("/").slice(0, -1).filter(Boolean);
  for (let i = folders.length - 1; i >= 0; i--) { const found = numbersIn(folders[i]!); if (found.length) return found[found.length - 1]!; }
  return numbersIn(name)[0] ?? null;
};

/** A zip archive of the files, stored as they are (a PDF does not shrink): local headers, the files, the directory. */
async function zipOf(files: File[]): Promise<Blob> {
  // pieces are handed to Blob as they are; their sizes are counted here, so that nothing depends on how a compiler types a byte array
  const parts: BlobPart[] = []; const dir: BlobPart[] = []; let at = 0; let dirBytes = 0;
  const enc = new TextEncoder();
  for (let i = 0; i < files.length; i++) {
    const f = files[i]!;
    const data = new Uint8Array(await f.arrayBuffer());
    const latin = (f.name.match(/^[A-Za-z0-9 ]+/)?.[0] ?? "").trim().replace(/\s+/g, "_");
    const name = enc.encode(`${String(i + 1).padStart(2, "0")}${latin ? `-${latin}` : ""}.pdf`);
    const crc = crc32(data);
    const head = new DataView(new ArrayBuffer(30));
    head.setUint32(0, 0x04034b50, true); head.setUint16(4, 20, true); head.setUint16(8, 0, true); head.setUint32(14, crc, true);
    head.setUint32(18, data.length, true); head.setUint32(22, data.length, true); head.setUint16(26, name.length, true);
    const cd = new DataView(new ArrayBuffer(46));
    cd.setUint32(0, 0x02014b50, true); cd.setUint16(4, 20, true); cd.setUint16(6, 20, true); cd.setUint32(16, crc, true);
    cd.setUint32(20, data.length, true); cd.setUint32(24, data.length, true); cd.setUint16(28, name.length, true); cd.setUint32(42, at, true);
    parts.push(head.buffer as ArrayBuffer, name as unknown as BlobPart, data as unknown as BlobPart);
    dir.push(cd.buffer as ArrayBuffer, name as unknown as BlobPart);
    dirBytes += 46 + name.length;
    at += 30 + name.length + data.length;
  }
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true); end.setUint16(8, files.length, true); end.setUint16(10, files.length, true); end.setUint32(12, dirBytes, true); end.setUint32(16, at, true);
  return new Blob([...parts, ...dir, end.buffer as ArrayBuffer], { type: "application/zip" });
}

type Entry = { isFile: boolean; isDirectory: boolean; fullPath: string; file?: (ok: (f: File) => void, no: (e: unknown) => void) => void; createReader?: () => { readEntries: (ok: (e: Entry[]) => void, no: (e: unknown) => void) => void } };
async function walk(e: Entry, out: Array<{ file: File; path: string }>): Promise<void> {
  if (e.isFile && e.file) { const f = await new Promise<File>((ok, no) => e.file!(ok, no)); out.push({ file: f, path: e.fullPath }); return; }
  if (e.isDirectory && e.createReader) {
    const r = e.createReader();
    for (;;) { const lot = await new Promise<Entry[]>((ok, no) => r.readEntries(ok, no)); if (!lot.length) break; for (const x of lot) await walk(x, out); }
  }
}

export function PastIssues({ sources, locale, labels }: { sources: Array<{ id: string; label: string }>; locale: string; labels: PastLabels }) {
  const [rows, setRows] = useState<Row[]>([]);
  const [over, setOver] = useState(false);
  const [busy, setBusy] = useState(false);
  const [skipped, setSkipped] = useState(0);
  const [source, setSource] = useState(sources[0]?.id ?? "");
  const pick = useRef<HTMLInputElement>(null);

  const take = (found: Array<{ file: File; path: string }>) => {
    const by = new Map<string, File[]>(); let none = 0;
    for (const x of found) {
      if (!/\.pdf$/i.test(x.file.name)) continue;
      const no = issueOf(x.path, x.file.name);
      if (!no) { none += 1; continue; }
      const have = by.get(no) ?? [];
      // the same file kept in two folders of the same issue is taken once
      if (!have.some((f) => f.name === x.file.name && f.size === x.file.size)) by.set(no, [...have, x.file]);
    }
    setSkipped(none);
    setRows([...by.entries()].sort((a, b) => Number(a[0]) - Number(b[0])).map(([no, files]) => {
      const intro = files.find((f) => /intro|المقدمة/i.test(f.name));
      return { no, files: files.sort((a, b) => a.name.localeCompare(b.name)), bytes: files.reduce((n, f) => n + f.size, 0), date: ymd(intro?.lastModified ?? Math.min(...files.map((f) => f.lastModified))), state: "waiting" as const };
    }));
  };
  const drop = async (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault(); setOver(false);
    if (busy) return;
    const entries = Array.from(e.dataTransfer.items).map((i) => (i as DataTransferItem & { webkitGetAsEntry?: () => unknown }).webkitGetAsEntry?.() as Entry | null).filter((x): x is Entry => Boolean(x));
    const out: Array<{ file: File; path: string }> = [];
    for (const x of entries) await walk(x, out);
    take(out);
  };
  const load = async () => {
    setBusy(true);
    for (let i = 0; i < rows.length; i++) {
      if (settled(rows[i]!)) continue;
      const set = (p: Partial<Row>) => setRows((r) => r.map((x, k) => (k === i ? { ...x, ...p } : x)));
      // each way of failing says what it is: the files could not be read here, the server was not reached, or the server said why
      set({ state: "packing", problem: undefined, detail: undefined });
      let zip: Blob;
      try { zip = await zipOf(rows[i]!.files); } catch (e) { set({ state: "error", problem: "read", detail: String((e as Error)?.message ?? "").slice(0, 200) }); continue; }
      set({ state: "sending" });
      const form = new FormData();
      form.set("source", source); form.set("issue_no", rows[i]!.no); form.set("published_on", rows[i]!.date); form.set("locale", locale);
      form.set("file", zip, `Trademark Bulletin No. ${rows[i]!.no}.zip`);
      let res: Response;
      try { res = await fetch("/api/ops/intake/past", { method: "POST", body: form }); } catch (e) { set({ state: "error", problem: "network", detail: String((e as Error)?.message ?? "").slice(0, 200) }); continue; }
      const text = await res.text().catch(() => "");
      let out: { ok: boolean; completed?: boolean; already?: boolean; problem?: string; detail?: string };
      try { out = JSON.parse(text) as typeof out; } catch { out = { ok: false, problem: "server", detail: `HTTP ${res.status}` }; }
      set(out.ok ? { state: out.already ? "already" : out.completed ? "completed" : "done" } : { state: "error", problem: out.problem ?? "generic", detail: out.detail });
    }
    setBusy(false);
  };
  const mb = (n: number) => `${new Intl.NumberFormat(locale, { maximumFractionDigits: 0 }).format(n / 1048576)} MB`;
  return (
    <div>
      <div className={over ? "file-drop file-drop--over" : "file-drop"} onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={drop}>
        <div className="file-drop__hint">{labels.drop}</div>
        <button type="button" className="ms-btn ms-btn--quiet ms-btn--sm" disabled={busy} onClick={() => pick.current?.click()}>{labels.choose}</button>
        <input ref={pick} type="file" multiple hidden {...({ webkitdirectory: "" } as Record<string, string>)}
               onChange={(e) => take(Array.from(e.target.files ?? []).map((f) => ({ file: f, path: (f as File & { webkitRelativePath?: string }).webkitRelativePath || f.name })))} />
      </div>
      {skipped ? <p className="ms-cap">{labels.noNumber.replace("{n}", String(skipped))}</p> : null}
      {rows.length ? (
        <>
          <div className="ms-row" style={{ margin: "12px 0" }}>
            <label className="ms-field"><span className="ms-field__l">{labels.source}</span>
              <select className="ms-input" value={source} disabled={busy} onChange={(e) => setSource(e.target.value)}>{sources.map((s) => <option key={s.id} value={s.id}>{s.label}</option>)}</select></label>
            <button type="button" className="ms-btn" disabled={busy || !source} onClick={load}>{labels.load.replace("{n}", String(rows.filter((r) => !settled(r)).length))}</button>
          </div>
          <div className="ops-table"><table className="ms-table">
            <thead><tr><th>{labels.issue}</th><th>{labels.files}</th><th>{labels.size}</th><th>{labels.date}</th><th>{labels.state}</th></tr></thead>
            <tbody>
              {rows.map((r, i) => (
                <tr key={r.no}>
                  <td className="num">{r.no}</td><td className="num">{r.files.length}</td><td className="num">{mb(r.bytes)}</td>
                  <td><input type="date" className="ms-input" value={r.date} disabled={busy || settled(r)} onChange={(e) => setRows((x) => x.map((y, k) => (k === i ? { ...y, date: e.target.value } : y)))} /></td>
                  <td role="status">{r.state === "error" ? <><b>{labels.errors[r.problem ?? "generic"] ?? labels.errors.generic}</b>{r.detail ? <div className="ms-cap">{labels.reason.replace("{detail}", r.detail)}</div> : null}</> : labels[r.state]}</td>
                </tr>
              ))}
            </tbody>
          </table></div>
        </>
      ) : <p className="ms-cap">{labels.none}</p>}
    </div>
  );
}
