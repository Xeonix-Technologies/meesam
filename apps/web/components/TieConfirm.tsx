"use client";

import { useState } from "react";
import { namesLike } from "@/lib/nameSearch";

/**
 * System Admin → Agents in the bulletins: the agency, the printed name, and a line to confirm before the tie is made
 * (Founder, 16 Dec 2026, after one wrong pick from the list tied a name with 13,954 marks to an agency). The line names
 * the printed name, how many marks carry it and the agency, and the tie is made only once it is ticked.
 * One office printed under several names (Founder, 15 Dec 2026): under the line, the other free names of the same office
 * are offered, each with its own tick and none ticked: the names a person approved as one office on Figures, and the
 * names that differ only in the company-form words or their dots. A ticked name is tied with the chosen one; nothing is
 * tied by itself.
 */
export function TieConfirm({ agencies, names, labels }: {
  agencies: { id: string; name: string }[];
  names: { name: string; marks: string; grp?: string; core?: string | null; decided?: boolean }[];
  labels: { account: string; name: string; add: string; confirm: string; confirmUnlisted: string; like: string; likeNone: string; also: string; alsoGroup: string; alsoLike: string };
}) {
  const [account, setAccount] = useState(agencies[0]?.id ?? "");
  const [name, setName] = useState("");
  const typed = name.trim();
  const hit = names.find((x) => x.name === typed);
  const agency = agencies.find((a) => a.id === account)?.name ?? "";
  // typed in Latin letters: the printed names (Arabic) it may stand for are proposed, and one is chosen by a press
  const latin = !hit && /[A-Za-z]{2}/.test(typed) && !/[\u0600-\u06FF]/.test(typed);
  const like = latin ? namesLike(typed, names) : [];
  // the other printed names of the same office. Names a person approved as one office on Figures are tied with the chosen
  // one, without ticks (Founder ruling 21 Dec 2026: "Yes"); names that only look alike are each ticked by a person, and
  // two names ruled to be apart are not offered to each other.
  const group = !hit ? [] : names.filter((x) => x.name !== hit.name && !!x.grp && x.grp === hit.grp).slice(0, 50);
  const also = !hit ? [] : names.filter((x) => x.name !== hit.name && !(x.grp && x.grp === hit.grp) && !!x.core && x.core === hit.core && !(x.decided && hit.decided)).slice(0, 20);
  const fill = (text: string) => text.replace("{name}", typed).replace("{marks}", hit?.marks ?? "").replace("{agency}", agency);
  return (
    <>
      <label className="ms-field"><span className="ms-field__l">{labels.account}</span>
        <select className="ms-input" name="account_id" required value={account} onChange={(e) => setAccount(e.currentTarget.value)}>
          {agencies.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </select>
      </label>
      <label className="ms-field" style={{ flex: "1 1 320px" }}><span className="ms-field__l">{labels.name}</span>
        <input className="ms-input" name="name" list="agent-names" dir="auto" required autoComplete="off" value={name} onChange={(e) => setName(e.currentTarget.value)} />
        <datalist id="agent-names">{names.map((x) => <option key={x.name} value={x.name}>{x.marks}</option>)}</datalist>
      </label>
      <div><button type="submit" name="action" value="add" className="ms-btn ms-btn--sm">{labels.add}</button></div>
      {latin ? (
        <div className="ms-note ms-note--info" role="status" style={{ flexBasis: "100%" }}>
          <div>
            <div className="ms-cap">{like.length ? labels.like : labels.likeNone}</div>
            {like.length ? <div className="ms-row" style={{ flexWrap: "wrap", gap: 8, marginBlockStart: 6 }}>{like.map((x) => <button key={x.name} type="button" className="ms-btn ms-btn--quiet ms-btn--sm" onClick={() => setName(x.name)}><bdi>{x.name}</bdi> · {x.marks}</button>)}</div> : null}
          </div>
        </div>
      ) : null}
      {typed && !latin ? (
        <div className={`ms-note ${hit ? "ms-note--info" : "ms-note--warn"}`} role="status" style={{ flexBasis: "100%" }}>
          <label className="check" style={{ display: "flex", gap: 8, alignItems: "flex-start" }}>
            <input type="checkbox" name="confirm" value="1" required /> <span dir="auto">{fill(hit ? labels.confirm : labels.confirmUnlisted)}</span>
          </label>
          {group.length ? (
            <div style={{ marginBlockStart: 10 }}>
              <div className="ms-cap">{labels.alsoGroup}</div>
              {group.map((x) => <div key={x.name} style={{ marginBlockStart: 4 }}><input type="hidden" name="also" value={x.name} /><bdi>{x.name}</bdi> · <span className="num">{x.marks}</span></div>)}
            </div>
          ) : null}
          {also.length ? (
            <div style={{ marginBlockStart: 10 }}>
              <div className="ms-cap">{fill(labels.also)}</div>
              {also.map((x) => (
                <label key={`${hit?.name}|${x.name}`} className="check" style={{ display: "flex", gap: 8, alignItems: "flex-start", marginBlockStart: 6 }}>
                  <input type="checkbox" name="also" value={x.name} /> <span><bdi>{x.name}</bdi> · <span className="num">{x.marks}</span> <span className="ms-cap">· {labels.alsoLike}</span></span>
                </label>
              ))}
            </div>
          ) : null}
        </div>
      ) : null}
    </>
  );
}
