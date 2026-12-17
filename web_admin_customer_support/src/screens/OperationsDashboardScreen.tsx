import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { KpiCard, ErrorBanner, StatusBadge } from '../components/SupportUi';
import type {
  AdminTicketDto,
  DashboardIntelligenceDto,
  SlaInstanceDto,
  SupportActor,
  TicketSearchFilters,
} from '../contracts/types';
import { hasCapability } from '../contracts/types';

export function OperationsDashboardScreen({
  client,
  actor,
  onSelectTicket,
  onDrillDownFilters,
  onOpenCallbackQueue,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
  onSelectTicket?: (ticketId: string) => void;
  onDrillDownFilters?: (filters: TicketSearchFilters, label?: string) => void;
  onOpenCallbackQueue?: (view?: string) => void;
}) {
  const [summary, setSummary] = useState<Record<string, unknown> | null>(null);
  const [intel, setIntel] = useState<DashboardIntelligenceDto | null>(null);
  const [tickets, setTickets] = useState<AdminTicketDto[]>([]);
  const [slas, setSlas] = useState<SlaInstanceDto[]>([]);
  const [csatReport, setCsatReport] = useState<Record<string, unknown> | null>(null);
  const [dlqCount, setDlqCount] = useState<number>(0);
  const [error, setError] = useState<unknown>(null);
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [sumRes, intelRes, tRes, slaRes] = await Promise.all([
        client.getDashboardSummary(),
        client.getDashboardIntelligence().catch(() => null),
        client.listTickets({ limit: 50, offset: 0 }),
        client.listSlaInstances().catch(() => [] as SlaInstanceDto[]),
      ]);
      setSummary(sumRes);
      setIntel(intelRes);
      setTickets(tRes);
      setSlas(slaRes);

      const [csatRes, dlqRes] = await Promise.all([
        hasCapability(actor, 'REPORTS_OPS_VIEW')
          ? client.getReportSummary('csat').catch(() => null)
          : Promise.resolve(null),
        hasCapability(actor, 'DLQ_REPLAY')
          ? client.listDlqJobs().catch(() => [] as Array<Record<string, unknown>>)
          : Promise.resolve([] as Array<Record<string, unknown>>),
      ]);
      setCsatReport(csatRes);
      setDlqCount(Array.isArray(dlqRes) ? dlqRes.length : 0);
    } catch (err) {
      setError(err);
    } finally {
      setLoading(false);
    }
  }, [client, actor]);

  useEffect(() => {
    void load();
  }, [load]);

  const openTickets = tickets.filter((t) => t.status !== 'CLOSED' && t.status !== 'RESOLVED');
  const pendingApprovals = Number(
    summary?.pending_approvals ?? intel?.indicators.financial_approvals_and_uncertain ?? 0,
  );
  const ind = intel?.indicators;

  const clickableIndicators: Array<{
    key: string;
    label: string;
    count: number;
    tone: string;
    filters: TicketSearchFilters;
  }> = [
    {
      key: 'p0_safety',
      label: 'P0 Safety Escalations',
      count: ind?.p0_safety ?? openTickets.filter((t) => t.priority === 'P0' || t.domain_category === 'FOOD_SAFETY').length,
      tone: 'critical',
      filters: { priorities: ['P0'] },
    },
    {
      key: 'sla_breached',
      label: 'SLA Breached',
      count: ind?.sla_breached ?? Number(summary?.sla_breached ?? 0),
      tone: 'critical',
      filters: { sla_states: ['BREACHED'] },
    },
    {
      key: 'sla_approaching',
      label: 'SLA Approaching Breach',
      count: ind?.sla_approaching_breach ?? Number(summary?.sla_at_risk ?? 0),
      tone: 'warn',
      filters: { sla_states: ['AT_RISK'] },
    },
    {
      key: 'payment_disputes',
      label: 'Payment Disputes & Refunds',
      count: ind?.payment_disputes_and_refunds ?? 0,
      tone: 'warn',
      filters: { domains: ['PAYMENTS'] },
    },
    {
      key: 'concentrated_brands',
      label: 'Concentrated Brand Complaints',
      count: ind?.concentrated_brand_complaints ?? 0,
      tone: 'info',
      filters: { domains: ['COMMERCE', 'DELIVERY', 'PRODUCT', 'FOOD_SAFETY'] },
    },
    {
      key: 'repeated_skus',
      label: 'Repeated SKU Issues',
      count: ind?.repeated_sku_issues ?? 0,
      tone: 'info',
      filters: { domains: ['PRODUCT', 'COMMERCE'] },
    },
    {
      key: 'unassigned',
      label: 'Unassigned Tickets',
      count: ind?.unassigned_tickets ?? openTickets.filter((t) => !t.assigned_agent_id).length,
      tone: 'warn',
      filters: { assignment_states: ['UNASSIGNED'] },
    },
    {
      key: 'pending_partners',
      label: 'Pending Partner Responses',
      count: ind?.pending_partner_responses ?? Number(summary?.pending_partner_responses ?? 0),
      tone: 'info',
      filters: { statuses: ['WAITING_PARTNER', 'IN_PROGRESS', 'TRIAGED', 'NEW'] },
    },
    {
      key: 'pending_callbacks',
      label: 'Pending Callbacks',
      count: ind?.pending_callbacks ?? 0,
      tone: 'info',
      filters: { callback_states: ['REQUESTED', 'ASSIGNED', 'SCHEDULED', 'ATTEMPTED'] },
    },
    {
      key: 'financial_approvals',
      label: 'Financial Approvals & Uncertain',
      count: Math.max(pendingApprovals, ind?.financial_approvals_and_uncertain ?? 0),
      tone: 'warn',
      filters: { payment_states: ['PROPOSED', 'PENDING', 'UNCERTAIN', 'RECONCILE_REQUIRED'] },
    },
  ];

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18 }}>Master Issue Intelligence Dashboard</h2>
          <div style={{ fontSize: 12, color: '#64748b' }}>
            Distinct Open Tickets: <strong>{intel?.total_distinct_open_tickets ?? openTickets.length}</strong> · Active SLA Clocks:{' '}
            <strong>{intel?.total_sla_clocks ?? slas.length}</strong> (ticket and clock counts tracked separately)
          </div>
        </div>
        <button type="button" className="ht-sa-btn" onClick={() => void load()} disabled={loading}>
          {loading ? 'Refreshing...' : 'Refresh Snapshot'}
        </button>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      <div className="ht-sa-grid">
        <KpiCard
          label="Open / Total Tickets"
          value={`${Number(summary?.open_tickets ?? openTickets.length)} / ${Number(summary?.total_tickets ?? tickets.length)}`}
          hint={`${Number(summary?.new_tickets ?? 0)} new · ${Number(summary?.reopened_tickets ?? 0)} reopened`}
        />
        <KpiCard label="Pending Approvals" value={pendingApprovals} hint={`${Number(summary?.uncertain_financial_actions ?? 0)} uncertain financial ops`} />
        <KpiCard
          label="SLA Health"
          value={`${Number(summary?.sla_breached ?? 0)} Breached`}
          hint={`${Number(summary?.sla_at_risk ?? 0)} approaching breach`}
        />
        <KpiCard
          label="Failed Evidence / Comms"
          value={`${Number(summary?.failed_evidence_scans ?? 0)} / ${Number(summary?.notification_failures ?? 0)}`}
          hint={`CSAT Avg: ${csatReport?.average_score != null ? `${String(csatReport.average_score)} ★` : 'N/A'} · DLQ: ${Number(summary?.dead_letter_backlog ?? dlqCount)}`}
        />
      </div>

      <div className="ht-sa-card">
        <strong style={{ display: 'block', marginBottom: 8 }}>Actionable Issue Intelligence Indicators (Click to Drill Down)</strong>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
          {clickableIndicators.map((item) => (
            <button
              key={item.key}
              type="button"
              className="ht-sa-btn"
              onClick={() => {
                if (item.key === 'pending_callbacks' && onOpenCallbackQueue) {
                  onOpenCallbackQueue('ALL_OPEN');
                } else {
                  onDrillDownFilters?.(item.filters, item.label);
                }
              }}
              style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}
            >
              <span>{item.label}</span>
              <span className={`ht-sa-badge ${item.count > 0 ? item.tone : ''}`}>{item.count}</span>
            </button>
          ))}
        </div>
      </div>

      {hasCapability(actor, 'CALLBACKS_VIEW') && intel?.callback_operations_summary && (
        <div className="ht-sa-card" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
            <strong>Centralized Callback Operations Overview</strong>
            <button type="button" className="ht-sa-btn primary" onClick={() => onOpenCallbackQueue?.('ALL_OPEN')}>
              Open Callback Queue ({intel.callback_operations_summary.open_callbacks})
            </button>
          </div>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('UNASSIGNED')}>
              Unassigned: <strong>{intel.callback_operations_summary.unassigned_callbacks}</strong>
            </button>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('DUE_NOW_TODAY')}>
              Due Today: <strong>{intel.callback_operations_summary.due_today_callbacks}</strong>
            </button>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('OVERDUE_BREACHED')}>
              Overdue SLA: <span className={`ht-sa-badge ${intel.callback_operations_summary.overdue_callbacks > 0 ? 'critical' : ''}`}>{intel.callback_operations_summary.overdue_callbacks}</span>
            </button>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('HIGH_PRIORITY_P0')}>
              P0 Safety Callbacks: <span className={`ht-sa-badge ${intel.callback_operations_summary.p0_safety_callbacks > 0 ? 'critical' : ''}`}>{intel.callback_operations_summary.p0_safety_callbacks}</span>
            </button>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('FOLLOW_UP_SCHEDULED')}>
              Follow-Up / Scheduled: <strong>{intel.callback_operations_summary.follow_up_callbacks}</strong>
            </button>
            <button type="button" className="ht-sa-btn" onClick={() => onOpenCallbackQueue?.('COMPLETED')}>
              Completed: <strong>{intel.callback_operations_summary.completed_callbacks}</strong>
            </button>
          </div>
        </div>
      )}

      <div className="ht-sa-table-wrap">
        <div style={{ padding: '10px 12px', fontWeight: 700, borderBottom: '1px solid #dce2ea' }}>
          Prioritized Action-Bucket Table (Deterministic P0-Safety-First Priority)
        </div>
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Bucket Name</th>
              <th>Distinct Open</th>
              <th>P0 / P1</th>
              <th>SLA Breached / At Risk</th>
              <th>Oldest Issue (UTC)</th>
              <th>Earliest SLA Deadline</th>
              <th>Prioritization Reason</th>
              <th>Queue / Owner</th>
              <th>Drill-Down</th>
            </tr>
          </thead>
          <tbody>
            {(intel?.priority_buckets ?? []).map((b) => (
              <tr key={b.bucket_id}>
                <td>
                  <strong>{b.bucket_name}</strong>
                  <div style={{ fontSize: 11, color: '#64748b' }}>{b.bucket_type}</div>
                </td>
                <td><strong>{b.distinct_open_ticket_count}</strong></td>
                <td>{b.p0_p1_count}</td>
                <td>
                  <span className={`ht-sa-badge ${b.breached_count > 0 ? 'critical' : ''}`}>{b.breached_count} B</span>{' '}
                  <span className={`ht-sa-badge ${b.at_risk_count > 0 ? 'warn' : ''}`}>{b.at_risk_count} R</span>
                </td>
                <td style={{ fontSize: 11.5 }}>{b.oldest_outstanding_at ?? '—'}</td>
                <td style={{ fontSize: 11.5 }}>{b.earliest_sla_deadline ?? '—'}</td>
                <td style={{ fontSize: 12 }}>{b.prioritization_reason}</td>
                <td><code>{b.assigned_queue_or_owner}</code></td>
                <td>
                  <button
                    type="button"
                    className="ht-sa-btn primary"
                    onClick={() => onDrillDownFilters?.(b.filter_preset, b.bucket_name)}
                  >
                    Open Tickets
                  </button>
                </td>
              </tr>
            ))}
            {(intel?.priority_buckets ?? []).length === 0 && (
              <tr>
                <td colSpan={9} style={{ color: '#64748b' }}>No active prioritized action buckets.</td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      <div className="ht-sa-table-wrap">
        <div style={{ padding: '10px 12px', fontWeight: 700, borderBottom: '1px solid #dce2ea' }}>
          Latest Active Queue Snapshot
        </div>
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Ticket</th>
              <th>Domain</th>
              <th>Priority</th>
              <th>Status</th>
              <th>Assignee</th>
            </tr>
          </thead>
          <tbody>
            {openTickets.slice(0, 8).map((t) => (
              <tr key={t.id}>
                <td>
                  <button type="button" className="ht-sa-btn" onClick={() => onSelectTicket?.(t.id)}>
                    {t.ticket_number}
                  </button>
                </td>
                <td>{t.domain_category}</td>
                <td><StatusBadge value={t.priority} /></td>
                <td><StatusBadge value={t.status} /></td>
                <td>{t.assigned_agent_id ?? 'Unassigned'}</td>
              </tr>
            ))}
            {openTickets.length === 0 && (
              <tr>
                <td colSpan={5} style={{ color: '#64748b' }}>No open tickets in queue.</td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
