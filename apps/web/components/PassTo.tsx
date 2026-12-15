"use client";

import { useRef, useState } from "react";

/**
 * The address an owner pass is sent to, with a guard against a mistyped one (Founder, 15 Dec 2026: "a way to know the
 * name of the account holder and link it to the email if he is a client with the agency"). When the address is typed,
 * Meesam says whose it is if it belongs to a client of this agency, and otherwise asks for a careful second look; the
 * agency then ticks that this is the address it means. Meesam says nothing about an address that is not its client.
 */
export function PassTo({ action, locale, mark, labels }: {
  action: string; locale: string; mark: string;
  labels: { email: string; checking: string; client: string; clientSame: string; notClient: string; confirm: string; confirmOpen: string };
}) {
  const [email, setEmail] = useState("");
  const [who, setWho] = useState<{ account: string; person: string } | null>(null);
  const [state, setState] = useState<"idle" | "checking" | "known" | "unknown">("idle");
  const asked = useRef("");
  // the address is looked up a moment after the typing stops, so nothing has to be clicked (Founder, 15 Dec 2026)
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const valid = /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email.trim());

  async function look(value: string) {
    const v = value.trim().toLowerCase();
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v)) { setState("idle"); setWho(null); return; }
    if (asked.current === v) return;
    asked.current = v;
    setState("checking");
    try {
      const body = new FormData();
      body.set("action", "who"); body.set("locale", locale); body.set("email", v);
      const stop = new AbortController();
      const giveUp = setTimeout(() => stop.abort(), 8000);
      const res = await fetch(action, { method: "POST", body, credentials: "same-origin", headers: { accept: "application/json" }, signal: stop.signal });
      clearTimeout(giveUp);
      const data = (await res.json()) as { client: { account: string; person: string } | null };
      if (asked.current !== v) return;
      setWho(data.client); setState(data.client ? "known" : "unknown");
    } catch { if (asked.current === v) { setWho(null); setState("unknown"); } }
  }
  const fill = (text: string) => text.replace("{mark}", mark).replace("{email}", email.trim()).replace("{account}", who?.account ?? "").replace("{person}", who?.person ?? "");

  return (
    <>
      <label className="ms-field">
        <span className="ms-field__l">{labels.email}</span>
        <input name="email" type="email" dir="ltr" className="ms-input" maxLength={200} value={email}
          onChange={(e) => {
            const v = e.currentTarget.value;
            setEmail(v); asked.current = ""; setState("idle"); setWho(null);
            if (timer.current) clearTimeout(timer.current);
            timer.current = setTimeout(() => { void look(v); }, 700);
          }}
          onBlur={(e) => { if (timer.current) clearTimeout(timer.current); void look(e.currentTarget.value); }} />
      </label>
      {valid ? (
        <div className={`ms-note ${state === "known" ? "ms-note--ok" : state === "unknown" ? "ms-note--warn" : "ms-note--info"}`} role="status" style={{ gridColumn: "1 / -1" }}>
          <div>
            {state === "checking" ? <div>{labels.checking}</div> : null}
            {state === "known" ? <div className="ms-note__t">{fill(who && who.account.trim() && who.account.trim() !== who.person.trim() ? labels.client : labels.clientSame)}</div> : null}
            {state === "unknown" ? <div>{fill(labels.notClient)}</div> : null}
            <label className="check" style={{ display: "flex", gap: 8, alignItems: "flex-start", marginTop: 6 }}>
              <input type="checkbox" name="confirm_to" value="1" required /> <span>{fill(labels.confirm)}</span>
            </label>
          </div>
        </div>
      ) : email.trim() === "" ? <div className="ms-cap" style={{ gridColumn: "1 / -1" }}>{labels.confirmOpen}</div> : null}
    </>
  );
}
