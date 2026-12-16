import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ConfirmActionModal, ErrorBanner, StatusBadge } from '../components/SupportUi';
import type { CallbackRequestDto, HumanChannelConfigDto, SupportActor } from '../contracts/types';
import { hasCapability } from '../contracts/types';

export function CallbacksConsoleScreen({
  client,
  actor,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
}) {
  const [callbacks, setCallbacks] = useState<CallbackRequestDto[]>([]);
  const [channels, setChannels] = useState<HumanChannelConfigDto[]>([]);
  const [statusFilter, setStatusFilter] = useState('');
  const [attemptTarget, setAttemptTarget] = useState<{ cb: CallbackRequestDto; outcome: string } | null>(null);
  const [agentIdInput, setAgentIdInput] = useState(actor?.id ?? 'care-1');
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    setError(null);
    try {
      const [cbRes, chRes] = await Promise.all([
        client.listCallbacks(statusFilter || undefined),
        client.listHumanChannels(),
      ]);
      setCallbacks(cbRes.items);
      setChannels(chRes.items);
    } catch (err) {
      setError(err);
    }
  }, [client, statusFilter]);

  useEffect(() => {
    void load();
  }, [load]);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <h2 style={{ margin: 0, fontSize: 18 }}>Human Support Channels & Callback Queue (CS19–CS23)</h2>
        <div style={{ display: 'flex', gap: 8 }}>
          <select
            aria-label="Filter callback status"
            className="ht-sa-select"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
          >
            <option value="">All Callback States</option>
            <option value="REQUESTED">REQUESTED</option>
            <option value="ASSIGNED">ASSIGNED</option>
            <option value="ATTEMPTED">ATTEMPTED</option>
            <option value="COMPLETED">COMPLETED</option>
            <option value="CANCELLED">CANCELLED</option>
          </select>
          <button type="button" className="ht-sa-btn" onClick={() => void load()}>
            Refresh
          </button>
        </div>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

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
                <button
                  type="button"
                  className="ht-sa-btn"
                  style={{ marginTop: 8 }}
                  onClick={async () => {
                    try {
                      await client.updateHumanChannel(ch.channel_type, {
                        enabled: !ch.enabled,
                        operating_timezone: ch.operating_timezone,
                        operating_hours: ch.operating_hours,
                        holidays: ch.holidays,
                        sla_target_seconds: ch.sla_target_seconds,
                        max_attempts: ch.max_attempts,
                        expected_row_version: ch.row_version,
                      });
                      await load();
                    } catch (err) { setError(err); }
                  }}
                >
                  {ch.enabled ? 'Disable Channel' : 'Enable Channel'}
                </button>
              ))}
          </div>
        ))}
      </div>

      <div className="ht-sa-table-wrap">
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Callback #</th>
              <th>Verified Masked Contact</th>
              <th>Advisory Window</th>
              <th>Status</th>
              <th>Attempts</th>
              <th>Assigned</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {callbacks.map((cb) => {
              const isFinalized = cb.status === 'COMPLETED' || cb.status === 'CANCELLED';
              return (
                <tr key={cb.id}>
                  <td>
                    <strong>{cb.callback_number}</strong>
                    <div style={{ fontSize: 11, color: '#64748b' }}>{cb.domain_category} · {cb.priority}</div>
                  </td>
                  <td><code>{cb.contact_masked}</code></td>
                  <td style={{ fontSize: 12 }}>
                    {cb.preferred_window_start ? `${cb.preferred_window_start} → ${cb.preferred_window_end ?? ''}` : 'ASAP'}
                    <div style={{ fontSize: 11, color: '#64748b' }}>Advisory ({cb.customer_timezone})</div>
                  </td>
                  <td><StatusBadge value={cb.status} /></td>
                  <td>{cb.attempt_count}{cb.last_attempt_outcome ? ` (${cb.last_attempt_outcome})` : ''}</td>
                  <td>{cb.assigned_agent_id ?? 'Unassigned'}</td>
                  <td style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                    {isFinalized ? (
                      <span className="ht-sa-badge ok">Finalized — History Locked</span>
                    ) : (
                      <>
                        <button
                          type="button"
                          className="ht-sa-btn"
                          onClick={async () => {
                            try {
                              await client.assignCallback(cb.id, {
                                assigned_agent_id: agentIdInput,
                                expected_row_version: cb.row_version,
                              });
                              await load();
                            } catch (err) { setError(err); }
                          }}
                        >
                          Assign
                        </button>
                        <button
                          type="button"
                          className="ht-sa-btn"
                          onClick={() => setAttemptTarget({ cb, outcome: 'NO_ANSWER' })}
                        >
                          Log No Answer
                        </button>
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          onClick={() => setAttemptTarget({ cb, outcome: 'COMPLETED' })}
                        >
                          Complete Call
                        </button>
                      </>
                    )}
                  </td>
                </tr>
              );
            })}
            {callbacks.length === 0 && (
              <tr><td colSpan={7} style={{ color: '#64748b' }}>No callback requests in queue.</td></tr>
            )}
          </tbody>
        </table>
      </div>

      <div className="ht-sa-card">
        <label style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
          <span>Assign to Agent ID:</span>
          <input
            aria-label="Callback assignee agent ID"
            className="ht-sa-input"
            value={agentIdInput}
            onChange={(e) => setAgentIdInput(e.target.value)}
          />
        </label>
      </div>

      {attemptTarget && (
        <ConfirmActionModal
          open
          title={`Record Attempt (${attemptTarget.outcome}) on ${attemptTarget.cb.callback_number}`}
          summary={`Current attempt_count=${attemptTarget.cb.attempt_count}, expected_row_version=${attemptTarget.cb.row_version}. Backend enforces max_attempts cap.`}
          confirmLabel="Record Attempt"
          onCancel={() => setAttemptTarget(null)}
          onConfirm={async (notes) => {
            try {
              await client.recordCallbackAttempt(attemptTarget.cb.id, {
                outcome: attemptTarget.outcome,
                expected_row_version: attemptTarget.cb.row_version,
                notes,
              });
              setAttemptTarget(null);
              await load();
            } catch (err) {
              setAttemptTarget(null);
              setError(err);
            }
          }}
        />
      )}
    </div>
  );
}
