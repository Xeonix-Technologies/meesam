"use client";

import { useMemo, useState } from "react";

export interface AgentFigureRow { rank: number; name: string; marks: string; share: string;  seen: string;
  /** on the registry's own list of registered agents: shown with a star */ registered: boolean;
  /** marks per year, in the order of the year columns */ years: string[];
  /** said under the name when more than one printed spelling is counted on the line */ spellings?: string;
  /** the key the name is counted under: what a move names */ id: string;
  /** the marks as a number, for the groups */ count: number;
  /** agent or owner: sorted by Meesam, or placed by a person */ kind: "agent" | "owner"; placed: boolean;
  /** marked by hand as a known agent, not on the registry's list */ known: boolean }
export interface AgentFigureLabels { search: string; found: string; none: string; head: string[]; star: string; onlyStar: string;
  agents: string; owners: string; ownersNote: string; toOwners: string; toAgents: string; placed: string; show: string; hide: string;
  /** one label for each band, in the order of BANDS */ bands: string[]; bandSum: string; allBands: string; seeMarks: string; knownStar: string; addKnown: string; removeKnown: string }

/** The groups by number of marks (Founder, 1 Dec 2026): 100 and more, 50 to 99, 10 to 49, 2 to 9, and 1. The lower bound of each. */
const BANDS = [100, 50, 10, 2, 1];
const bandOf = (c: number) => { const i = BANDS.findIndex((b) => c >= b); return i < 0 ? BANDS.length - 1 : i; };
/** a group with more names than this starts folded, so that the page stays short; a search opens every group */
const FOLD_OVER = 150;

/**
 * Operations Console → Figures: the list of agents with a search box (Founder, 29 Nov 2026). The search looks in the
 * name as printed, whatever the letter case, Arabic diacritics or the forms of alef, and keeps each agent's place in
 * the whole list. Nothing leaves the page: the rows were counted on the server and are only filtered here.
 */
const fold = (v: string) => v.toLowerCase().normalize("NFKD").replace(/[\u064B-\u0655\u0640]/g, "").replace(/[\u0623\u0625\u0622]/g, "\u0627").replace(/\u0649/g, "\u064A").replace(/\u0629/g, "\u0647").replace(/\s+/g, " ").trim();

export function AgentFigures({ rows, labels, locale, registry, canMove, start }: { rows: AgentFigureRow[]; labels: AgentFigureLabels; locale: string; registry: string; canMove: boolean; start: "agent" | "owner" }) {
  const marksOf = (id: string) => `/${locale}/ops/figures/marks?registry=${registry}&key=${encodeURIComponent(id)}`;
  const [q, setQ] = useState("");
  const [only, setOnly] = useState(false);
  const [tab, setTab] = useState<"agent" | "owner">(start);
  const [open, setOpen] = useState<Record<string, boolean>>({});
  /** the group of marks shown: every group, or one of BANDS by its place */
  const [band, setBand] = useState<number | null>(null);
  const folded = useMemo(() => rows.map((r) => fold(r.name)), [rows]);
  const want = fold(q);
  const inTab = rows.filter((r) => r.kind === tab);
  const shown = rows.filter((r, i) => r.kind === tab && (!want || folded[i]!.includes(want)) && (!only || r.registered || r.known));
  const anyStar = inTab.some((r) => r.registered || r.known);
  const count = (k: "agent" | "owner") => rows.reduce((a, r) => a + (r.kind === k ? 1 : 0), 0);
  const groups = BANDS.map((_, b) => (band === null || band === b ? shown.filter((r) => bandOf(r.count) === b) : []));
  const inBand = groups.reduce((a, g) => a + g.length, 0);
  const sizes = BANDS.map((_, b) => shown.reduce((a, r) => a + (bandOf(r.count) === b ? 1 : 0), 0));
  const nf = new Intl.NumberFormat(locale);
  const cols = labels.head.length + (canMove ? 1 : 0);
  return (
    <>
      <div className="ms-row" role="tablist" style={{ marginBlockEnd: 10 }}>
        {(["agent", "owner"] as const).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"} onClick={() => setTab(k)}>
            {k === "agent" ? labels.agents : labels.owners} · {nf.format(count(k))}
          </button>
        ))}
      </div>
      {tab === "owner" ? <p className="ms-cap">{labels.ownersNote}</p> : null}
      <label className="ms-field" style={{ maxInlineSize: 420 }}>
        <span className="ms-field__l">{labels.search}</span>
        <input className="ms-input" type="search" value={q} onChange={(e) => setQ(e.target.value)} dir="auto" />
      </label>
      {anyStar ? <label className="ms-row" style={{ gap: 6, alignItems: "center" }}><input type="checkbox" checked={only} onChange={(e) => setOnly(e.target.checked)} /><span><span className="fig-star" aria-hidden="true">★</span> {labels.onlyStar}</span></label> : null}
      <p className="ms-cap" role="status">{labels.found.replace("{n}", nf.format(inBand)).replace("{of}", nf.format(inTab.length))}</p>
      {/* one tab for each group by number of marks, right above the table (Founder, 1 Dec 2026) */}
      <div className="ms-row" role="tablist" style={{ marginBlockEnd: 8 }}>
        <button type="button" role="tab" aria-selected={band === null} className={band === null ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"} onClick={() => setBand(null)}>{labels.allBands} · {nf.format(shown.length)}</button>
        {BANDS.map((_, b) => (
          <button key={b} type="button" role="tab" aria-selected={band === b} className={band === b ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"} onClick={() => setBand(b)}>{labels.bands[b]} · {nf.format(sizes[b] ?? 0)}</button>
        ))}
      </div>
      {inBand === 0 ? <p className="ms-sub">{labels.none}</p> : (
        <form method="post" action="/api/ops/figures">
          <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={registry} />
          <input type="hidden" name="to" value={tab === "agent" ? "owner" : "agent"} /><input type="hidden" name="list" value={tab} />
          <div className="ms-table-wrap"><table className="ms-table fig-names"><thead><tr>{labels.head.map((h, i) => <th key={i} className={i === 1 ? "fig-names__n" : undefined}>{h}</th>)}{canMove ? <th /> : null}</tr></thead>
            {groups.map((g, b) => {
              if (g.length === 0) return null;
              const key = `${tab}:${b}`;
              const isOpen = band !== null || want !== "" || (open[key] ?? g.length <= FOLD_OVER);   // a group chosen by its tab is always open
              return (
                <tbody key={key}>
                  <tr className="fig-band"><th colSpan={cols} scope="colgroup">
                    <button type="button" className="fig-band__b" aria-expanded={isOpen} onClick={() => setOpen({ ...open, [key]: !isOpen })}>
                      <b>{labels.bands[b]}</b> <span className="ms-cap">· {labels.bandSum.replace("{names}", nf.format(g.length)).replace("{marks}", nf.format(g.reduce((a, r) => a + r.count, 0)))} · {isOpen ? labels.hide : labels.show}</span>
                    </button>
                  </th></tr>
                  {isOpen ? g.map((a) => (
                    <tr key={a.id}><td className="num">{a.rank}</td><td className="fig-names__n">{a.registered ? <span className="fig-star" title={labels.star} aria-label={labels.star} role="img">★</span>
                      : a.known ? (canMove ? <button type="submit" name="unstar" value={a.id} className="fig-starb fig-starb--on" title={labels.removeKnown} aria-label={labels.removeKnown}>★</button> : <span className="fig-star fig-star--known" title={labels.knownStar} aria-label={labels.knownStar} role="img">★</span>)
                      : canMove ? <button type="submit" name="star" value={a.id} className="fig-starb" title={labels.addKnown} aria-label={labels.addKnown}>☆</button> : null} <a href={marksOf(a.id)} target="_blank" rel="noopener" title={labels.seeMarks}><bdi>{a.name}</bdi></a>
                      {a.spellings || a.placed ? <div className="ms-cap">{[a.spellings, a.placed ? labels.placed : ""].filter(Boolean).join(" · ")}</div> : null}</td><td className="num"><b>{a.marks}</b></td><td className="num">{a.share}</td>
                      {a.years.map((y, k) => <td key={k} className="num">{y}</td>)}
                      <td className="ms-cap">{a.seen}</td>
                      {canMove ? <td><button type="submit" name="move" value={a.id} className="ms-btn ms-btn--sm ms-btn--quiet">{tab === "agent" ? labels.toOwners : labels.toAgents}</button></td> : null}</tr>
                  )) : null}
                </tbody>
              );
            })}
          </table></div>
        </form>
      )}
    </>
  );
}
