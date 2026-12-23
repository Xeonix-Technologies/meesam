import { notFound } from "next/navigation";
import { formatDate, isLocale, pickText, translator } from "@meesam/i18n";
import { listAdminAccounts, listBouncing, listClosedAccounts, listSignupInvites, staffRoles, type AdminAccount } from "@/lib/staff";
import { getSession } from "@/lib/session";
import { signupOpen } from "@/lib/signup";
import { Empty, PageHead, Panel, Table } from "@/components/ms";
import { COUNTRIES } from "@/components/countries";

export const dynamic = "force-dynamic";

/** System Admin → Accounts: the verification queue first, then every account (Staff Services and Pages, Section 4). */
/** the note migration 0031 wrote, in English, on every owner account verified by its e-mail: shown in the page's language (20 Dec 2026) */
const OWNER_AUTO_NOTE = "Owner account: verified on confirming the e-mail address";

export default async function AdminAccounts({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string; n?: string; q?: string; close?: string }> }) {
  const { locale } = await params;
  const { saved, error, n, q, close } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const accounts = await listAdminAccounts();
  const bouncing = await listBouncing();
  const invites = await listSignupInvites();
  // closing and reopening an account is for System Administrators (migration 0247)
  const session = await getSession();
  const mayClose = session ? (await staffRoles(session)).includes("system_admin") : false;
  const closed = mayClose && session ? await listClosedAccounts(session) : [];
  const pending = accounts.filter((a) => a.verification_status === "pending_review");
  // Find an account by its name, a user's name or an e-mail address (Founder, 23 Dec 2026: a list to choose from does not work once there are many accounts)
  const find = (q ?? "").trim().toLowerCase().slice(0, 100);
  const shown = find ? accounts.filter((a) => [a.name.en, a.name.ar, a.registration_ref, ...(a.users ?? []).flatMap((u) => [u.name, u.email])].some((v) => (v ?? "").toLowerCase().includes(find))) : accounts;
  const country = (code: string) => { const c = COUNTRIES.find((x) => x.code === code); return c ? (locale === "ar" ? c.ar : c.en) : code; };
  const tone = (s: string) => (s === "verified" ? "progress" : s === "rejected" ? "terminal" : "user");
  const ref = (a: AdminAccount) => (
    <>
      {a.registration_ref ? <div className="num">{a.registration_ref}</div> : null}
      {a.licences?.length ? a.licences.map((l) => <div key={l.registry} className="ms-cap"><span className="num">{l.registry}</span> · <span className="num">{l.ref}</span></div>) : null}
      {!a.registration_ref && !a.licences?.length ? <span className="ms-cap">{t("admin.accounts.noRef")}</span> : null}
    </>
  );
  // each login on its own lines: the name (with its state, when it is not active), then the address kept in one piece
  const users = (a: AdminAccount) => (a.users ?? []).map((u) => <div key={u.id} className="acc-user"><div><bdi>{u.name}</bdi>{u.status !== "active" ? <span className="ms-cap"> · {t(`users.status.${u.status}`)}</span> : null}</div><div className="ms-cap"><bdi dir="ltr">{u.email}</bdi></div></div>);
  // notes the database wrote in English are shown in the page's language; a note a person typed stays as typed
  const note = (text: string) => {
    if (text === OWNER_AUTO_NOTE) return t("admin.accounts.ownerAuto");
    const pass = /^Verified by owner pass issued by account ([0-9a-f-]{36})$/.exec(text);
    if (pass) { const by = accounts.find((x) => x.id === pass[1]); return t("admin.accounts.ownerByPass", { agency: by ? pickText(by.name, locale) : "—" }); }
    return text;
  };

  return (
    <>
      <PageHead title={t("admin.accounts.title")} sub={t("admin.accounts.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`admin.accounts.saved.${saved}`, { n: Number.parseInt(n ?? "0", 10) || 0 })}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`admin.accounts.errors.${error}`)}</div></div> : null}

      {bouncing.length ? (
        <Panel title={`${t("admin.accounts.bouncing.title")} · ${bouncing.length}`} sub={t("admin.accounts.bouncing.sub")}>
          <ul className="ms-list">
            {bouncing.map((b) => (
              <li key={b.email}><span>{pickText(b.account_name, locale) || b.user_name}</span> · <span className="num" dir="ltr">{b.email}</span> · <span className="ms-cap">{formatDate(b.bounced_at, locale)}{b.note ? ` · ${b.note}` : ""}</span> · <span className="ms-cap">{t(b.has_backup ? "admin.accounts.bouncing.backup" : "admin.accounts.bouncing.noBackup")}</span></li>
            ))}
          </ul>
        </Panel>
      ) : null}

      {/* an invitation opens the sign-up pages for one address while sign-up is closed (migration 0245; Founder, 21 Dec 2026) */}
      <div id="invite">
        <Panel title={t("admin.accounts.invite.title")} sub={t(signupOpen() ? "admin.accounts.invite.subOpen" : "admin.accounts.invite.sub")}>
          <form method="post" action="/api/admin/accounts/invite" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field" style={{ flex: "1 1 18rem" }}><span className="ms-field__l">{t("admin.accounts.invite.email")}</span><input className="ms-input" name="email" type="email" dir="ltr" required maxLength={254} autoComplete="off" /></label>
            <label className="ms-field"><span className="ms-field__l">{t("admin.accounts.invite.language")}</span>
              <select className="ms-input" name="mail_locale" defaultValue={locale}><option value="en">English</option><option value="ar">العربية</option></select></label>
            <button className="ms-btn" type="submit">{t("admin.accounts.invite.send")}</button>
          </form>
          {invites.length ? (
            <ul className="ms-list" style={{ marginTop: 12 }}>
              {invites.map((i) => (
                <li key={i.id}>
                  <bdi dir="ltr" className="num">{i.email}</bdi> · <span className="ms-cap">{t(`admin.accounts.invite.state.${i.state}`)} · {formatDate(i.created_at, locale)} · {i.by_name}{i.state === "waiting" ? <> · {t("admin.accounts.invite.until", { date: formatDate(i.expires_at, locale) })}</> : null}</span>
                  {i.state === "waiting" ? <form method="post" action="/api/admin/accounts/invite" className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="action" value="withdraw" /><input type="hidden" name="invite_id" value={i.id} /> <button className="ms-btn ms-btn--sm ms-btn--quiet" type="submit">{t("admin.accounts.invite.withdraw")}</button></form> : null}
                </li>
              ))}
            </ul>
          ) : null}
        </Panel>
      </div>

      <Panel title={`${t("admin.accounts.pending")} · ${pending.length}`}>
        {pending.length === 0 ? <Empty title={t("admin.accounts.pendingNone")} /> : pending.map((a) => (
          <div key={a.id} className="review-card">
            <div className="review-card__head">
              <div><b>{pickText(a.name, locale)}</b>{a.name.ar && a.name.en ? <span className="ms-cap"> · {locale === "ar" ? a.name.en : a.name.ar}</span> : null}
                <div className="ms-cap">{t(`settings.kinds.${a.kind}`)} · {country(a.country)}{a.city ? ` · ${a.city}` : ""} · {formatDate(a.created_at, locale)}</div></div>
              <div>{ref(a)}</div>
            </div>
            <div className="ms-cap">{users(a)}{a.contact?.mobile ? <div className="num">{a.contact.mobile}</div> : null}</div>
            <form method="post" action="/api/admin/accounts/review" className="form">
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="account_id" value={a.id} />
              <label className="ms-field"><span className="ms-field__l">{t("admin.accounts.note")}</span><input name="note" className="ms-input" maxLength={300} /></label>
              <div className="ms-row" style={{ justifyContent: "flex-end" }}>
                <button type="submit" name="decision" value="reject" className="ms-btn ms-btn--danger">{t("admin.accounts.reject")}</button>
                <button type="submit" name="decision" value="approve" className="ms-btn">{t("admin.accounts.approve")}</button>
              </div>
            </form>
          </div>
        ))}
      </Panel>

      <div id="close">
      <Panel title={`${t("admin.accounts.all")} · ${accounts.length}`}>
        <form method="get" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap", marginBottom: 12 }}>
          <label className="ms-field" style={{ flex: "1 1 18rem" }}><span className="ms-field__l">{t("admin.accounts.find.label")}</span><input className="ms-input" name="q" defaultValue={find} maxLength={100} dir="auto" /></label>
          <button className="ms-btn ms-btn--quiet" type="submit">{t("admin.accounts.find.button")}</button>
          {find ? <a className="ms-btn ms-btn--quiet" href={`/${locale}/admin#close`}>{t("admin.accounts.find.all")}</a> : null}
        </form>
        {find ? <p className="ms-cap">{t("admin.accounts.find.shown", { n: shown.length })}</p> : null}
        {/* Five columns, so that the table never scrolls sideways (Founder, 22 Dec 2026): kind, country and licence sit under the account's name. */}
        <div className="acc-list"><Table head={[t("admin.accounts.cols.account"), t("admin.accounts.cols.users"), t("admin.accounts.cols.records"), t("admin.accounts.cols.status"), t("admin.accounts.cols.created")]}>
          {shown.flatMap((a) => {
            const asking = mayClose && close === a.id;
            const here = `/${locale}/admin?${find ? `q=${encodeURIComponent(find)}&` : ""}`;
            const row = (
              <tr key={a.id} id={`acc-${a.id}`}>
                <td><b>{pickText(a.name, locale)}</b><div className="ms-cap">{t(`settings.kinds.${a.kind}`)} · {country(a.country)}</div>{ref(a) ? <div className="ms-cap">{ref(a)}</div> : null}
                  {mayClose && !asking ? <div style={{ marginTop: 6 }}><a className="ms-btn ms-btn--sm ms-btn--quiet" href={`${here}close=${a.id}#acc-${a.id}`}>{t("admin.accounts.close.open")}</a></div> : null}</td>
                <td className="small">{users(a)}</td>
                <td className="num">{a.records}</td>
                <td><span className={`ms-status ms-status--${tone(a.verification_status)}`}><span className="ms-status__mark" aria-hidden="true" />{t(`verification.${a.verification_status}.label`)}</span>{a.review_note ? <div className="ms-cap" dir="auto">{note(a.review_note)}</div> : null}</td>
                <td className="ms-cap">{formatDate(a.created_at, locale)}</td>
              </tr>
            );
            if (!asking) return [row];
            // Closing an account (Founder rulings 22 Dec 2026): asked on a line of its own under the account, across the
            // whole table, so that the columns keep their widths (23 Dec 2026); a written reason and a tick that names it.
            return [row, (
              <tr key={`${a.id}-close`} className="acc-close-row">
                <td colSpan={5}>
                  <form method="post" action="/api/admin/accounts/close" className="end-ask__box">
                    <input type="hidden" name="locale" value={locale} /><input type="hidden" name="account_id" value={a.id} />
                    <div className="ms-cap">{t("admin.accounts.close.sub")}</div>
                    <label className="ms-field" style={{ display: "block" }}><span className="ms-field__l">{t("admin.accounts.close.reason")}</span><input className="ms-input" name="reason" required minLength={5} maxLength={500} dir="auto" autoFocus /></label>
                    <label><input type="checkbox" name="confirm_close" required /> <span>{t("admin.accounts.close.tick", { name: pickText(a.name, locale) })}</span></label>
                    <div className="ms-row"><button className="ms-btn ms-btn--danger" type="submit">{t("admin.accounts.close.button")}</button><a className="ms-btn ms-btn--quiet" href={`${here.replace(/[?&]$/, "")}#acc-${a.id}`}>{t("admin.accounts.close.cancel")}</a></div>
                  </form>
                </td>
              </tr>
            )];
          })}
        </Table></div>
      </Panel>
      </div>

      {mayClose && closed.length ? (
        <div id="closed">
          <Panel title={`${t("admin.accounts.closed.title")} · ${closed.length}`} sub={t("admin.accounts.closed.sub")}>
            <ul className="ms-list">
              {closed.map((c) => (
                <li key={c.account_id}>
                  <b>{pickText(c.name, locale)}</b> · <span className="ms-cap">{t(`settings.kinds.${c.kind}`)} · {t(`admin.accounts.closed.by.${c.closed_by}`)}{c.by_name ? ` (${c.by_name})` : ""} · {formatDate(c.closed_at, locale)} · {t("admin.accounts.closed.marks", { n: c.marks })} · {t("admin.accounts.closed.until", { date: formatDate(c.reopen_until, locale) })}</span>
                  {c.reason ? <div className="ms-cap" dir="auto">{c.reason}</div> : null}
                  <form method="post" action="/api/admin/accounts/close" className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="action" value="reopen" /><input type="hidden" name="account_id" value={c.account_id} /> <button className="ms-btn ms-btn--sm ms-btn--quiet" type="submit">{t("admin.accounts.closed.reopen")}</button></form>
                </li>
              ))}
            </ul>
          </Panel>
        </div>
      ) : null}
    </>
  );
}
