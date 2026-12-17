import { useState, type ReactNode } from 'react';
import { SupportApiError } from '../api/supportAdminClient';

export function StatusBadge({ value }: { value: string | null | undefined }) {
  const v = (value ?? 'UNKNOWN').toUpperCase();
  let tone = '';
  if (
    v.includes('BREACH') ||
    v === 'P0' ||
    v === 'CRITICAL' ||
    v === 'INFECTED' ||
    v === 'UNCERTAIN' ||
    v === 'DEAD_LETTER' ||
    v === 'FAILED'
  ) {
    tone = 'critical';
  } else if (
    v.includes('RISK') ||
    v === 'QUARANTINED' ||
    v === 'PENDING' ||
    v === 'P1' ||
    v === 'HIGH' ||
    v === 'DISPATCHING'
  ) {
    tone = 'warn';
  } else if (v === 'CLEAN' || v === 'CLOSED' || v === 'RESOLVED' || v === 'SUCCEEDED' || v === 'APPROVED' || v === 'COMPLETED' || v === 'CLEAR') {
    tone = 'ok';
  } else if (v === 'OPEN' || v === 'IN_PROGRESS' || v === 'TRIAGED' || v === 'ASSIGNED' || v === 'SCHEDULED') {
    tone = 'info';
  }
  return <span className={`ht-sa-badge ${tone}`}>{v}</span>;
}

export function KpiCard({
  label,
  value,
  hint,
}: {
  label: string;
  value: string | number;
  hint?: string;
}) {
  return (
    <div className="ht-sa-card">
      <div className="ht-sa-kpi-label">{label}</div>
      <div className="ht-sa-kpi-val">{value}</div>
      {hint && <div style={{ fontSize: 11.5, color: '#64748b', marginTop: 4 }}>{hint}</div>}
    </div>
  );
}

export function ErrorBanner({
  error,
  onRetry,
}: {
  error: unknown;
  onRetry?: () => void;
}) {
  if (!error) return null;
  const apiErr = error instanceof SupportApiError ? error : null;
  const msg = error instanceof Error ? error.message : String(error);
  const title = apiErr?.isStaleRowVersion
    ? 'Version conflict (HTTP 409): Record changed elsewhere — refresh before retrying.'
    : apiErr?.isForbidden
      ? 'Permission denied (HTTP 403): Your role lacks authority for this operation.'
      : apiErr?.isUnauthorized
        ? 'Session expired or unauthorized (HTTP 401).'
        : msg;
  return (
    <div className="ht-sa-banner error" role="alert">
      <span>{title}</span>
      {onRetry && (
        <button type="button" className="ht-sa-btn" onClick={onRetry}>
          Refresh
        </button>
      )}
    </div>
  );
}

export function UnauthorizedPanel({ role, action }: { role?: string; action: string }) {
  return (
    <div className="ht-sa-card" role="status">
      <h3 style={{ marginTop: 0 }}>Access Restricted</h3>
      <p style={{ color: '#475569', marginBottom: 0 }}>
        Current role <strong>{role ?? 'UNAUTHENTICATED'}</strong> is not authorized to access{' '}
        <strong>{action}</strong>. Authorization is enforced by the Customer Support backend.
      </p>
    </div>
  );
}

export function ConfirmActionModal({
  open,
  title,
  summary,
  confirmLabel = 'Confirm',
  requireReason = true,
  danger = false,
  children,
  onCancel,
  onConfirm,
}: {
  open: boolean;
  title: string;
  summary: string;
  confirmLabel?: string;
  requireReason?: boolean;
  danger?: boolean;
  children?: ReactNode;
  onCancel: () => void;
  onConfirm: (reason: string) => Promise<void> | void;
}) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);

  if (!open) return null;

  return (
    <div className="ht-sa-modal-backdrop" role="dialog" aria-modal="true" aria-label={title}>
      <div className="ht-sa-modal">
        <h3 style={{ margin: 0 }}>{title}</h3>
        <p style={{ margin: 0, color: '#475569' }}>{summary}</p>
        {children}
        {requireReason && (
          <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <span style={{ fontWeight: 600 }}>Audit reason (required)</span>
            <textarea
              className="ht-sa-textarea"
              rows={3}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              placeholder="Enter operational or audit justification..."
            />
          </label>
        )}
        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
          <button type="button" className="ht-sa-btn" onClick={onCancel} disabled={busy}>
            Cancel
          </button>
          <button
            type="button"
            className={`ht-sa-btn ${danger ? 'danger' : 'primary'}`}
            disabled={busy || (requireReason && reason.trim().length < 3)}
            onClick={async () => {
              setBusy(true);
              try {
                await onConfirm(reason.trim());
                setReason('');
              } finally {
                setBusy(false);
              }
            }}
          >
            {busy ? 'Submitting...' : confirmLabel}
          </button>
        </div>
      </div>
    </div>
  );
}
