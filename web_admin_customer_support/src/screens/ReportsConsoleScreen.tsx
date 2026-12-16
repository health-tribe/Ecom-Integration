import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ErrorBanner, KpiCard, StatusBadge } from '../components/SupportUi';
import type { SavedViewDto, SupportActor } from '../contracts/types';
import { hasCapability } from '../contracts/types';

type ReportSlug =
  | 'daily-operations'
  | 'volume'
  | 'ageing'
  | 'resolution-performance'
  | 'sla-compliance'
  | 'agents-queues'
  | 'brands'
  | 'partners'
  | 'skus'
  | 'product-safety'
  | 'payment-refunds'
  | 'financial-exposure'
  | 'callbacks'
  | 'csat'
  | 'automation';

type DatePreset = '1d' | '7d' | '30d' | 'custom';

function formatNestedValue(mv: unknown): string {
  if (mv === null || mv === undefined) return '—';
  if (typeof mv !== 'object') return String(mv);
  const entries = Object.entries(mv as Record<string, unknown>);
  if (entries.length === 0) return 'None';
  return entries
    .map(([subKey, subVal]) => {
      if (subVal && typeof subVal === 'object') {
        const inner = Object.entries(subVal as Record<string, unknown>)
          .map(([ik, iv]) => `${ik.replaceAll('_', ' ')}: ${String(iv ?? '0')}`)
          .join(', ');
        return `${subKey}: (${inner})`;
      }
      return `${subKey.replaceAll('_', ' ')}: ${String(subVal ?? '0')}`;
    })
    .join(' · ');
}

function renderStructuredObject(val: Record<string, unknown>) {
  const scalars: Array<[string, unknown]> = [];
  const maps: Array<[string, Record<string, unknown>]> = [];
  const lists: Array<[string, Array<Record<string, unknown> | string>]> = [];

  for (const [k, v] of Object.entries(val)) {
    if (k === 'window' || k === 'definitions') continue;
    if (Array.isArray(v)) {
      lists.push([k, v as Array<Record<string, unknown> | string>]);
    } else if (v !== null && typeof v === 'object') {
      maps.push([k, v as Record<string, unknown>]);
    } else {
      scalars.push([k, v]);
    }
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 10, marginTop: 8 }}>
      {scalars.length > 0 && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10 }}>
          {scalars.map(([k, v]) => (
            <div key={k} style={{ background: '#f8fafc', border: '1px solid #e2e8f0', borderRadius: 6, padding: '6px 10px', minWidth: 110 }}>
              <div style={{ fontSize: 10.5, color: '#64748b', textTransform: 'uppercase' }}>{k.replaceAll('_', ' ')}</div>
              <strong style={{ fontSize: 15 }}>{v == null ? 'N/A' : String(v)}</strong>
            </div>
          ))}
        </div>
      )}

      {maps.map(([k, m]) => (
        <div key={k} style={{ fontSize: 12 }}>
          <div style={{ fontWeight: 600, color: '#334155', marginBottom: 4 }}>{k.replaceAll('_', ' ')}</div>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
            {Object.entries(m).map(([mk, mv]) => (
              <span key={mk} className="ht-sa-badge">
                {mk}: <strong>{formatNestedValue(mv)}</strong>
              </span>
            ))}
            {Object.keys(m).length === 0 && <span style={{ color: '#64748b' }}>None recorded</span>}
          </div>
        </div>
      ))}

      {lists.map(([k, arr]) => (
        <div key={k} style={{ fontSize: 12 }}>
          <div style={{ fontWeight: 600, color: '#334155', marginBottom: 4 }}>
            {k.replaceAll('_', ' ')} ({arr.length})
          </div>
          {arr.length === 0 ? (
            <span style={{ color: '#64748b' }}>Empty</span>
          ) : typeof arr[0] === 'string' ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
              {arr.map((s, idx) => (
                <span key={idx} className="ht-sa-badge info">{String(s)}</span>
              ))}
            </div>
          ) : (
            <div style={{ overflowX: 'auto' }}>
              <table className="ht-sa-table">
                <thead>
                  <tr>
                    {Object.keys(arr[0] as Record<string, unknown>).slice(0, 6).map((col) => (
                      <th key={col}>{col}</th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {arr.slice(0, 10).map((row, idx) => {
                    const obj = row as Record<string, unknown>;
                    return (
                      <tr key={idx}>
                        {Object.keys(arr[0] as Record<string, unknown>).slice(0, 6).map((col) => (
                          <td key={col}>{String(obj[col] ?? '—')}</td>
                        ))}
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      ))}
    </div>
  );
}

export function ReportsConsoleScreen({
  client,
  actor,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
}) {
  const [preset, setPreset] = useState<DatePreset>('30d');
  const [customFrom, setCustomFrom] = useState('');
  const [customTo, setCustomTo] = useState('');
  const [groupBy, setGroupBy] = useState<'domain' | 'priority'>('domain');
  const [reports, setReports] = useState<Partial<Record<ReportSlug, Record<string, unknown>>>>({});
  const [savedViews, setSavedViews] = useState<SavedViewDto[]>([]);
  const [viewName, setViewName] = useState('');
  const [error, setError] = useState<unknown>(null);

  const computeWindow = useCallback(() => {
    if (preset === 'custom' && customFrom && customTo) {
      return { from_utc: customFrom, to_utc: customTo, group_by: groupBy };
    }
    const days = preset === '1d' ? 1 : preset === '7d' ? 7 : 30;
    const now = new Date();
    const from = new Date(now.getTime() - days * 24 * 60 * 60 * 1000).toISOString();
    return { from_utc: from, to_utc: now.toISOString(), group_by: groupBy };
  }, [preset, customFrom, customTo, groupBy]);

  const load = useCallback(async () => {
    setError(null);
    const range = computeWindow();
    const keys: ReportSlug[] = ['daily-operations', 'volume', 'ageing', 'resolution-performance', 'sla-compliance', 'csat'];
    if (hasCapability(actor, 'DASHBOARD_VIEW')) keys.push('agents-queues');
    if (hasCapability(actor, 'REPORTS_SKU_VIEW')) {
      keys.push('brands', 'skus', 'product-safety');
    }
    if (hasCapability(actor, 'REPORTS_PARTNERS_VIEW')) keys.push('partners');
    if (hasCapability(actor, 'FINANCE_EXPOSURE_REPORT')) keys.push('payment-refunds', 'financial-exposure');
    if (hasCapability(actor, 'CALLBACKS_MANAGE')) keys.push('callbacks');
    if (hasCapability(actor, 'REPORTS_AUTOMATION_VIEW')) keys.push('automation');

    try {
      const results = await Promise.all(
        keys.map(async (k) => [k, await client.getReportSummary(k, range)] as const),
      );
      setReports(Object.fromEntries(results));
      const views = await client.listSavedViews('REPORT').catch(() => [] as SavedViewDto[]);
      setSavedViews(Array.isArray(views) ? views : []);
    } catch (err) {
      setError(err);
    }
  }, [client, actor, computeWindow]);

  useEffect(() => {
    void load();
  }, [load]);

  const daily = reports['daily-operations'] as Record<string, unknown> | undefined;
  const vol = reports.volume as Record<string, unknown> | undefined;
  const sla = reports['sla-compliance'] as Record<string, unknown> | undefined;

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18 }}>Operational, Brand, Safety, Financial & CSAT Reports</h2>
          <div style={{ fontSize: 12, color: '#64748b' }}>
            Structured server-side aggregates ({Object.keys(reports).length} authorized default reports active for role{' '}
            <code>{actor?.role ?? 'NONE'}</code>)
          </div>
        </div>
        <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
          {(['1d', '7d', '30d', 'custom'] as const).map((p) => (
            <button key={p} type="button" className={`ht-sa-btn ${preset === p ? 'primary' : ''}`} onClick={() => setPreset(p)}>
              {p === '1d' ? 'Daily (24h)' : p === '7d' ? 'Weekly (7d)' : p === '30d' ? 'Monthly (30d)' : 'Custom'}
            </button>
          ))}
          <select aria-label="Report group by" className="ht-sa-select" value={groupBy} onChange={(e) => setGroupBy(e.target.value as 'domain' | 'priority')}>
            <option value="domain">Group: Domain</option>
            <option value="priority">Group: Priority</option>
          </select>
          <button type="button" className="ht-sa-btn" onClick={() => void load()}>
            Refresh Reports
          </button>
        </div>
      </div>

      {preset === 'custom' && (
        <div className="ht-sa-card" style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
          <input aria-label="Custom from UTC" className="ht-sa-input" placeholder="2026-12-01T00:00:00Z" value={customFrom} onChange={(e) => setCustomFrom(e.target.value)} />
          <input aria-label="Custom to UTC" className="ht-sa-input" placeholder="2026-12-31T23:59:59Z" value={customTo} onChange={(e) => setCustomTo(e.target.value)} />
          <button type="button" className="ht-sa-btn primary" onClick={() => void load()}>Run Custom Range</button>
        </div>
      )}

      <div className="ht-sa-card" style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        <strong style={{ fontSize: 12 }}>Saved Report Definitions:</strong>
        {savedViews.map((sv) => (
          <button
            key={sv.id}
            type="button"
            className="ht-sa-btn"
            onClick={() => {
              if (sv.filters.preset) setPreset(sv.filters.preset as DatePreset);
              if (sv.grouping.group_by) setGroupBy(sv.grouping.group_by as 'domain' | 'priority');
            }}
          >
            {sv.is_personal_default ? '★ ' : ''}{sv.name}
          </button>
        ))}
        <input aria-label="Report definition name" className="ht-sa-input" placeholder="Save report view..." value={viewName} onChange={(e) => setViewName(e.target.value)} />
        <button
          type="button"
          className="ht-sa-btn"
          disabled={!viewName.trim()}
          onClick={async () => {
            await client.createSavedView({
              scope_type: 'REPORT',
              name: viewName.trim(),
              is_personal_default: true,
              filters: { preset },
              grouping: { group_by: groupBy },
            });
            setViewName('');
            await load();
          }}
        >
          Save as Personal Default
        </button>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      <div className="ht-sa-grid">
        <KpiCard label="Intake in Window" value={Number(daily?.intake_in_window ?? vol?.total_tickets ?? 0)} hint={`Open backlog: ${Number(daily?.open_backlog ?? 0)}`} />
        <KpiCard label="Resolved in Window" value={Number(daily?.resolved_in_window ?? 0)} hint={`Reopened: ${Number(vol?.reopened_tickets ?? 0)}`} />
        <KpiCard
          label="SLA Compliance"
          value={sla?.compliance_rate != null ? `${Math.round(Number(sla.compliance_rate) * 100)}%` : 'N/A'}
          hint={`Total SLA instances: ${Number(sla?.total_instances ?? 0)}`}
        />
        <KpiCard label="Open Safety Cases" value={Number(daily?.p0_safety_open ?? 0)} hint={`Unassigned open: ${Number(daily?.unassigned_open ?? 0)}`} />
      </div>

      <div className="ht-sa-grid" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(400px, 1fr))' }}>
        {Object.entries(reports).map(([k, val]) => (
          <div key={k} className="ht-sa-card">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong style={{ textTransform: 'uppercase', fontSize: 12 }}>{k.replaceAll('-', ' ')}</strong>
              <StatusBadge value="LIVE_AGGREGATE" />
            </div>
            {val && renderStructuredObject(val)}
          </div>
        ))}
      </div>
    </div>
  );
}
