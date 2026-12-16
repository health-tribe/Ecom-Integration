import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ConfirmActionModal, ErrorBanner, StatusBadge } from '../components/SupportUi';
import type { ResolutionActionDto, SupportActor } from '../contracts/types';
import { hasCapability } from '../contracts/types';

export function FinancialResolutionScreen({
  client,
  actor,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
}) {
  const [pending, setPending] = useState<ResolutionActionDto[]>([]);
  const [ticketId, setTicketId] = useState('');
  const [ticketActions, setTicketActions] = useState<ResolutionActionDto[]>([]);
  const [actionType, setActionType] = useState('CUSTOMER_REFUND');
  const [amount, setAmount] = useState('100.00');
  const [reason, setReason] = useState('');
  const [orderId, setOrderId] = useState('ord-deliv-1');
  const [paymentId, setPaymentId] = useState('pay-1');
  const [modalAction, setModalAction] = useState<{
    action: ResolutionActionDto;
    mode: 'APPROVE' | 'REJECT' | 'EXECUTE' | 'RECOVERY';
  } | null>(null);
  const [error, setError] = useState<unknown>(null);

  const loadPending = useCallback(async () => {
    setError(null);
    try {
      const list = await client.listPendingApprovals();
      setPending(list);
    } catch (err) {
      setError(err);
    }
  }, [client]);

  const loadTicketActions = useCallback(async (tid: string) => {
    if (!tid.trim()) return;
    try {
      const res = await client.listTicketActions(tid.trim());
      setTicketActions(res);
    } catch (err) {
      setError(err);
    }
  }, [client]);

  useEffect(() => {
    void loadPending();
  }, [loadPending]);

  const combined = ticketId.trim() ? ticketActions : pending;

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <h2 style={{ margin: 0, fontSize: 18 }}>Financial Resolution & Maker-Checker Centre</h2>
        <button type="button" className="ht-sa-btn" onClick={() => void loadPending()}>
          Refresh Approval Queue
        </button>
      </div>

      <div className="ht-sa-banner warn">
        <span>
          Authoritative Guard: Financial execution is backend-controlled only (Health Tribe Payments). UI never settles funds locally and enforces Maker != Checker + payload_hash integrity.
        </span>
      </div>

      <ErrorBanner error={error} onRetry={() => void loadPending()} />

      {hasCapability(actor, 'FINANCE_PROPOSE') && (
        <div className="ht-sa-card">
          <strong>Propose Resolution Action on Ticket</strong>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 10 }}>
            <input
              aria-label="Ticket ID for financial proposal"
              className="ht-sa-input"
              placeholder="Ticket ID..."
              value={ticketId}
              onChange={(e) => setTicketId(e.target.value)}
            />
            <button type="button" className="ht-sa-btn" onClick={() => void loadTicketActions(ticketId)}>
              Load Ticket Actions
            </button>
            <select aria-label="Action type" className="ht-sa-select" value={actionType} onChange={(e) => setActionType(e.target.value)}>
              <option value="CUSTOMER_REFUND">CUSTOMER_REFUND</option>
              <option value="PROVIDER_REFUND_MIRROR">PROVIDER_REFUND_MIRROR</option>
              <option value="CANCEL">CANCEL</option>
              <option value="RETURN">RETURN</option>
              <option value="REPLACEMENT">REPLACEMENT</option>
              <option value="WALLET_CREDIT">WALLET_CREDIT</option>
              <option value="SETTLEMENT_ADJUSTMENT">SETTLEMENT_ADJUSTMENT</option>
            </select>
            <input
              aria-label="INR Amount"
              className="ht-sa-input"
              style={{ width: 95 }}
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder="100.00"
            />
            <input
              aria-label="Order ID"
              className="ht-sa-input"
              style={{ width: 120 }}
              value={orderId}
              onChange={(e) => setOrderId(e.target.value)}
              placeholder="Order ID"
            />
            <input
              aria-label="Payment ID"
              className="ht-sa-input"
              style={{ width: 110 }}
              value={paymentId}
              onChange={(e) => setPaymentId(e.target.value)}
              placeholder="Payment ID"
            />
            <input
              aria-label="Proposal reason"
              className="ht-sa-input"
              style={{ flex: 1, minWidth: 160 }}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              placeholder="Proposal justification..."
            />
            <button
              type="button"
              className="ht-sa-btn primary"
              disabled={!ticketId.trim() || !reason.trim()}
              onClick={async () => {
                try {
                  await client.proposeResolutionAction(ticketId.trim(), {
                    action_type: actionType,
                    command_key: `ui-${Date.now()}`,
                    reason: reason.trim(),
                    amount: amount.trim(),
                    currency: 'INR',
                    order_id: orderId.trim() || undefined,
                    payment_id: paymentId.trim() || undefined,
                  });
                  setReason('');
                  await loadPending();
                  await loadTicketActions(ticketId);
                } catch (err) { setError(err); }
              }}
            >
              Propose Action
            </button>
          </div>
        </div>
      )}

      <div className="ht-sa-table-wrap">
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Action</th>
              <th>Ticket</th>
              <th>Amount</th>
              <th>Approval</th>
              <th>Execution</th>
              <th>Financial / Recovery</th>
              <th>Controls</th>
            </tr>
          </thead>
          <tbody>
            {combined.map((action) => {
              const isSelfProposer = actor?.id === action.proposed_by;
              return (
                <tr key={action.id}>
                  <td><strong>{action.action_type}</strong><div style={{ fontSize: 11, color: '#64748b' }}>{action.id} · v{action.row_version}</div></td>
                  <td><code>{action.ticket_id}</code><div style={{ fontSize: 11, color: '#64748b' }}>By {action.proposed_by}</div></td>
                  <td>{action.amount ? `₹${action.amount} ${action.currency}` : '—'}</td>
                  <td><StatusBadge value={action.approval_state} /></td>
                  <td><StatusBadge value={action.execution_state} /></td>
                  <td>
                    <StatusBadge value={action.financial_state} />{' '}
                    <StatusBadge value={action.partner_recovery_state} />
                  </td>
                  <td style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                    {hasCapability(actor, 'FINANCE_APPROVE') && action.approval_state === 'PENDING' && (
                      <>
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          disabled={isSelfProposer}
                          title={isSelfProposer ? 'Maker-checker forbids self-approval' : 'Approve action'}
                          onClick={() => setModalAction({ action, mode: 'APPROVE' })}
                        >
                          Approve
                        </button>
                        <button
                          type="button"
                          className="ht-sa-btn danger"
                          onClick={() => setModalAction({ action, mode: 'REJECT' })}
                        >
                          Reject
                        </button>
                      </>
                    )}
                    {hasCapability(actor, 'FINANCE_EXECUTE') && action.approval_state === 'APPROVED' && action.execution_state === 'PROPOSED' && (
                      <button
                        type="button"
                        className="ht-sa-btn primary"
                        onClick={() => setModalAction({ action, mode: 'EXECUTE' })}
                      >
                        Execute
                      </button>
                    )}
                    {hasCapability(actor, 'FINANCE_RECONCILE') && (action.execution_state === 'UNCERTAIN' || action.execution_state === 'SUBMITTED') && (
                      <button
                        type="button"
                        className="ht-sa-btn"
                        onClick={async () => {
                          try {
                            await client.reconcileAction(action.id);
                            await loadPending();
                          } catch (err) { setError(err); }
                        }}
                      >
                        Reconcile
                      </button>
                    )}
                  </td>
                </tr>
              );
            })}
            {combined.length === 0 && (
              <tr><td colSpan={7} style={{ color: '#64748b' }}>No resolution actions in queue.</td></tr>
            )}
          </tbody>
        </table>
      </div>

      {modalAction && (
        <ConfirmActionModal
          open
          danger={modalAction.mode === 'REJECT' || modalAction.mode === 'EXECUTE'}
          title={`${modalAction.mode} ${modalAction.action.action_type} (${modalAction.action.amount ?? '—'} ${modalAction.action.currency})`}
          summary={`Binds expected_row_version=${modalAction.action.row_version} & payload_hash=${modalAction.action.payload_hash.slice(0, 14)}...`}
          confirmLabel={modalAction.mode}
          requireReason={modalAction.mode !== 'EXECUTE'}
          onCancel={() => setModalAction(null)}
          onConfirm={async (note) => {
            const act = modalAction.action;
            try {
              if (modalAction.mode === 'APPROVE' || modalAction.mode === 'REJECT') {
                await client.approveAction(act.id, {
                  decision: modalAction.mode === 'APPROVE' ? 'APPROVED' : 'REJECTED',
                  expected_row_version: act.row_version,
                  expected_payload_hash: act.payload_hash,
                  remarks: note,
                });
              } else if (modalAction.mode === 'EXECUTE') {
                await client.executeAction(act.id, act.row_version);
              }
              setModalAction(null);
              await loadPending();
              if (ticketId.trim()) await loadTicketActions(ticketId);
            } catch (err) {
              setModalAction(null);
              setError(err);
            }
          }}
        />
      )}
    </div>
  );
}
