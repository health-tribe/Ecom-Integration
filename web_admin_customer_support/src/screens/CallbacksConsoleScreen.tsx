import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ConfirmActionModal, ErrorBanner, KpiCard, StatusBadge } from '../components/SupportUi';
import type {
  CallbackQueueResponseDto,
  CallbackRequestDto,
  CallbackWindowConfigDto,
  HumanChannelConfigDto,
  SupportActor,
} from '../contracts/types';
import { hasCapability } from '../contracts/types';

const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] as const;

const QUEUE_VIEWS: Array<{ key: string; label: string }> = [
  { key: 'ALL_OPEN', label: 'All Open' },
  { key: 'MY_ASSIGNED', label: 'My Assigned' },
  { key: 'UNASSIGNED', label: 'Unassigned' },
  { key: 'DUE_NOW_TODAY', label: 'Due Today' },
  { key: 'OVERDUE_BREACHED', label: 'Overdue / Breached' },
  { key: 'HIGH_PRIORITY_P0', label: 'High Priority / P0' },
  { key: 'FOLLOW_UP_SCHEDULED', label: 'Follow-Up / Scheduled' },
  { key: 'FAILED_RETRY_EXHAUSTED', label: 'Retry Exhausted' },
  { key: 'COMPLETED', label: 'Completed' },
  { key: 'CANCELLED', label: 'Cancelled' },
];

const ATTEMPT_OUTCOMES: Array<{ value: string; label: string }> = [
  { value: 'CONNECTED', label: 'Connected (Spoke with customer)' },
  { value: 'NO_ANSWER', label: 'No Answer / Ringing' },
  { value: 'BUSY', label: 'Line Busy' },
  { value: 'UNREACHABLE', label: 'Number Unreachable' },
  { value: 'VOICEMAIL', label: 'Voicemail Left' },
  { value: 'INVALID_CONTACT', label: 'Invalid / Wrong Contact' },
  { value: 'CUSTOMER_REQUESTED_ANOTHER_TIME', label: 'Customer Requested Another Time' },
  { value: 'CALL_DISCONNECTED', label: 'Call Disconnected Midway' },
  { value: 'CUSTOMER_DECLINED_FURTHER_ASSISTANCE', label: 'Customer Declined Further Assistance (Close)' },
  { value: 'CALLBACK_LATER', label: 'Callback Later' },
  { value: 'COMPLETED', label: 'Completed' },
  { value: 'OTHER', label: 'Other (Explanation Required)' },
];

const DEFAULT_WINDOWS: CallbackWindowConfigDto[] = [
  { code: '09_12', label: '9 AM–12 PM', start: '09:00', end: '12:00', capacity: 10 },
  { code: '12_15', label: '12 PM–3 PM', start: '12:00', end: '15:00', capacity: 10 },
  { code: '15_18', label: '3 PM–6 PM', start: '15:00', end: '18:00', capacity: 10 },
];

function formatWorkingHoursSummary(hours: Record<string, Array<[string, string]>>): string {
  const active = WEEKDAYS.filter((d) => Array.isArray(hours[d]) && hours[d].length > 0);
  if (active.length === 0) return 'No active working days';
  const sample = hours[active[0]]?.[0];
  const span = sample ? `${sample[0]}–${sample[1]}` : '09:00–18:00';
  return `${active.map((d) => d.toUpperCase()).join(', ')} (${span})`;
}

export function CallbacksConsoleScreen({
  client,
  actor,
  initialView = 'ALL_OPEN',
  onSelectTicket,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
  initialView?: string;
  onSelectTicket?: (ticketId: string) => void;
}) {
  const [queueView, setQueueView] = useState(initialView);
  const [statusFilter, setStatusFilter] = useState('');
  const [priorityFilter, setPriorityFilter] = useState('');
  const [domainFilter, setDomainFilter] = useState('');
  const [sourceFilter, setSourceFilter] = useState('');
  const [searchQ, setSearchQ] = useState('');
  const [sortBy, setSortBy] = useState('URGENCY_SLA');
  const [offset, setOffset] = useState(0);
  const [legacyOnlyFilter, setLegacyOnlyFilter] = useState(false);

  const [queueRes, setQueueRes] = useState<CallbackQueueResponseDto | null>(null);
  const [callbacks, setCallbacks] = useState<CallbackRequestDto[]>([]);
  const [channels, setChannels] = useState<HumanChannelConfigDto[]>([]);
  const [selectedIds, setSelectedIds] = useState<Record<string, number>>({});

  const [detailCb, setDetailCb] = useState<CallbackRequestDto | null>(null);
  const [revealedContact, setRevealedContact] = useState<{
    callbackId: string;
    phone?: string | null;
    telUri?: string | null;
    ref: string;
  } | null>(null);
  const [revealReason, setRevealReason] = useState('Customer callback outreach');

  const [attemptTarget, setAttemptTarget] = useState<{ cb: CallbackRequestDto; outcome: string } | null>(null);
  const [attemptOutcome, setAttemptOutcome] = useState('CONNECTED');
  const [attemptDuration, setAttemptDuration] = useState('120');
  const [attemptDisposition, setAttemptDisposition] = useState('GENERAL_ENQUIRY_RESOLVED');
  const [attemptNotes, setAttemptNotes] = useState('');
  const [closeAsEnquiry, setCloseAsEnquiry] = useState(false);
  const [createFollowUpTkt, setCreateFollowUpTkt] = useState(false);
  const [escalateSafety, setEscalateSafety] = useState(false);
  const [attemptNextSlotDate, setAttemptNextSlotDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [attemptNextSlotCode, setAttemptNextSlotCode] = useState('');

  const [linkTarget, setLinkTarget] = useState<CallbackRequestDto | null>(null);
  const [linkMode, setLinkMode] = useState<'LINK_EXISTING' | 'CREATE_TICKET' | 'ESCALATE_SAFETY'>('CREATE_TICKET');
  const [linkTicketIdInput, setLinkTicketIdInput] = useState('');
  const [linkSubjectInput, setLinkSubjectInput] = useState('');

  const [rescheduleTarget, setRescheduleTarget] = useState<CallbackRequestDto | null>(null);
  const [agentIdInput, setAgentIdInput] = useState(actor?.id ?? 'ag-1');
  const [teamIdInput, setTeamIdInput] = useState('');
  const [assignReasonInput, setAssignReasonInput] = useState('');
  const [bulkModalOpen, setBulkModalOpen] = useState(false);
  const [bulkResultNote, setBulkResultNote] = useState<string | null>(null);
  const [scheduleDate, setScheduleDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [scheduleSlotCode, setScheduleSlotCode] = useState('');
  const [rescheduleDate, setRescheduleDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [rescheduleSlotCode, setRescheduleSlotCode] = useState('09_12');

  const [editingPolicy, setEditingPolicy] = useState(false);
  const [tzInput, setTzInput] = useState('Asia/Kolkata');
  const [openTimeInput, setOpenTimeInput] = useState('09:00');
  const [closeTimeInput, setCloseTimeInput] = useState('18:00');
  const [workingDays, setWorkingDays] = useState<string[]>(['mon', 'tue', 'wed', 'thu', 'fri']);
  const [holidaysText, setHolidaysText] = useState('');
  const [windowsDraft, setWindowsDraft] = useState<CallbackWindowConfigDto[]>(DEFAULT_WINDOWS);
  const [slaTargetInput, setSlaTargetInput] = useState('1800');
  const [maxAttemptsInput, setMaxAttemptsInput] = useState('3');
  const [error, setError] = useState<unknown>(null);

  const canOperate = hasCapability(actor, 'CALLBACKS_MANAGE');
  const canAssignOthers = hasCapability(actor, 'CALLBACKS_ASSIGN');

  useEffect(() => {
    setQueueView(initialView);
    setOffset(0);
  }, [initialView]);

  const load = useCallback(async () => {
    setError(null);
    try {
      const [qData, chRes] = await Promise.all([
        client
          .searchCallbackQueue({
            view: queueView,
            status: statusFilter || undefined,
            priority: priorityFilter || undefined,
            domain_category: domainFilter || undefined,
            source_surface: sourceFilter || undefined,
            q: searchQ.trim() || undefined,
            sort_by: sortBy,
            limit: 50,
            offset,
          })
          .catch(async () => {
            const legacyFallback = await client.listCallbacks(statusFilter || undefined, {
              legacyOnly: legacyOnlyFilter,
            });
            return {
              items: legacyFallback.items,
              total: legacyFallback.items.length,
              limit: 50,
              offset: 0,
              kpis: {},
              executive_workload: [],
              slot_workload: [],
              computed_at: '',
            } as CallbackQueueResponseDto;
          }),
        client.listHumanChannels(),
      ]);
      setQueueRes(qData);
      const visibleItems = legacyOnlyFilter ? qData.items.filter((x) => x.legacy_out_of_hours) : qData.items;
      setCallbacks(visibleItems);
      setChannels(chRes.items);
      const cbCfg = chRes.items.find((c) => c.channel_type === 'CALLBACK_REQUEST');
      if (cbCfg) {
        setTzInput(cbCfg.operating_timezone || 'Asia/Kolkata');
        const activeDays = WEEKDAYS.filter(
          (d) => Array.isArray(cbCfg.operating_hours?.[d]) && cbCfg.operating_hours[d].length > 0,
        );
        setWorkingDays(activeDays.length > 0 ? activeDays : ['mon', 'tue', 'wed', 'thu', 'fri']);
        const firstDay = activeDays[0] ? cbCfg.operating_hours?.[activeDays[0]]?.[0] : undefined;
        setOpenTimeInput(firstDay?.[0] ?? '09:00');
        setCloseTimeInput(firstDay?.[1] ?? '18:00');
        setHolidaysText((cbCfg.holidays ?? []).join(', '));
        setWindowsDraft(
          cbCfg.callback_windows && cbCfg.callback_windows.length > 0
            ? cbCfg.callback_windows.slice(0, 3)
            : DEFAULT_WINDOWS,
        );
        setSlaTargetInput(String(cbCfg.sla_target_seconds ?? 1800));
        setMaxAttemptsInput(String(cbCfg.max_attempts ?? 3));
      }
    } catch (err) {
      setError(err);
    }
  }, [client, domainFilter, legacyOnlyFilter, offset, priorityFilter, queueView, searchQ, sortBy, sourceFilter, statusFilter]);

  useEffect(() => {
    void load();
  }, [load]);

  const openDetail = async (cb: CallbackRequestDto) => {
    try {
      const full = await client.getCallbackDetail(cb.id);
      setDetailCb(full);
    } catch {
      setDetailCb(cb);
    }
  };

  const cbChannel = channels.find((c) => c.channel_type === 'CALLBACK_REQUEST');
  const legacyCount = callbacks.filter((c) => c.legacy_out_of_hours).length;
  const activeWindows =
    cbChannel?.callback_windows && cbChannel.callback_windows.length > 0
      ? cbChannel.callback_windows.slice(0, 3)
      : DEFAULT_WINDOWS;
  const kpis = queueRes?.kpis ?? {};
  const checkedEntries = Object.entries(selectedIds);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18 }}>Centralized Callback Operations Queue (CS19–CS23)</h2>
          <div style={{ fontSize: 12, color: '#64748b' }}>
            Single operational queue across Talk to Human, Support Chat, Order Help & Ticket Details · Role:{' '}
            <strong>{actor?.role ?? 'NONE'}</strong>
            {!canOperate && ' (Read-only Audit Access)'}
          </div>
        </div>
        <button type="button" className="ht-sa-btn" onClick={() => void load()}>
          Refresh Queue
        </button>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      <div className="ht-sa-grid">
        <KpiCard label="All Open" value={kpis.all_open ?? callbacks.length} hint={`My Assigned: ${kpis.my_assigned ?? 0}`} />
        <KpiCard label="Unassigned" value={kpis.unassigned ?? 0} hint={`Due Today: ${kpis.due_now_today ?? 0}`} />
        <KpiCard
          label="Overdue SLA"
          value={kpis.overdue_breached ?? 0}
          hint={`P0/High: ${kpis.high_priority_p0 ?? 0}`}
        />
        <KpiCard
          label="Follow-Up / Exhausted"
          value={`${kpis.follow_up_scheduled ?? 0} / ${kpis.failed_retry_exhausted ?? 0}`}
          hint={`Completed: ${kpis.completed ?? 0} · Cancelled: ${kpis.cancelled ?? 0}`}
        />
      </div>

      <div className="ht-sa-card" style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
        {QUEUE_VIEWS.map((v) => {
          const countKey = v.key.toLowerCase();
          const cnt = kpis[countKey];
          return (
            <button
              key={v.key}
              type="button"
              className={`ht-sa-btn ${queueView === v.key ? 'primary' : ''}`}
              onClick={() => {
                setQueueView(v.key);
                setOffset(0);
              }}
            >
              {v.label}
              {cnt != null ? ` (${cnt})` : ''}
            </button>
          );
        })}
      </div>

      <div className="ht-sa-card" style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        <input
          aria-label="Search callbacks"
          className="ht-sa-input"
          placeholder="Search CB#, ticket ID, customer, issue..."
          value={searchQ}
          onChange={(e) => {
            setSearchQ(e.target.value);
            setOffset(0);
          }}
        />
        <select aria-label="Filter priority" className="ht-sa-select" value={priorityFilter} onChange={(e) => setPriorityFilter(e.target.value)}>
          <option value="">All Priorities</option>
          <option value="P0">P0 Safety</option>
          <option value="P1">P1 High</option>
          <option value="P2">P2 Normal</option>
          <option value="P3">P3 Low</option>
        </select>
        <select aria-label="Filter domain" className="ht-sa-select" value={domainFilter} onChange={(e) => setDomainFilter(e.target.value)}>
          <option value="">All Domains</option>
          <option value="FOOD_SAFETY">FOOD_SAFETY</option>
          <option value="COMMERCE">COMMERCE</option>
          <option value="DELIVERY">DELIVERY</option>
          <option value="PAYMENTS">PAYMENTS</option>
          <option value="REFUNDS">REFUNDS</option>
          <option value="GENERAL">GENERAL</option>
        </select>
        <select aria-label="Filter source surface" className="ht-sa-select" value={sourceFilter} onChange={(e) => setSourceFilter(e.target.value)}>
          <option value="">All Entry Points</option>
          <option value="TALK_TO_HUMAN">Talk to Human</option>
          <option value="SUPPORT_CHAT">Support Chat</option>
          <option value="ORDER_HELP">Order Help</option>
          <option value="TICKET_DETAIL">Ticket Detail</option>
          <option value="CUSTOMER_CARE">Customer Care</option>
        </select>
        <select aria-label="Filter status" className="ht-sa-select" value={statusFilter} onChange={(e) => setStatusFilter(e.target.value)}>
          <option value="">All States</option>
          <option value="REQUESTED">REQUESTED</option>
          <option value="ASSIGNED">ASSIGNED</option>
          <option value="SCHEDULED">SCHEDULED</option>
          <option value="ATTEMPTED">ATTEMPTED</option>
          <option value="COMPLETED">COMPLETED</option>
          <option value="CANCELLED">CANCELLED</option>
        </select>
        <select aria-label="Sort queue" className="ht-sa-select" value={sortBy} onChange={(e) => setSortBy(e.target.value)}>
          <option value="URGENCY_SLA">Sort: Urgency & SLA</option>
          <option value="NEXT_WINDOW_ASC">Sort: Earliest Window</option>
          <option value="CREATED_DESC">Sort: Newest First</option>
          <option value="CREATED_ASC">Sort: Oldest First</option>
          <option value="ATTEMPT_COUNT_DESC">Sort: Most Attempts</option>
        </select>
        <label style={{ display: 'inline-flex', alignItems: 'center', gap: 5, fontSize: 12 }}>
          <input
            aria-label="Filter legacy out-of-hours callbacks"
            type="checkbox"
            checked={legacyOnlyFilter}
            onChange={(e) => setLegacyOnlyFilter(e.target.checked)}
          />
          Legacy OOH ({legacyCount})
        </label>
      </div>

      {checkedEntries.length > 0 && canAssignOthers && (
        <div className="ht-sa-card" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8, background: '#f0fdf4' }}>
          <span>
            <strong>{checkedEntries.length}</strong> callback(s) selected for bulk assignment to <code>{agentIdInput}</code>
          </span>
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="ht-sa-btn" onClick={() => setSelectedIds({})}>
              Clear Selection
            </button>
            <button type="button" className="ht-sa-btn primary" onClick={() => setBulkModalOpen(true)}>
              Bulk Assign Selected
            </button>
          </div>
        </div>
      )}

      {bulkResultNote && (
        <div className="ht-sa-card" style={{ fontSize: 12.5, background: '#f8fafc' }}>
          {bulkResultNote}
        </div>
      )}

      <div className="ht-sa-grid">
        {channels.map((ch) => (
          <div key={ch.channel_type} className="ht-sa-card">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong>{ch.channel_type}</strong>
              <StatusBadge value={ch.enabled ? 'ENABLED' : 'DISABLED'} />
            </div>
            <div style={{ fontSize: 12, color: '#475569', marginTop: 6 }}>
              Timezone: <code>{ch.operating_timezone}</code> · Max Attempts: <strong>{ch.max_attempts}</strong> · SLA Target: {ch.sla_target_seconds}s
            </div>
            {ch.channel_type === 'CALLBACK_REQUEST' && (
              <div style={{ fontSize: 11.5, color: '#334155', marginTop: 4 }}>
                Hours: {formatWorkingHoursSummary(ch.operating_hours ?? {})} · Holidays: {(ch.holidays ?? []).length} · Windows:{' '}
                {(ch.callback_windows ?? DEFAULT_WINDOWS)
                  .map((w) => `${w.label ?? w.code}${w.capacity != null ? ` (cap ${w.capacity})` : ''}`)
                  .join(' | ')}
              </div>
            )}
            {ch.channel_type === 'LIVE_AGENT_CHAT' && !ch.enabled && (
              <div style={{ fontSize: 11.5, color: '#92400e', marginTop: 4 }}>
                Disabled at launch policy: customers route automatically to Request a Callback or self-service chat.
              </div>
            )}
            {hasCapability(actor, 'CHANNELS_CONFIGURE') &&
              (ch.channel_type === 'LIVE_AGENT_CHAT' && !ch.enabled ? (
                <div style={{ marginTop: 8 }}>
                  <span className="ht-sa-badge warn">Launch Policy Locked (Disabled at Launch)</span>
                </div>
              ) : (
                <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 8 }}>
                  <button
                    type="button"
                    className="ht-sa-btn"
                    onClick={async () => {
                      try {
                        await client.updateHumanChannel(ch.channel_type, {
                          enabled: !ch.enabled,
                          operating_timezone: ch.operating_timezone,
                          operating_hours: ch.operating_hours,
                          holidays: ch.holidays,
                          callback_windows: ch.callback_windows,
                          sla_target_seconds: ch.sla_target_seconds,
                          max_attempts: ch.max_attempts,
                          expected_row_version: ch.row_version,
                        });
                        await load();
                      } catch (err) {
                        setError(err);
                      }
                    }}
                  >
                    {ch.enabled ? 'Disable Channel' : 'Enable Channel'}
                  </button>
                  {ch.channel_type === 'CALLBACK_REQUEST' && (
                    <button
                      type="button"
                      className="ht-sa-btn"
                      onClick={() => setEditingPolicy((v) => !v)}
                    >
                      {editingPolicy ? 'Close Policy Editor' : 'Configure Hours, Holidays & Slots'}
                    </button>
                  )}
                </div>
              ))}
          </div>
        ))}
      </div>

      {editingPolicy && cbChannel && hasCapability(actor, 'CHANNELS_CONFIGURE') && (
        <div className="ht-sa-card" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <strong style={{ fontSize: 14 }}>Callback Operating Policy ({cbChannel.operating_timezone})</strong>
          <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap', alignItems: 'center', fontSize: 12.5 }}>
            <label>
              Timezone:{' '}
              <input aria-label="Callback operating timezone" className="ht-sa-input" value={tzInput} onChange={(e) => setTzInput(e.target.value)} />
            </label>
            <label>
              Open:{' '}
              <input aria-label="Callback opening time" className="ht-sa-input" style={{ width: 90 }} value={openTimeInput} onChange={(e) => setOpenTimeInput(e.target.value)} />
            </label>
            <label>
              Close:{' '}
              <input aria-label="Callback closing time" className="ht-sa-input" style={{ width: 90 }} value={closeTimeInput} onChange={(e) => setCloseTimeInput(e.target.value)} />
            </label>
            <label>
              SLA (s):{' '}
              <input aria-label="Callback SLA target seconds" className="ht-sa-input" type="number" style={{ width: 90 }} value={slaTargetInput} onChange={(e) => setSlaTargetInput(e.target.value)} />
            </label>
            <label>
              Max Attempts:{' '}
              <input aria-label="Callback max attempts" className="ht-sa-input" type="number" style={{ width: 70 }} value={maxAttemptsInput} onChange={(e) => setMaxAttemptsInput(e.target.value)} />
            </label>
          </div>
          <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap', alignItems: 'center', fontSize: 12.5 }}>
            <span>Working Days:</span>
            {WEEKDAYS.map((day) => (
              <label key={day} style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                <input
                  aria-label={`Working day ${day}`}
                  type="checkbox"
                  checked={workingDays.includes(day)}
                  onChange={(e) =>
                    setWorkingDays((prev) =>
                      e.target.checked ? [...new Set([...prev, day])] : prev.filter((d) => d !== day),
                    )
                  }
                />
                {day.toUpperCase()}
              </label>
            ))}
          </div>
          <label style={{ fontSize: 12.5 }}>
            Holidays (YYYY-MM-DD, comma-separated):{' '}
            <input aria-label="Callback holidays" className="ht-sa-input" style={{ minWidth: 260 }} placeholder="2026-12-25, 2027-01-26" value={holidaysText} onChange={(e) => setHolidaysText(e.target.value)} />
          </label>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
            <span style={{ fontSize: 12.5, fontWeight: 600 }}>Scheduling Windows (max 3; Any available window remains advisory only)</span>
            {windowsDraft.slice(0, 3).map((w, idx) => (
              <div key={w.code} style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center', fontSize: 12 }}>
                <code>{w.code}</code>
                <input aria-label={`Window ${w.code} label`} className="ht-sa-input" value={w.label ?? ''} onChange={(e) => { const next = [...windowsDraft]; next[idx] = { ...w, label: e.target.value }; setWindowsDraft(next); }} />
                <input aria-label={`Window ${w.code} start`} className="ht-sa-input" style={{ width: 80 }} value={w.start} onChange={(e) => { const next = [...windowsDraft]; next[idx] = { ...w, start: e.target.value }; setWindowsDraft(next); }} />
                <input aria-label={`Window ${w.code} end`} className="ht-sa-input" style={{ width: 80 }} value={w.end} onChange={(e) => { const next = [...windowsDraft]; next[idx] = { ...w, end: e.target.value }; setWindowsDraft(next); }} />
                <label>
                  Capacity:{' '}
                  <input aria-label={`Window ${w.code} capacity`} className="ht-sa-input" type="number" min={1} style={{ width: 75 }} value={w.capacity ?? 10} onChange={(e) => { const next = [...windowsDraft]; next[idx] = { ...w, capacity: Number(e.target.value) || 1 }; setWindowsDraft(next); }} />
                </label>
              </div>
            ))}
          </div>
          <div>
            <button
              type="button"
              className="ht-sa-btn primary"
              onClick={async () => {
                try {
                  const operatingHours: Record<string, Array<[string, string]>> = {};
                  for (const day of WEEKDAYS) {
                    operatingHours[day] = workingDays.includes(day) ? [[openTimeInput, closeTimeInput]] : [];
                  }
                  await client.updateHumanChannel('CALLBACK_REQUEST', {
                    enabled: cbChannel.enabled,
                    operating_timezone: tzInput.trim() || 'Asia/Kolkata',
                    operating_hours: operatingHours,
                    holidays: holidaysText.split(',').map((s) => s.trim()).filter(Boolean),
                    callback_windows: windowsDraft.slice(0, 3),
                    sla_target_seconds: Number(slaTargetInput) || 1800,
                    max_attempts: Number(maxAttemptsInput) || 3,
                    expected_row_version: cbChannel.row_version,
                  });
                  setEditingPolicy(false);
                  await load();
                } catch (err) {
                  setError(err);
                }
              }}
            >
              Save Callback Policy
            </button>
          </div>
        </div>
      )}

      <div className="ht-sa-table-wrap">
        <table className="ht-sa-table">
          <thead>
            <tr>
              {canAssignOthers && <th>Sel</th>}
              <th>Callback # / Context</th>
              <th>Customer & Masked Contact</th>
              <th>Window & SLA</th>
              <th>Status & Attempts</th>
              <th>Owner / Ticket</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {callbacks.map((cb) => {
              const isFinalized = cb.status === 'COMPLETED' || cb.status === 'CANCELLED';
              return (
                <tr key={cb.id}>
                  {canAssignOthers && (
                    <td>
                      <input
                        aria-label={`Select ${cb.callback_number}`}
                        type="checkbox"
                        disabled={isFinalized}
                        checked={Boolean(selectedIds[cb.id])}
                        onChange={(e) =>
                          setSelectedIds((prev) => {
                            const next = { ...prev };
                            if (e.target.checked) next[cb.id] = cb.row_version;
                            else delete next[cb.id];
                            return next;
                          })
                        }
                      />
                    </td>
                  )}
                  <td>
                    <button type="button" className="ht-sa-btn" onClick={() => void openDetail(cb)}>
                      <strong>{cb.callback_number}</strong>
                    </button>
                    <div style={{ fontSize: 11, color: '#64748b', marginTop: 3 }}>
                      {cb.domain_category} · {cb.priority} · {cb.source_surface ?? 'CUSTOMER_CARE'}
                    </div>
                    {cb.is_safety_urgent && <span className="ht-sa-badge critical">P0 SAFETY</span>}
                    {cb.legacy_out_of_hours && <span className="ht-sa-badge warn">Legacy Out-of-Hours</span>}
                  </td>
                  <td>
                    <div><code>{cb.customer_id}</code></div>
                    <div style={{ fontSize: 11.5, color: '#475569' }}><code>{cb.contact_masked}</code></div>
                  </td>
                  <td style={{ fontSize: 12 }}>
                    <div>
                      {cb.scheduled_slot_id
                        ? `Scheduled: ${cb.scheduled_slot_id}`
                        : cb.preferred_slot_id
                          ? `Preferred: ${cb.preferred_slot_id}`
                          : cb.preferred_window_start
                            ? `${cb.preferred_window_start} → ${cb.preferred_window_end ?? ''}`
                            : 'Any available window'}
                    </div>
                    <div style={{ fontSize: 11, color: cb.is_overdue ? '#b91c1c' : '#64748b', fontWeight: cb.is_overdue ? 700 : 400 }}>
                      {cb.is_overdue ? 'OVERDUE SLA' : cb.is_due_today ? 'Due Today' : `TZ: ${cb.customer_timezone}`}
                      {cb.next_action ? ` · Next: ${cb.next_action}` : ''}
                    </div>
                  </td>
                  <td>
                    <StatusBadge value={cb.status} />
                    <div style={{ fontSize: 11.5, marginTop: 3 }}>
                      Tries: {cb.attempt_count}
                      {cb.last_attempt_outcome ? ` (${cb.last_attempt_outcome})` : ''}
                    </div>
                  </td>
                  <td style={{ fontSize: 12 }}>
                    <div>{cb.assigned_agent_id ?? 'Unassigned'}</div>
                    {cb.assigned_team_id && <div style={{ fontSize: 11, color: '#64748b' }}>Team: {cb.assigned_team_id}</div>}
                    {cb.ticket_id ? (
                      <button
                        type="button"
                        className="ht-sa-btn"
                        style={{ marginTop: 4, fontSize: 11 }}
                        onClick={() => onSelectTicket?.(cb.ticket_id!)}
                      >
                        Ticket: {cb.ticket_id.slice(0, 10)}…
                      </button>
                    ) : (
                      <div style={{ fontSize: 11, color: '#64748b' }}>
                        {cb.enquiry_closed_without_ticket ? 'Enquiry Closed (No Ticket)' : 'No Ticket Linked'}
                      </div>
                    )}
                  </td>
                  <td style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                    {isFinalized ? (
                      <>
                        <span className="ht-sa-badge ok">Finalized — History Locked</span>
                        <button type="button" className="ht-sa-btn" onClick={() => void openDetail(cb)}>
                          View History
                        </button>
                      </>
                    ) : !canOperate ? (
                      <button type="button" className="ht-sa-btn" onClick={() => void openDetail(cb)}>
                        Inspect (Read-Only)
                      </button>
                    ) : (
                      <>
                        <button
                          type="button"
                          className="ht-sa-btn"
                          onClick={async () => {
                            try {
                              await client.assignCallback(cb.id, {
                                assigned_agent_id: agentIdInput,
                                assigned_team_id: teamIdInput.trim() || undefined,
                                assignment_reason: assignReasonInput.trim() || undefined,
                                scheduled_slot_id: scheduleSlotCode ? `${scheduleDate}:${scheduleSlotCode}` : undefined,
                                expected_row_version: cb.row_version,
                              });
                              await load();
                            } catch (err) {
                              setError(err);
                            }
                          }}
                        >
                          {cb.assigned_agent_id ? 'Reassign' : 'Claim / Assign'}
                        </button>
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          onClick={() => {
                            setAttemptOutcome('CONNECTED');
                            setAttemptNotes('');
                            setAttemptTarget({ cb, outcome: 'CONNECTED' });
                          }}
                        >
                          Log Call Outcome
                        </button>
                        <button
                          type="button"
                          className="ht-sa-btn"
                          onClick={() => {
                            setLinkMode(cb.ticket_id ? 'ESCALATE_SAFETY' : 'CREATE_TICKET');
                            setLinkSubjectInput(cb.issue_summary ?? '');
                            setLinkTicketIdInput(cb.ticket_id ?? '');
                            setLinkTarget(cb);
                          }}
                        >
                          Link / Ticket
                        </button>
                        {cb.legacy_out_of_hours && (
                          <button type="button" className="ht-sa-btn" onClick={() => setRescheduleTarget(cb)}>
                            Reschedule to IST Slot
                          </button>
                        )}
                      </>
                    )}
                  </td>
                </tr>
              );
            })}
            {callbacks.length === 0 && (
              <tr>
                <td colSpan={canAssignOthers ? 7 : 6} style={{ color: '#64748b' }}>
                  No callback requests match current view/filters.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: 12 }}>
        <span>
          Showing {callbacks.length} of {queueRes?.total ?? callbacks.length} total matching callbacks
        </span>
        <div style={{ display: 'flex', gap: 8 }}>
          <button type="button" className="ht-sa-btn" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - 50))}>
            Previous
          </button>
          <button
            type="button"
            className="ht-sa-btn"
            disabled={!queueRes || offset + 50 >= queueRes.total}
            onClick={() => setOffset(offset + 50)}
          >
            Next Page
          </button>
        </div>
      </div>

      {canOperate && (
        <div className="ht-sa-card" style={{ display: 'flex', gap: 10, flexWrap: 'wrap', alignItems: 'center' }}>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <span>Assignee Agent ID:</span>
            <input aria-label="Callback assignee agent ID" className="ht-sa-input" value={agentIdInput} onChange={(e) => setAgentIdInput(e.target.value)} />
          </label>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <span>Team ID:</span>
            <input aria-label="Callback team ID" className="ht-sa-input" placeholder="optional" value={teamIdInput} onChange={(e) => setTeamIdInput(e.target.value)} />
          </label>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <span>Reassignment Reason:</span>
            <input aria-label="Callback reassignment reason" className="ht-sa-input" placeholder="required for reassign" value={assignReasonInput} onChange={(e) => setAssignReasonInput(e.target.value)} />
          </label>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <span>Schedule Date:</span>
            <input aria-label="Callback schedule date" className="ht-sa-input" type="date" value={scheduleDate} onChange={(e) => setScheduleDate(e.target.value)} />
          </label>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <span>Window Slot:</span>
            <select aria-label="Callback schedule slot" className="ht-sa-select" value={scheduleSlotCode} onChange={(e) => setScheduleSlotCode(e.target.value)}>
              <option value="">Keep Advisory Window</option>
              {activeWindows.map((w) => (
                <option key={w.code} value={w.code}>{w.label ?? w.code} ({w.start}–{w.end})</option>
              ))}
            </select>
          </label>
        </div>
      )}

      {detailCb && (
        <div className="ht-sa-card" style={{ display: 'flex', flexDirection: 'column', gap: 10, borderColor: '#14ae5c' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
            <strong>
              Callback Detail: {detailCb.callback_number} ({detailCb.status}) · Issue: {detailCb.issue_summary ?? 'General Enquiry'}
            </strong>
            <button type="button" className="ht-sa-btn" onClick={() => setDetailCb(null)}>
              Close Detail
            </button>
          </div>
          {canOperate && (
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
              <input
                aria-label="Manual call contact reveal reason"
                className="ht-sa-input"
                style={{ minWidth: 240 }}
                value={revealReason}
                onChange={(e) => setRevealReason(e.target.value)}
                placeholder="Reason to reveal verified number"
              />
              <button
                type="button"
                className="ht-sa-btn primary"
                onClick={async () => {
                  try {
                    const rv = await client.revealCallbackContact(detailCb.id, revealReason);
                    setRevealedContact({
                      callbackId: detailCb.id,
                      phone: rv.phone_e164,
                      telUri: rv.tel_uri,
                      ref: rv.contact_ref,
                    });
                    await openDetail(detailCb);
                  } catch (err) {
                    setError(err);
                  }
                }}
              >
                Reveal Contact for Manual Call (Audited)
              </button>
              {revealedContact?.callbackId === detailCb.id && (
                <span className="ht-sa-badge ok">
                  {revealedContact.telUri ? (
                    <a href={revealedContact.telUri} style={{ color: 'inherit', fontWeight: 700 }}>
                      Call {revealedContact.phone} (Manual Tel Only)
                    </a>
                  ) : (
                    `Verified Ref: ${revealedContact.ref} (Canonical phone adapter required for tel URI)`
                  )}
                </span>
              )}
            </div>
          )}
          <div style={{ fontSize: 12, color: '#334155' }}>
            Timeline ({detailCb.history?.length ?? 0} immutable events):
            <ul style={{ margin: '6px 0 0 18px', padding: 0 }}>
              {(detailCb.history ?? []).map((h) => (
                <li key={h.id}>
                  <code>{h.occurred_at}</code> — <strong>{h.event_type}</strong>
                  {h.attempt_outcome ? ` · ${h.attempt_outcome}` : ''}
                  {h.duration_seconds != null ? ` (${h.duration_seconds}s)` : ''}
                  {h.disposition ? ` · ${h.disposition}` : ''}
                  {h.notes_sanitized ? ` — ${h.notes_sanitized}` : ''}
                </li>
              ))}
            </ul>
          </div>
        </div>
      )}

      {attemptTarget && (
        <ConfirmActionModal
          open
          title={`Log Call Attempt on ${attemptTarget.cb.callback_number}`}
          summary={`Row v${attemptTarget.cb.row_version} · Manual call logging only (no automated dialler). Select outcome & next action.`}
          confirmLabel="Save Attempt Outcome"
          requireReason={attemptOutcome === 'OTHER'}
          onCancel={() => setAttemptTarget(null)}
          onConfirm={async (modalNotes) => {
            try {
              const effNotes = modalNotes?.trim() || attemptNotes.trim() || undefined;
              await client.recordCallbackAttempt(attemptTarget.cb.id, {
                outcome: attemptOutcome,
                expected_row_version: attemptTarget.cb.row_version,
                notes: effNotes,
                duration_seconds: attemptDuration ? Number(attemptDuration) : undefined,
                disposition: attemptDisposition.trim() || undefined,
                call_mode: 'MANUAL_TEL',
                close_as_enquiry: closeAsEnquiry,
                create_follow_up_ticket: createFollowUpTkt,
                escalate_to_safety: escalateSafety,
                next_slot_id: attemptNextSlotCode ? `${attemptNextSlotDate}:${attemptNextSlotCode}` : undefined,
              });
              setAttemptTarget(null);
              await load();
            } catch (err) {
              setAttemptTarget(null);
              setError(err);
            }
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8, marginBottom: 8, fontSize: 12.5 }}>
            <label>
              Call Outcome:{' '}
              <select aria-label="Call attempt outcome" className="ht-sa-select" value={attemptOutcome} onChange={(e) => setAttemptOutcome(e.target.value)}>
                {ATTEMPT_OUTCOMES.map((o) => (
                  <option key={o.value} value={o.value}>{o.label}</option>
                ))}
              </select>
            </label>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <label>
                Duration (sec):{' '}
                <input aria-label="Call duration seconds" className="ht-sa-input" type="number" style={{ width: 85 }} value={attemptDuration} onChange={(e) => setAttemptDuration(e.target.value)} />
              </label>
              <label>
                Disposition:{' '}
                <input aria-label="Call disposition" className="ht-sa-input" value={attemptDisposition} onChange={(e) => setAttemptDisposition(e.target.value)} />
              </label>
            </div>
            <label>
              Follow-Up Slot (optional):{' '}
              <input type="date" className="ht-sa-input" value={attemptNextSlotDate} onChange={(e) => setAttemptNextSlotDate(e.target.value)} />{' '}
              <select className="ht-sa-select" value={attemptNextSlotCode} onChange={(e) => setAttemptNextSlotCode(e.target.value)}>
                <option value="">No Rescheduled Slot</option>
                {activeWindows.map((w) => (
                  <option key={w.code} value={w.code}>{w.label ?? w.code}</option>
                ))}
              </select>
            </label>
            <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
              <input type="checkbox" checked={closeAsEnquiry} onChange={(e) => setCloseAsEnquiry(e.target.checked)} />
              Close as General Enquiry (no ticket required)
            </label>
            <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
              <input type="checkbox" checked={createFollowUpTkt} onChange={(e) => setCreateFollowUpTkt(e.target.checked)} />
              Create Follow-up Support Ticket
            </label>
            <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6, color: '#b91c1c', fontWeight: 600 }}>
              <input type="checkbox" checked={escalateSafety} onChange={(e) => setEscalateSafety(e.target.checked)} />
              Escalate to P0 Food Safety Ticket Immediately
            </label>
          </div>
        </ConfirmActionModal>
      )}

      {linkTarget && (
        <ConfirmActionModal
          open
          title={`Ticket & Safety Linking: ${linkTarget.callback_number}`}
          summary={`Link an existing customer ticket, create a follow-up ticket, or escalate this callback to P0 Safety (v${linkTarget.row_version}).`}
          confirmLabel="Apply Ticket Action"
          requireReason={false}
          onCancel={() => setLinkTarget(null)}
          onConfirm={async () => {
            try {
              await client.linkCallbackTicket(linkTarget.id, {
                mode: linkMode,
                ticket_id: linkMode === 'LINK_EXISTING' ? linkTicketIdInput.trim() : undefined,
                subject: linkSubjectInput.trim() || undefined,
                expected_row_version: linkTarget.row_version,
              });
              setLinkTarget(null);
              await load();
            } catch (err) {
              setLinkTarget(null);
              setError(err);
            }
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8, marginBottom: 8 }}>
            <select aria-label="Ticket link mode" className="ht-sa-select" value={linkMode} onChange={(e) => setLinkMode(e.target.value as 'LINK_EXISTING' | 'CREATE_TICKET' | 'ESCALATE_SAFETY')}>
              <option value="CREATE_TICKET">Create Follow-Up Ticket</option>
              <option value="LINK_EXISTING">Link Existing Customer Ticket</option>
              <option value="ESCALATE_SAFETY">Escalate to P0 Food Safety Ticket</option>
            </select>
            {linkMode === 'LINK_EXISTING' ? (
              <input aria-label="Existing ticket ID" className="ht-sa-input" placeholder="ticket_id" value={linkTicketIdInput} onChange={(e) => setLinkTicketIdInput(e.target.value)} />
            ) : (
              <input aria-label="New ticket subject" className="ht-sa-input" placeholder="Subject / safety reason" value={linkSubjectInput} onChange={(e) => setLinkSubjectInput(e.target.value)} />
            )}
          </div>
        </ConfirmActionModal>
      )}

      {bulkModalOpen && (
        <ConfirmActionModal
          open
          title={`Bulk Assign ${checkedEntries.length} Callbacks`}
          summary={`Assign selected callbacks to agent '${agentIdInput}' (per-item OCC conflict checks enforced).`}
          confirmLabel="Confirm Bulk Assign"
          onCancel={() => setBulkModalOpen(false)}
          onConfirm={async (reason) => {
            try {
              const res = await client.bulkAssignCallbacks({
                items: checkedEntries.map(([callback_id, expected_row_version]) => ({
                  callback_id,
                  expected_row_version,
                })),
                assigned_agent_id: agentIdInput,
                assigned_team_id: teamIdInput.trim() || undefined,
                reason,
              });
              setBulkResultNote(
                `Bulk assign complete (${res.succeeded} succeeded, ${res.conflicts} OCC conflicts, ${res.failed} failed).`,
              );
              setSelectedIds({});
              setBulkModalOpen(false);
              await load();
            } catch (err) {
              setBulkModalOpen(false);
              setError(err);
            }
          }}
        />
      )}

      {rescheduleTarget && (
        <ConfirmActionModal
          open
          title={`Reschedule Legacy Callback ${rescheduleTarget.callback_number}`}
          summary={`Schedule ${rescheduleTarget.callback_number} into IST slot ${rescheduleDate}:${rescheduleSlotCode} (row v${rescheduleTarget.row_version}).`}
          confirmLabel="Confirm Slot Reschedule"
          requireReason={false}
          onCancel={() => setRescheduleTarget(null)}
          onConfirm={async () => {
            try {
              await client.assignCallback(rescheduleTarget.id, {
                assigned_agent_id: rescheduleTarget.assigned_agent_id ?? agentIdInput,
                scheduled_slot_id: `${rescheduleDate}:${rescheduleSlotCode}`,
                expected_row_version: rescheduleTarget.row_version,
              });
              setRescheduleTarget(null);
              await load();
            } catch (err) {
              setRescheduleTarget(null);
              setError(err);
            }
          }}
        >
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginBottom: 8 }}>
            <label>
              IST Date:{' '}
              <input aria-label="Reschedule IST date" className="ht-sa-input" type="date" value={rescheduleDate} onChange={(e) => setRescheduleDate(e.target.value)} />
            </label>
            <label>
              IST Window:{' '}
              <select aria-label="Reschedule IST window" className="ht-sa-select" value={rescheduleSlotCode} onChange={(e) => setRescheduleSlotCode(e.target.value)}>
                {activeWindows.map((w) => (
                  <option key={w.code} value={w.code}>{w.label ?? w.code} ({w.start}–{w.end})</option>
                ))}
              </select>
            </label>
          </div>
        </ConfirmActionModal>
      )}
    </div>
  );
}
