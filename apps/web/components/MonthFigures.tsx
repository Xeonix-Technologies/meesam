"use client";
import { useState } from "react";

/**
 * "Marks per month" on the staff Figures page (Founder, 3 Dec 2026: "make the years a drop-down list, then only
 * 12 months will show"). One year at a time, its twelve months in order; a month with no issue read shows a dash.
 * The bar sits under the month's total, so the table needs no column of its own and never scrolls sideways.
 * The bars are measured against the busiest month of all years, so two years can be compared by eye.
 */
export interface MonthRow { month: string; issues: number; national: number; international: number }

export function MonthFigures({ months, locale, labels }: { months: MonthRow[]; locale: string; labels: { year: string; month: string; issues: string; national: string; international: string; marks: string } }) {
  const years = [...new Set(months.map((m) => m.month.slice(0, 4)))].sort().reverse();
  const [year, setYear] = useState(years[0] ?? "");
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  const peak = Math.max(1, ...months.map((m) => m.national + m.international));
  const name = (i: number) => new Intl.DateTimeFormat(locale, { month: "long", timeZone: "UTC" }).format(new Date(Date.UTC(2000, i, 1)));
  const by = new Map(months.map((m) => [m.month, m]));
  const rows = Array.from({ length: 12 }, (_, i) => ({ i, m: by.get(`${year}-${String(i + 1).padStart(2, "0")}`) }));
  return (
    <>
      <label className="fig-year"><span className="ms-field__l">{labels.year}</span>
        <select className="ms-input num" value={year} onChange={(e) => setYear(e.target.value)}>{years.map((y) => <option key={y} value={y}>{y}</option>)}</select>
      </label>
      <div className="ms-table-wrap"><table className="ms-table fig-months"><thead><tr><th>{labels.month}</th><th>{labels.issues}</th><th>{labels.national}</th><th>{labels.international}</th><th>{labels.marks}</th></tr></thead><tbody>
        {rows.map(({ i, m }) => (
          <tr key={i}><td data-l={labels.month}>{name(i)}</td><td className="num" data-l={labels.issues}>{m ? n(m.issues) : "—"}</td><td className="num" data-l={labels.national}>{m ? n(m.national) : "—"}</td><td className="num" data-l={labels.international}>{m ? n(m.international) : "—"}</td>
            <td className="num" data-l={labels.marks}><b>{m ? n(m.national + m.international) : "—"}</b>
              {m ? <span className="fig-bar" aria-hidden="true"><span style={{ inlineSize: `${Math.round(((m.national + m.international) * 100) / peak)}%` }} /></span> : null}</td></tr>
        ))}
      </tbody></table></div>
    </>
  );
}
