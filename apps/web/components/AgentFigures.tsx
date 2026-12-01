"use client";

import { useMemo, useState } from "react";

export interface AgentFigureRow { rank: number; name: string; marks: string; share: string; national: string; international: string; seen: string;
  /** on the registry's own list of registered agents: shown with a star */ registered: boolean;
  /** marks per year, in the order of the year columns */ years: string[];
  /** said under the name when more than one printed spelling is counted on the line */ spellings?: string }

/**
 * Operations Console → Figures: the list of agents with a search box (Founder, 29 Nov 2026). The search looks in the
 * name as printed, whatever the letter case, Arabic diacritics or the forms of alef, and keeps each agent's place in
 * the whole list. Nothing leaves the page: the rows were counted on the server and are only filtered here.
 */
const fold = (v: string) => v.toLowerCase().normalize("NFKD").replace(/[\u064B-\u0655\u0640]/g, "").replace(/[\u0623\u0625\u0622]/g, "\u0627").replace(/\u0649/g, "\u064A").replace(/\u0629/g, "\u0647").replace(/\s+/g, " ").trim();

export function AgentFigures({ rows, labels }: { rows: AgentFigureRow[]; labels: { search: string; found: string; none: string; head: string[]; star: string; onlyStar: string } }) {
  const [q, setQ] = useState("");
  const [only, setOnly] = useState(false);
  const folded = useMemo(() => rows.map((r) => fold(r.name)), [rows]);
  const want = fold(q);
  const shown = rows.filter((r, i) => (!want || folded[i]!.includes(want)) && (!only || r.registered));
  const anyStar = rows.some((r) => r.registered);
  return (
    <>
      <label className="ms-field" style={{ maxInlineSize: 420 }}>
        <span className="ms-field__l">{labels.search}</span>
        <input className="ms-input" type="search" value={q} onChange={(e) => setQ(e.target.value)} dir="auto" />
      </label>
      {anyStar ? <label className="ms-row" style={{ gap: 6, alignItems: "center" }}><input type="checkbox" checked={only} onChange={(e) => setOnly(e.target.checked)} /><span><span className="fig-star" aria-hidden="true">★</span> {labels.onlyStar}</span></label> : null}
      <p className="ms-cap" role="status">{labels.found.replace("{n}", String(shown.length)).replace("{of}", String(rows.length))}</p>
      {shown.length === 0 ? <p className="ms-sub">{labels.none}</p> : (
        <div className="ms-table-wrap"><table className="ms-table"><thead><tr>{labels.head.map((h, i) => <th key={i}>{h}</th>)}</tr></thead>
          <tbody>
            {shown.map((a) => (
              <tr key={a.rank}><td className="num">{a.rank}</td><td>{a.registered ? <span className="fig-star" title={labels.star} aria-label={labels.star} role="img">★</span> : null} <bdi>{a.name}</bdi>{a.spellings ? <div className="ms-cap">{a.spellings}</div> : null}</td><td className="num"><b>{a.marks}</b></td><td className="num">{a.share}</td>
                {a.years.map((y, k) => <td key={k} className="num">{y}</td>)}
                <td className="num">{a.national}</td><td className="num">{a.international}</td><td className="ms-cap">{a.seen}</td></tr>
            ))}
          </tbody></table></div>
      )}
    </>
  );
}
