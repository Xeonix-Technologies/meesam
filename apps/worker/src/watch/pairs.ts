/**
 * Reading a form printed in two languages side by side (MoET's bulletin since 7 Dec 2026; Founder, 25 Dec 2026).
 * Each notice opens with a sentence that names the applicant and the agent, then gives its particulars as lines of
 * "label, value, the same value in the other language", a table of goods by class, and a closing sentence that
 * states the time to oppose and its last day. The file gives every Arabic letter as a piece of its own, in the form
 * it has on the page and in the order it stands there, so a line is put together here: pieces into words by the
 * shape of each letter and the room between them, a run of Arabic turned round, the page forms of the letters back to the letters themselves.
 *
 * Nothing about a registry is written here. The line a notice opens with, the labels, where the value column
 * begins and ends, the heading and the columns of the table, the closing sentence and what is taken from it all
 * come from the source's settings (fetch_spec.read.forms, layout "pairs").
 *
 * This module is pure (words in, entries out) so it can be checked against whole bulletins outside the worker.
 */
import { tight, type Entry, type FormSpec, type LPage, type LWord } from "./labels.js";

const AR = /[؀-ۿݐ-ݿﭐ-﷿ﹰ-﻿]/;
/**
 * The shapes of a letter that joins the letter after it (its form at the start or in the middle of a word). After
 * such a shape the word goes on, however much room the page leaves; after any other shape only the room tells.
 */
const JOINS_ON = new Set([..."\uFE77\uFE79\uFE7B\uFE7D\uFE7F\uFE8B\uFE8C\uFE91\uFE92\uFE97\uFE98\uFE9B\uFE9C\uFE9F\uFEA0\uFEA3\uFEA4\uFEA7\uFEA8\uFEB3\uFEB4\uFEB7\uFEB8\uFEBB\uFEBC\uFEBF\uFEC0\uFEC3\uFEC4\uFEC7\uFEC8\uFECB\uFECC\uFECF\uFED0\uFED3\uFED4\uFED7\uFED8\uFEDB\uFEDC\uFEDF\uFEE0\uFEE3\uFEE4\uFEE7\uFEE8\uFEEB\uFEEC\uFEF3\uFEF4\uFB58\uFB59\uFB7C\uFB7D\uFB90\uFB91\uFB94\uFB95\uFBFE\uFBFF"]);
const NEUTRAL = /^[\s.,،؛:;()\-\/'"«»!?؟ـ0-9٠-٩%&+]+$/;

/** what the settings of a "pairs" form add to FormSpec */
export interface PairsSpec {
  /** the value column: a word that begins at or after `value_from` and before `other_from` is the value */
  value_from: number; other_from: number;
  /** the opening sentence: each field is what stands after `after` and before `before` (both written without spaces) */
  /** `half: "other"`: taken from the other language's half of the sentence (the words at or after `other_from`) */
  opening?: Array<{ field: string; after: string; before?: string; half?: "near" | "other" }>;
  /** the table: a pattern that tells a line of its heading (tested against the whole line written without spaces) and its columns from the left (`rtl`: a column set from the right) */
  table?: { head: string; columns: Array<{ field: string; to: number; rtl?: boolean }> };
  /** taken from the closing sentence (written without spaces): the first group of each pattern */
  closing?: Array<{ field: string; pattern: string }>;
  /** a field left empty takes the value of another (the name printed in one language only) */
  fallback?: Record<string, string>;
  /** a field left empty is taken from another field's text (written without spaces): every first group of `pattern` */
  derive?: Array<{ field: string; from: string; pattern: string }>;
  /** pairs of fields: the first is dropped where it says the same as the second */
  same?: Array<[string, string]>;
  /** a value that stands for "nothing" */
  empty?: string;
}

interface Line { y: number; words: LWord[] }

function linesOf(words: LWord[], tolerance: number): Line[] {
  const ws = [...words].sort((a, b) => a.y - b.y || a.x - b.x);
  const out: Line[] = [];
  for (const w of ws) {
    const last = out[out.length - 1];
    if (last && w.y - last.y <= tolerance) last.words.push(w); else out.push({ y: w.y, words: [w] });
  }
  return out;
}

/** The letters as written, from the forms they have on the page ("ﻟ" back to "ل", "ﻻ" to "لا"). */
const letters = (s: string) => s.normalize("NFKC");

/**
 * Words standing on one line, as they are read. Arabic pieces closer than `gap` of a letter's height are one word
 * (measured on issue 358: up to 9% of the height inside a word, the widest after ر or ز before ي; 11% and more
 * between two words). A run of Arabic pieces (with
 * the marks and figures between them) is read from its right end; Latin words and figures keep their own order.
 */
export function textOf(words: LWord[], rtl = false, gap = 0.105): string {
  const ws = [...words].sort((a, b) => a.x - b.x);
  // pagesOf turned every piece that holds an Arabic letter round; a single letter is unchanged, a longer piece is turned back
  const piece = (w: LWord) => (AR.test(w.t) && w.t.length > 1 ? [...w.t].reverse().join("") : w.t);
  type Tok = { t: string; ar: boolean; neutral: boolean; endsNeutral: boolean; x: number; x2: number };
  const toks: Tok[] = [];
  let prev: LWord | null = null;
  for (const w of ws) {
    const t = piece(w);
    const last = toks[toks.length - 1];
    // how close two pieces must stand to be one word: Arabic letters come one by one and are joined; a mark of punctuation
    // joins an Arabic word only when it touches it; a Latin word is already whole and joins nothing but what touches it
    const d = prev ? w.x - prev.x2 : 99;
    const arNow = AR.test(t); const neutralNow = NEUTRAL.test(t);
    const join = last !== undefined && prev !== null && (
      last.ar && arNow && !last.endsNeutral ? d < gap * w.h || (d < 0.3 * w.h && t.length === 1 && JOINS_ON.has(t))
        : (last.ar || arNow) && (neutralNow || last.endsNeutral) && (last.ar || last.neutral) && (arNow || neutralNow) ? d < 0.087 * w.h
          : d < 0.3);
    if (last && join) { last.t += t; last.x2 = w.x2; last.ar = last.ar || arNow; last.neutral = last.neutral && neutralNow; last.endsNeutral = neutralNow; }
    else toks.push({ t, ar: arNow, neutral: neutralNow, endsNeutral: neutralNow, x: w.x, x2: w.x2 });
    prev = w;
  }
  // a bracket inside a run read from the right opens where it seems to close
  const mirror = (t: string) => t.replace(/[()\[\]]/g, (c) => (({ "(": ")", ")": "(", "[": "]", "]": "[" }) as Record<string, string>)[c] ?? c);
  const hasLatin = (t: string) => /[A-Za-zÀ-ɏ]/.test(t);
  // a line set from the right (the Arabic half of the page, an Arabic column) is read from its right end as a whole: a figure at
  // its left end comes last ("... في الفئة 38"), and a run of Latin words inside it keeps its own order. A line set from the
  // left that holds Arabic (the English half) keeps its order, and only each run of Arabic is turned
  if (rtl) {
    const rev = [...toks].reverse();
    const parts: string[] = [];
    for (let i = 0; i < rev.length; i++) {
      const x = rev[i]!;
      if (x.ar) { parts.push(mirror([...x.t].reverse().join(""))); continue; }
      if (!hasLatin(x.t)) { parts.push(mirror(x.t)); continue; }
      let j = i;
      for (let k = i + 1; k < rev.length && !rev[k]!.ar; k++) if (hasLatin(rev[k]!.t)) j = k;
      parts.push(...rev.slice(i, j + 1).reverse().map((y) => y.t));
      i = j;
    }
    return letters(parts.join(" ")).replace(/\s+/g, " ").trim();
  }
  // otherwise: runs of Arabic tokens, with the neutral ones standing between two of them
  const out: string[] = [];
  for (let i = 0; i < toks.length; i++) {
    if (!toks[i]!.ar) { out.push(toks[i]!.t); continue; }
    let j = i;
    for (let k = i + 1; k < toks.length && (toks[k]!.ar || toks[k]!.neutral); k++) if (toks[k]!.ar) j = k;
    const run = toks.slice(i, j + 1).reverse().map((x) => mirror(x.ar ? [...x.t].reverse().join("") : x.t));
    out.push(run.join(" "));
    i = j;
  }
  return letters(out.join(" ")).replace(/\s+/g, " ").trim();
}

/** Reads the notices of one "pairs" form from pages given one after another. */
export class PairsReader {
  private e: Entry | null = null;
  private field: string | null = null;
  private mode: "opening" | "fields" | "table" | "closing" | "after" = "after";
  private opening: string[] = [];
  private openingOther: string[] = [];
  private closing: string[] = [];
  private readonly f: FormSpec;
  private readonly p: PairsSpec;
  private readonly labels: Array<{ key: string; field: string }>;
  private readonly start: string;
  private readonly end: string | null;
  private readonly skip: string[];
  private readonly head: RegExp | null;

  constructor(f: FormSpec) {
    this.f = f;
    this.p = f.pairs ?? { value_from: 0, other_from: Infinity };
    this.labels = (f.labels ?? []).map((l) => ({ key: tight(l.label), field: l.field })).sort((a, b) => b.key.length - a.key.length);
    this.start = tight(f.start ?? "");
    this.end = f.end ? tight(f.end) : null;
    this.skip = (f.skip ?? []).map(tight).filter(Boolean);
    try { this.head = this.p.table ? new RegExp(this.p.table.head, "u") : null; } catch { this.head = null; }
  }

  private put(field: string, text: string) {
    if (!this.e) return;
    const t = text.trim();
    if (!(field in this.e.fields)) this.e.fields[field] = "";
    if (!t || t === (this.p.empty ?? "")) return;
    this.e.fields[field] = this.e.fields[field] ? `${this.e.fields[field]} ${t}` : t;
  }

  private closeOpening() {
    if (!this.e || (!this.opening.length && !this.openingOther.length)) return;
    for (const half of ["near", "other"] as const) {
      const text = (half === "near" ? this.opening : this.openingOther).join(" ").replace(/\s+/g, " ");
      // places in the spaced text of the letters of its text without spaces
      const at: number[] = []; let bare = "";
      for (let i = 0; i < text.length; i++) if (tight(text[i]!) !== "") { at.push(i); bare += text[i]!; }
      for (const o of (this.p.opening ?? []).filter((x) => (x.half ?? "near") === half)) {
        const a = bare.indexOf(tight(o.after));
        if (a < 0) continue;
        const from = a + tight(o.after).length;
        const b = o.before ? bare.indexOf(tight(o.before), from) : -1;
        const to = b < 0 ? bare.length : b;
        this.put(o.field, to > from ? text.slice(at[from]!, (at[to - 1] ?? text.length - 1) + 1) : "");
      }
    }
    // where one half prints nothing for a field, the other half's value stands for it
    for (const [field, from] of Object.entries(this.p.fallback ?? {})) {
      if (!this.e.fields[field] && this.e.fields[from]) this.e.fields[field] = this.e.fields[from]!;
    }
    this.opening = []; this.openingOther = [];
  }

  private closeEntry(): Entry | null {
    const e = this.e;
    if (!e) return null;
    this.closeOpening();
    if (this.closing.length) {
      const bare = tight(this.closing.join(" "));
      for (const c of this.p.closing ?? []) {
        try { const m = new RegExp(c.pattern, "u").exec(bare); if (m?.[1]) this.put(c.field, m[1]); } catch { /* a pattern that cannot be read takes nothing */ }
      }
    }
    // a column that only repeats another (the goods printed in the same language twice) is kept once
    for (const [a, b] of this.p.same ?? []) if (e.fields[a] && tight(e.fields[a]!) === tight(e.fields[b] ?? "")) delete e.fields[a];
    // a field left empty that another field states in words ("class number: 29" written inside the goods)
    for (const d of this.p.derive ?? []) {
      if (e.fields[d.field]) continue;
      try {
        const found = [...tight(e.fields[d.from] ?? "").matchAll(new RegExp(d.pattern, "gu"))].map((m) => m[1]).filter(Boolean);
        if (found.length) e.fields[d.field] = [...new Set(found)].join(" ");
      } catch { /* a pattern that cannot be read takes nothing */ }
    }
    this.e = null; this.field = null; this.opening = []; this.openingOther = []; this.closing = []; this.mode = "after";
    return e;
  }

  feed(page: LPage, pageNo: number): Entry[] {
    const done: Entry[] = [];
    const f = this.f; const p = this.p;
    const top = f.top ?? 0; const bottom = f.bottom ?? page.height;
    const body = page.words.filter((w) => w.y >= top && w.y < bottom);
    for (const line of linesOf(body, 3)) {
      const near = line.words.filter((w) => w.x < p.other_from);       // this language's half of the page
      const left = near.filter((w) => w.x < p.value_from);
      const nearText = textOf(near);
      const nearTight = tight(nearText);
      const whole = tight(textOf(line.words));
      if (!nearTight && this.mode === "opening" && this.e) { this.openingOther.push(textOf(line.words.filter((w) => w.x >= p.other_from), true)); continue; }
      if (!nearTight && this.mode !== "table") continue;
      if (this.start && nearTight.startsWith(this.start)) {
        const was = this.closeEntry(); if (was) done.push(was);
        this.e = { form: f.key, page: pageNo, page_to: pageNo, fields: {}, unplaced: [], at: { _start: { page: pageNo, y: line.y / page.height }, _end: { page: pageNo, y: line.y / page.height } } };
        this.mode = "opening"; this.opening = [nearText]; this.openingOther = [textOf(line.words.filter((w) => w.x >= p.other_from), true)];
        continue;
      }
      if (!this.e) continue;
      this.e.page_to = pageNo;
      if (this.e.at) this.e.at._end = { page: pageNo, y: line.y / page.height };
      if (this.skip.some((s) => nearTight === s || whole === s)) continue;
      if (this.end && nearTight.startsWith(this.end)) { this.closeOpening(); this.mode = "closing"; this.closing = [nearText]; this.field = null; continue; }
      if (this.mode === "closing") { this.closing.push(nearText); continue; }
      if (this.head && this.head.test(whole)) { this.closeOpening(); this.mode = "table"; this.field = null; continue; }
      // a label: the words left of the value column, exactly
      const leftTight = tight(textOf(left));
      const label = leftTight ? this.labels.find((l) => leftTight === l.key) : undefined;
      if (label) {
        this.closeOpening();
        this.mode = "fields"; this.field = label.field;
        if (this.e.at && !(label.field in this.e.at)) this.e.at[label.field] = { page: pageNo, y: line.y / page.height };
        this.put(label.field, textOf(near.filter((w) => w.x >= p.value_from)));
        continue;
      }
      if (this.mode === "opening") { this.opening.push(nearText); this.openingOther.push(textOf(line.words.filter((w) => w.x >= p.other_from), true)); continue; }
      if (this.mode === "table" && p.table) {
        let from = -Infinity;
        for (const c of p.table.columns) {
          const cell = line.words.filter((w) => w.x >= from && w.x < c.to);
          if (cell.length) this.put(c.field, textOf(cell, c.rtl === true));
          from = c.to;
        }
        continue;
      }
      if (this.mode === "fields" && this.field) {
        // a value that runs on: lines with nothing in the label column
        if (left.length === 0) { this.put(this.field, nearText); continue; }
      }
      if (nearText) this.e.unplaced.push(nearText);
    }
    return done;
  }

  end_(): Entry[] {
    const e = this.closeEntry();
    return e ? [e] : [];
  }
}
