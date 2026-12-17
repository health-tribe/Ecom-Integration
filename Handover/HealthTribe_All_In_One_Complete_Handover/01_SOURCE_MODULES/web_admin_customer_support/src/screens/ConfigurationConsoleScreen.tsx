import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ErrorBanner, StatusBadge } from '../components/SupportUi';
import type { SupportActor } from '../contracts/types';
import { hasCapability } from '../contracts/types';

type ConfigTab = 'categories' | 'sla' | 'kb' | 'automation' | 'chat';

export function ConfigurationConsoleScreen({
  client,
  actor,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
}) {
  const [tab, setTab] = useState<ConfigTab>('categories');
  const [categories, setCategories] = useState<Array<Record<string, unknown>>>([]);
  const [queues, setQueues] = useState<Array<Record<string, unknown>>>([]);
  const [calendars, setCalendars] = useState<Array<Record<string, unknown>>>([]);
  const [slaPolicies, setSlaPolicies] = useState<Array<Record<string, unknown>>>([]);
  const [kbArticles, setKbArticles] = useState<Array<Record<string, unknown>>>([]);
  const [rules, setRules] = useState<Array<Record<string, unknown>>>([]);
  const [dlqJobs, setDlqJobs] = useState<Array<Record<string, unknown>>>([]);
  const [intentRules, setIntentRules] = useState<Array<Record<string, unknown>>>([]);
  const [flows, setFlows] = useState<Array<Record<string, unknown>>>([]);
  const [simUtterance, setSimUtterance] = useState('Mera order kahan hai');
  const [simResult, setSimResult] = useState<Record<string, unknown> | null>(null);
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    setError(null);
    const canDlq = hasCapability(actor, 'DLQ_REPLAY');
    const canChat = hasCapability(actor, 'CONVERSATIONAL_CONFIG');
    try {
      const [cats, q, cal, slas, kb, aut, dlq, ints, fls] = await Promise.all([
        client.listCategories().catch(() => []),
        client.listQueues().catch(() => []),
        client.listCalendars().catch(() => []),
        client.listSlaPolicies().catch(() => []),
        client.listKbArticles().catch(() => []),
        client.listAutomationRules().catch(() => []),
        canDlq ? client.listDlqJobs().catch(() => [] as Array<Record<string, unknown>>) : Promise.resolve([] as Array<Record<string, unknown>>),
        canChat ? client.listChatIntentRules().catch(() => ({ items: [] })) : Promise.resolve({ items: [] }),
        canChat ? client.listChatFlows().catch(() => ({ items: [] })) : Promise.resolve({ items: [] }),
      ]);
      setCategories(cats);
      setQueues(q);
      setCalendars(cal);
      setSlaPolicies(slas);
      setKbArticles(kb);
      setRules(aut);
      setDlqJobs(Array.isArray(dlq) ? dlq : []);
      setIntentRules(Array.isArray(ints?.items) ? ints.items : []);
      setFlows(Array.isArray(fls?.items) ? fls.items : []);
    } catch (err) {
      setError(err);
    }
  }, [client, actor]);

  useEffect(() => {
    void load();
  }, [load]);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <h2 style={{ margin: 0, fontSize: 18 }}>Configuration, Automation, DLQ & Conversational Admin</h2>
        <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
          {(
            [
              ['categories', `Categories & Queues (${categories.length}/${queues.length})`],
              ['sla', `Calendars & SLA (${calendars.length}/${slaPolicies.length})`],
              ['kb', `Knowledge Base (${kbArticles.length})`],
              ['automation', `Automation & DLQ (${rules.length}/${dlqJobs.length})`],
              ['chat', `Conversational EN/HI/Hinglish (${intentRules.length}/${flows.length})`],
            ] as const
          ).map(([k, label]) => (
            <button
              key={k}
              type="button"
              className={`ht-sa-btn ${tab === k ? 'primary' : ''}`}
              onClick={() => setTab(k)}
            >
              {label}
            </button>
          ))}
        </div>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      {tab === 'categories' && (
        <div className="ht-sa-split">
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>Code</th><th>Domain</th><th>Default Priority</th><th>Active</th></tr></thead>
              <tbody>
                {categories.map((c, i) => (
                  <tr key={i}>
                    <td><code>{String(c.code)}</code></td>
                    <td>{String(c.domain_category)}</td>
                    <td><StatusBadge value={String(c.default_priority ?? 'P2')} /></td>
                    <td><StatusBadge value={c.active === false ? 'INACTIVE' : 'ACTIVE'} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>Queue Code</th><th>Name</th><th>Scope</th><th>Active</th></tr></thead>
              <tbody>
                {queues.map((q, i) => (
                  <tr key={i}>
                    <td><code>{String(q.code)}</code></td>
                    <td>{String(q.name)}</td>
                    <td>{String(q.scope)}</td>
                    <td><StatusBadge value={q.active === false ? 'INACTIVE' : 'ACTIVE'} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {tab === 'sla' && (
        <div className="ht-sa-split">
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>Calendar Code</th><th>Timezone</th><th>Holidays</th></tr></thead>
              <tbody>
                {calendars.map((c, i) => (
                  <tr key={i}>
                    <td><code>{String(c.code)}</code></td>
                    <td>{String(c.timezone)}</td>
                    <td>{Array.isArray(c.holidays) ? c.holidays.length : 0}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>SLA Policy</th><th>Priority</th><th>Status</th><th>24x7</th></tr></thead>
              <tbody>
                {slaPolicies.map((p, i) => (
                  <tr key={i}>
                    <td><code>{String(p.code)}</code></td>
                    <td>{String(p.priority ?? 'ALL')}</td>
                    <td><StatusBadge value={String(p.status ?? 'DRAFT')} /></td>
                    <td>{p.continuous_clock ? 'Yes' : 'Calendar'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {tab === 'kb' && (
        <div className="ht-sa-table-wrap">
          <table className="ht-sa-table">
            <thead><tr><th>Slug</th><th>Title</th><th>Audience</th><th>Status</th><th>Version</th></tr></thead>
            <tbody>
              {kbArticles.map((a, i) => (
                <tr key={i}>
                  <td><code>{String(a.slug)}</code></td>
                  <td>{String(a.title)}</td>
                  <td>{String(a.audience ?? 'CUSTOMER')}</td>
                  <td><StatusBadge value={String(a.status ?? 'DRAFT')} /></td>
                  <td>v{String(a.version ?? 1)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {tab === 'automation' && (
        <div className="ht-sa-split">
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>Rule Code</th><th>Event</th><th>Status</th><th>Kill Switch</th></tr></thead>
              <tbody>
                {rules.map((r, i) => (
                  <tr key={i}>
                    <td><code>{String(r.code)}</code></td>
                    <td>{String(r.event_type)}</td>
                    <td><StatusBadge value={String(r.status)} /></td>
                    <td>
                      {hasCapability(actor, 'AUTOMATION_KILL_SWITCH') ? (
                        <button
                          type="button"
                          className="ht-sa-btn"
                          onClick={async () => {
                            try {
                              await client.toggleAutomationKillSwitch(String(r.id), !Boolean(r.kill_switch_enabled));
                              await load();
                            } catch (err) { setError(err); }
                          }}
                        >
                          {r.kill_switch_enabled ? 'Killed (Resume)' : 'Kill Immediately'}
                        </button>
                      ) : 'Restricted'}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>DLQ Job ID</th><th>Type</th><th>Replay</th></tr></thead>
              <tbody>
                {dlqJobs.map((j, i) => (
                  <tr key={i}>
                    <td><code>{String(j.id)}</code></td>
                    <td>{String(j.job_type)}</td>
                    <td>
                      {hasCapability(actor, 'DLQ_REPLAY') ? (
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          onClick={async () => {
                            try {
                              await client.replayDlqJob(String(j.id));
                              await load();
                            } catch (err) { setError(err); }
                          }}
                        >
                          Replay Job
                        </button>
                      ) : 'Tech/Super Admin Only'}
                    </td>
                  </tr>
                ))}
                {dlqJobs.length === 0 && <tr><td colSpan={3} style={{ color: '#64748b' }}>DLQ is clear.</td></tr>}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {tab === 'chat' && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          <div className="ht-sa-card">
            <strong>Side-Effect-Free Intent & Flow Simulator (ADM-18 — Zero DB writes)</strong>
            <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
              <input
                aria-label="Simulate conversational utterance"
                className="ht-sa-input"
                style={{ flex: 1 }}
                value={simUtterance}
                onChange={(e) => setSimUtterance(e.target.value)}
              />
              <button
                type="button"
                className="ht-sa-btn primary"
                onClick={async () => {
                  try {
                    const out = await client.simulateChat({ utterance: simUtterance });
                    setSimResult(out);
                  } catch (err) { setError(err); }
                }}
              >
                Simulate Intent Match
              </button>
            </div>
            {simResult && (
              <pre style={{ marginTop: 10, padding: 10, background: '#f8fafc', borderRadius: 6, fontSize: 12, overflowX: 'auto' }}>
                {JSON.stringify(simResult, null, 2)}
              </pre>
            )}
          </div>
          <div className="ht-sa-table-wrap">
            <table className="ht-sa-table">
              <thead><tr><th>Rule Code</th><th>Intent ID</th><th>Allowed Handler</th><th>Status</th></tr></thead>
              <tbody>
                {intentRules.map((ir, i) => (
                  <tr key={i}>
                    <td><code>{String(ir.rule_code)}</code></td>
                    <td>{String(ir.intent_id)}</td>
                    <td><code>{String(ir.allowed_handler)}</code></td>
                    <td><StatusBadge value={String(ir.status)} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
}
