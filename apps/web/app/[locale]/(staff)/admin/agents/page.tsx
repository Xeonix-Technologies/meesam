import Link from "next/link";
import { notFound } from "next/navigation";
import { formatDate, isLocale, pickText, translator } from "@meesam/i18n";
import { listAdminAccounts } from "@/lib/staff";
import { listAgentLinks, listAgentRegistries, listFreeAgentNames } from "@/lib/agentMarks";
import { Empty, PageHead, Panel, Table } from "@/components/ms";
import { TieConfirm } from "@/components/TieConfirm";

export const dynamic = "force-dynamic";

/**
 * System Admin → Agents in the bulletins (Founder, 30 Nov 2026: "you link them"; migration 0129). Staff tie an agency
 * account to a name as a registry's bulletin prints it; the agency then sees the marks printed under that name that it
 * does not hold yet, and can add them. An agency cannot tie a name itself, and a name belongs to one account at a time.
 */
export default async function AdminAgents({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string; error?: string; saved?: string }> }) {
  const { locale } = await params;
  const { registry, error, saved } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const [accounts, links, registries] = await Promise.all([listAdminAccounts(), listAgentLinks(), listAgentRegistries()]);
  const agencies = accounts.filter((a) => a.kind === "agency_office");
  const code = registries.find((r) => r.code === registry)?.code ?? registries[0]?.code ?? null;
  const names = code ? await listFreeAgentNames(code) : [];
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  return (
    <>
      <PageHead title={t("admin.agents.title")} sub={t("admin.agents.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`admin.agents.saved.${saved}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`admin.agents.errors.${error}`)}</div></div> : null}
      <Panel title={t("admin.agents.tie")}>
        {agencies.length === 0 || !code ? <p className="ms-sub">{t(agencies.length === 0 ? "admin.agents.noAgencies" : "admin.agents.noBulletins")}</p> : (
          <>
            {registries.length > 1 ? <div className="ms-row" style={{ marginBlockEnd: 12 }}>{registries.map((r) => <Link key={r.code} href={`/${locale}/admin/agents?registry=${r.code}`} className={r.code === code ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"}><span className="num">{r.code}</span></Link>)}</div> : null}
            <form method="post" action="/api/admin/agents" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
              <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={code} />
              <TieConfirm agencies={agencies.map((a) => ({ id: a.id, name: pickText(a.name, locale) }))} names={names.map((x) => ({ name: x.name, marks: n(x.marks), grp: x.grp, core: x.core, decided: x.decided }))}
                labels={{ account: t("admin.agents.account"), name: t("admin.agents.name", { registry: code }), add: t("admin.agents.add"), confirm: t("admin.agents.confirm"), confirmUnlisted: t("admin.agents.confirmUnlisted"), like: t("admin.agents.like"), likeNone: t("admin.agents.likeNone"), also: t("admin.agents.also"), alsoGroup: t("admin.agents.alsoGroup"), alsoLike: t("admin.agents.alsoLike") }} />
            </form>
            <p className="ms-cap">{t("admin.agents.hint")}</p>
          </>
        )}
      </Panel>
      <Panel title={`${t("admin.agents.tied")} · ${links.length}`}>
        {links.length === 0 ? <Empty title={t("admin.agents.none")} /> : (
          <Table head={[t("admin.agents.account"), t("admin.agents.printed"), t("admin.agents.marks"), t("admin.agents.since"), ""]}>
            {links.map((l) => (
              <tr key={l.id}>
                <td>{pickText(l.account, locale)}</td>
                <td><span className="num">{l.registry_code}</span> · <span dir="auto">{l.agent_name}</span></td>
                <td className="num">{n(l.marks)}</td>
                <td>{formatDate(l.created_at.slice(0, 10), locale)}</td>
                <td><form method="post" action="/api/admin/agents" className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={l.id} />
                  <button type="submit" name="action" value="remove" className="ms-btn ms-btn--sm ms-btn--quiet">{t("admin.agents.remove")}</button></form></td>
              </tr>
            ))}
          </Table>
        )}
      </Panel>
    </>
  );
}
