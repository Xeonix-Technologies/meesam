"use client";
import { useEffect, useState } from "react";

/**
 * A page of the Operations Console that fails while it is drawn in the browser shows what failed, in place, instead
 * of the bare "Application error" screen: the staff can then send the line to the developer (Founder, 2 Dec 2026:
 * the review page of Figures failed with nothing to go by). The words come from the console's frame, which keeps
 * them in the language of the page (`#ops-error-words`); only the technical line itself is not translated.
 */
export default function OpsError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  const [w, setW] = useState<{ title?: string; body?: string; again?: string }>({});
  useEffect(() => {
    const d = document.getElementById("ops-error-words")?.dataset;
    setW({ title: d?.title, body: d?.body, again: d?.again });
    console.error(error);
  }, [error]);
  const line = [error.name && error.name !== "Error" ? error.name : "", error.message, error.digest ? `(${error.digest})` : ""].filter(Boolean).join(" ");
  const where = (error.stack ?? "").split("\n").slice(1, 4).map((l) => l.trim()).join(" | ");
  return (
    <div className="ms-note ms-note--danger" role="alert">
      <div className="ms-note__t">{w.title}</div>
      <p>{w.body}</p>
      <p dir="ltr" style={{ fontFamily: "ui-monospace, monospace", overflowWrap: "anywhere" }}>{line}</p>
      {where ? <p dir="ltr" className="ms-cap" style={{ overflowWrap: "anywhere" }}>{where}</p> : null}
      <button type="button" className="ms-btn ms-btn--sm" onClick={() => reset()}>{w.again}</button>
    </div>
  );
}
