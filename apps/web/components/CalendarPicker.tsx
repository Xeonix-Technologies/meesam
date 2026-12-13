"use client";
import { useState } from "react";

/** One list of calendars and one button for the feed link (Founder, 13 Dec 2026: a drop list, Apple apart from the other programs). The link stays in the page; it is handed only to the calendar chosen. */
export function CalendarPicker({ url, labels }: { url: string; labels: { choose: string; add: string; google: string; apple: string; outlookCom: string; office365: string; other: string } }) {
  const [k, setK] = useState("google");
  const webcal = url.replace(/^https?:/, "webcal:");
  const to: Record<string, string> = {
    google: `https://calendar.google.com/calendar/render?cid=${encodeURIComponent(webcal)}`,
    apple: webcal,
    outlookCom: `https://outlook.live.com/calendar/0/addfromweb?url=${encodeURIComponent(url)}&name=Meesam`,
    office365: `https://outlook.office.com/calendar/0/addfromweb?url=${encodeURIComponent(url)}&name=Meesam`,
    other: webcal,
  };
  const web = k === "google" || k === "outlookCom" || k === "office365";
  return (
    <p className="ms-row" style={{ gap: 8, flexWrap: "wrap", alignItems: "center" }}>
      <label htmlFor="cal-kind" className="ms-cap">{labels.choose}</label>
      <select id="cal-kind" className="ms-input" style={{ width: "auto" }} value={k} onChange={(e) => setK(e.target.value)}>
        <option value="google">{labels.google}</option>
        <option value="apple">{labels.apple}</option>
        <option value="outlookCom">{labels.outlookCom}</option>
        <option value="office365">{labels.office365}</option>
        <option value="other">{labels.other}</option>
      </select>
      <a className="ms-btn ms-btn--sm" href={to[k]} {...(web ? { target: "_blank", rel: "noopener noreferrer" } : {})}>{labels.add}</a>
    </p>
  );
}
