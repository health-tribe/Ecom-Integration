import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ConfirmActionModal, ErrorBanner, StatusBadge } from '../components/SupportUi';
import type { PartnerCaseDto, SupportActor } from '../contracts/types';

export function PartnerCasesScreen({
  client,
  actor,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
}) {
  const defaultPartnerId = actor?.partnerIds?.[0] ?? 'partner-1';
  const [partnerId, setPartnerId] = useState(defaultPartnerId);
  const [cases, setCases] = useState<PartnerCaseDto[]>([]);
  const [profile, setProfile] = useState<Record<string, unknown> | null>(null);
  const [selected, setSelected] = useState<PartnerCaseDto | null>(null);
  const [proposedAction, setProposedAction] = useState('REPLACEMENT');
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    setError(null);
    try {
      const [list, prof] = await Promise.all([
        client.listPartnerCases(partnerId),
        client.getPartnerProfile(partnerId).catch(() => null),
      ]);
      setCases(list);
      setProfile(prof);
    } catch (err) {
      setError(err);
    }
  }, [client, partnerId]);

  useEffect(() => {
    void load();
  }, [load]);

  const isPartnerPrincipal = actor?.principalType === 'PARTNER';

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <h2 style={{ margin: 0, fontSize: 18 }}>
          Partner Cases & Attribution ({isPartnerPrincipal ? 'PTR Partner Scoped Portal' : 'Admin Partner View'})
        </h2>
        <div style={{ display: 'flex', gap: 8 }}>
          <input
            aria-label="Partner ID filter"
            className="ht-sa-input"
            value={partnerId}
            disabled={isPartnerPrincipal}
            onChange={(e) => setPartnerId(e.target.value)}
            placeholder="partner-1"
          />
          <button type="button" className="ht-sa-btn" onClick={() => void load()}>
            Refresh Cases
          </button>
        </div>
      </div>

      <div className="ht-sa-banner info">
        <span>
          Partner Boundary Active: Internal notes, clinical evidence, and unrelated customer records are excluded at API & UI boundaries.
        </span>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      {profile && (
        <div className="ht-sa-card">
          <strong>Partner Profile:</strong> {String(profile.partner_name ?? partnerId)} · Scope: <code>{partnerId}</code>
        </div>
      )}

      <div className="ht-sa-table-wrap">
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Case ID</th>
              <th>Master Ticket</th>
              <th>Scope Key</th>
              <th>Status</th>
              <th>Proposed Action</th>
              <th>Ver</th>
              <th>Workflows (PTR01–PTR04)</th>
            </tr>
          </thead>
          <tbody>
            {cases.map((pc) => {
              const isTerminal = pc.status === 'RESOLVED' || pc.status === 'CLOSED';
              return (
                <tr key={pc.id}>
                  <td><code>{pc.id}</code></td>
                  <td><code>{pc.ticket_id}</code></td>
                  <td>{pc.scope_key}</td>
                  <td><StatusBadge value={pc.status} /></td>
                  <td>{pc.proposed_action ?? '—'}</td>
                  <td>v{pc.row_version}</td>
                  <td style={{ display: 'flex', gap: 6 }}>
                    {isTerminal ? (
                      <span className="ht-sa-badge ok">Finalized (Read-Only)</span>
                    ) : (
                      <>
                        {pc.status === 'OPEN' && (
                          <button
                            type="button"
                            className="ht-sa-btn"
                            onClick={async () => {
                              try {
                                await client.acknowledgePartnerCase(pc.partner_id, pc.id, pc.row_version);
                                await load();
                              } catch (err) { setError(err); }
                            }}
                          >
                            Acknowledge
                          </button>
                        )}
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          onClick={() => setSelected(pc)}
                        >
                          Propose Resolution
                        </button>
                      </>
                    )}
                  </td>
                </tr>
              );
            })}
            {cases.length === 0 && (
              <tr><td colSpan={7} style={{ color: '#64748b' }}>No partner subcases found for {partnerId}.</td></tr>
            )}
          </tbody>
        </table>
      </div>

      {selected && (
        <ConfirmActionModal
          open
          title={`Propose Partner Resolution (${selected.id})`}
          summary={`Select action and provide reason. Customer payout & refund finality remain under Health Tribe Payments control. (Row v${selected.row_version})`}
          confirmLabel="Submit Proposal"
          onCancel={() => setSelected(null)}
          onConfirm={async (reason) => {
            try {
              await client.proposePartnerResolution(selected.partner_id, selected.id, {
                expected_row_version: selected.row_version,
                proposed_action: proposedAction,
                reason,
              });
              setSelected(null);
              await load();
            } catch (err) {
              setSelected(null);
              setError(err);
            }
          }}
        />
      )}

      <div className="ht-sa-card">
        <label style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
          <span>Default Partner Resolution Proposal:</span>
          <select
            aria-label="Partner proposed action"
            className="ht-sa-select"
            value={proposedAction}
            onChange={(e) => setProposedAction(e.target.value)}
          >
            <option value="REPLACEMENT">REPLACEMENT</option>
            <option value="PARTIAL_REFUND">PARTIAL_REFUND</option>
            <option value="RESHIPMENT">RESHIPMENT</option>
            <option value="NO_ACTION_PROOF_PROVIDED">NO_ACTION_PROOF_PROVIDED</option>
          </select>
        </label>
      </div>
    </div>
  );
}
