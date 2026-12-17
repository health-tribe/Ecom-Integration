import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ErrorBanner, StatusBadge } from '../components/SupportUi';
import type { DataExportJobDto, SupportActor, TicketSearchFilters } from '../contracts/types';

const DATASETS: Array<{ code: string; label: string; cols: string[] }> = [
  { code: 'TICKETS', label: 'Ticket Register & Lifecycle', cols: ['ticket_id', 'ticket_number', 'domain', 'status', 'priority', 'assigned_queue_id', 'assigned_agent_id', 'brand_status', 'partners', 'created_at', 'resolved_at'] },
  { code: 'QUEUE_ASSIGNMENTS', label: 'Queue & Assignment History', cols: ['id', 'ticket_id', 'queue_id', 'agent_id', 'assignment_type', 'active', 'assigned_at'] },
  { code: 'SLA_CLOCKS', label: 'SLA Clocks & Breaches', cols: ['id', 'ticket_id', 'timer_type', 'state', 'generation', 'due_at', 'breached_at'] },
  { code: 'BRAND_PRODUCT_SKU', label: 'Brand, Product & SKU Complaints', cols: ['ticket_id', 'ticket_number', 'entity_type', 'entity_id', 'brand_id', 'brand_name', 'product_id', 'sku_id', 'batch_number', 'partner_id'] },
  { code: 'PARTNER_CASES', label: 'Partner Cases & Recovery', cols: ['case_id', 'ticket_id', 'partner_id', 'status', 'proposed_action', 'row_version', 'updated_at'] },
  { code: 'FINANCIAL_RESOLUTIONS', label: 'Financial Proposals, Approvals & Execution', cols: ['action_id', 'ticket_id', 'action_type', 'amount', 'currency', 'approval_state', 'execution_state', 'financial_state', 'partner_recovery_state', 'created_at'] },
  { code: 'CALLBACKS', label: 'Callback Requests & Attempts (Masked)', cols: ['id', 'callback_number', 'ticket_id', 'contact_masked', 'status', 'domain_category', 'priority', 'attempt_count', 'created_at'] },
  { code: 'CONVERSATIONS', label: 'Authorized Conversation Records', cols: ['message_id', 'ticket_id', 'sender_type', 'visibility', 'channel', 'created_at'] },
  { code: 'EVIDENCE_METADATA', label: 'Evidence Metadata (Non-Clinical)', cols: ['attachment_id', 'ticket_id', 'filename', 'mime_type', 'size_bytes', 'scan_status', 'visibility', 'legal_hold', 'created_at'] },
  { code: 'SAFETY_INCIDENTS', label: 'Safety Incidents (P0)', cols: ['ticket_id', 'ticket_number', 'priority', 'status', 'created_at', 'resolved_at'] },
  { code: 'CSAT', label: 'Customer Feedback (CSAT)', cols: ['id', 'ticket_id', 'score', 'feedback_category', 'resolved_confirmed', 'created_at'] },
  { code: 'KNOWLEDGE_BASE', label: 'Knowledge Base & Versions', cols: ['id', 'slug', 'title', 'version', 'state', 'audience', 'domain_category', 'updated_at'] },
  { code: 'AUTOMATION_NOTIFICATIONS', label: 'Automation & Notification Events', cols: ['id', 'ticket_id', 'channel', 'state', 'attempts', 'created_at'] },
  { code: 'AUDIT_HISTORY', label: 'Immutable Audit History', cols: ['id', 'ticket_id', 'action', 'actor_role', 'entity_type', 'entity_id', 'occurred_at'] },
];

export function DownloadsConsoleScreen({
  client,
  actor,
  getAccessToken,
  activeFilters,
  activeSelectedIds,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
  getAccessToken: () => Promise<string | null> | string | null;
  activeFilters?: TicketSearchFilters | null;
  activeSelectedIds?: string[];
}) {
  const [dataset, setDataset] = useState('TICKETS');
  const [format, setFormat] = useState<'CSV' | 'XLSX' | 'PDF' | 'JSON'>('CSV');
  const [applyFilterScope, setApplyFilterScope] = useState(true);
  const [selectedCols, setSelectedCols] = useState<string[]>(DATASETS[0].cols);
  const [exports, setExports] = useState<DataExportJobDto[]>([]);
  const [error, setError] = useState<unknown>(null);

  const dsDef = DATASETS.find((d) => d.code === dataset) ?? DATASETS[0];

  const load = useCallback(async () => {
    setError(null);
    try {
      setExports(await client.listDataExports());
    } catch (err) {
      setError(err);
    }
  }, [client]);

  useEffect(() => {
    void load();
  }, [load]);

  const handleDownload = async (job: DataExportJobDto) => {
    setError(null);
    try {
      const tok = await getAccessToken();
      const res = await fetch(client.getExportDownloadUrl(job.id), {
        headers: { Authorization: tok?.startsWith('Bearer ') ? tok : `Bearer ${tok ?? ''}` },
      });
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        throw new Error(body?.detail?.message ?? `Download failed HTTP ${res.status}`);
      }
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `${job.dataset.toLowerCase()}_${job.id}.${job.export_format.toLowerCase()}`;
      a.click();
      URL.revokeObjectURL(url);
    } catch (err) {
      setError(err);
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18 }}>Authorized Data Download Centre</h2>
          <div style={{ fontSize: 12, color: '#64748b' }}>
            Formula-injection hardened CSV/XLSX, PDF summaries & JSON · RBAC, partner-scope & expiry revalidated on download · Zero raw clinical files or raw phones exported
          </div>
        </div>
        <button type="button" className="ht-sa-btn" onClick={() => void load()}>
          Refresh Export History
        </button>
      </div>

      <ErrorBanner error={error} onRetry={() => void load()} />

      <div className="ht-sa-card" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
        <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap', alignItems: 'center' }}>
          <select
            aria-label="Export dataset"
            className="ht-sa-select"
            value={dataset}
            onChange={(e) => {
              const code = e.target.value;
              setDataset(code);
              setSelectedCols(DATASETS.find((d) => d.code === code)?.cols ?? []);
            }}
          >
            {DATASETS.map((d) => (
              <option key={d.code} value={d.code}>{d.label}</option>
            ))}
          </select>

          <select
            aria-label="Export format"
            className="ht-sa-select"
            value={format}
            onChange={(e) => setFormat(e.target.value as 'CSV' | 'XLSX' | 'PDF' | 'JSON')}
          >
            <option value="CSV">CSV (Sanitized)</option>
            <option value="XLSX">Excel (.xlsx)</option>
            <option value="PDF">PDF Summary (.pdf)</option>
            <option value="JSON">JSON</option>
          </select>

          <label style={{ fontSize: 12 }}>
            <input type="checkbox" checked={applyFilterScope} onChange={(e) => setApplyFilterScope(e.target.checked)} /> Use Active Queue Scope{' '}
            {activeSelectedIds && activeSelectedIds.length > 0 ? `(${activeSelectedIds.length} selected)` : ''}
          </label>

          <button
            type="button"
            className="ht-sa-btn primary"
            disabled={!actor}
            onClick={async () => {
              setError(null);
              try {
                await client.createDataExport({
                  dataset,
                  export_format: format,
                  filters: applyFilterScope && activeFilters ? (activeFilters as Record<string, unknown>) : {},
                  selected_ids: applyFilterScope && activeSelectedIds ? activeSelectedIds : [],
                  columns: selectedCols,
                });
                await load();
              } catch (err) {
                setError(err);
              }
            }}
          >
            Generate Authorized Export
          </button>
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, fontSize: 12 }}>
          <strong>Columns ({selectedCols.length}/{dsDef.cols.length}):</strong>
          {dsDef.cols.map((col) => (
            <label key={col}>
              <input
                type="checkbox"
                checked={selectedCols.includes(col)}
                onChange={() =>
                  setSelectedCols((prev) => (prev.includes(col) ? prev.filter((c) => c !== col) : [...prev, col]))
                }
              />{' '}
              <code>{col}</code>
            </label>
          ))}
        </div>
      </div>

      <div className="ht-sa-table-wrap">
        <table className="ht-sa-table">
          <thead>
            <tr>
              <th>Export ID</th>
              <th>Dataset</th>
              <th>Format</th>
              <th>Status</th>
              <th>Rows</th>
              <th>SHA-256</th>
              <th>Expires UTC</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {exports.map((ex) => (
              <tr key={ex.id}>
                <td><code>{ex.id}</code></td>
                <td>{ex.dataset}</td>
                <td><StatusBadge value={ex.export_format} /></td>
                <td><StatusBadge value={ex.status} /></td>
                <td>{ex.row_count}</td>
                <td style={{ fontSize: 11 }}><code>{ex.content_sha256 ? `${ex.content_sha256.slice(0, 12)}...` : '—'}</code></td>
                <td style={{ fontSize: 11.5 }}>{ex.expires_at}</td>
                <td style={{ display: 'flex', gap: 6 }}>
                  {ex.status === 'READY' && (
                    <button type="button" className="ht-sa-btn primary" onClick={() => void handleDownload(ex)}>
                      Download
                    </button>
                  )}
                  {(ex.status === 'READY' || ex.status === 'PROCESSING') && (
                    <button
                      type="button"
                      className="ht-sa-btn"
                      onClick={async () => {
                        await client.cancelDataExport(ex.id);
                        await load();
                      }}
                    >
                      Cancel
                    </button>
                  )}
                </td>
              </tr>
            ))}
            {exports.length === 0 && (
              <tr><td colSpan={8} style={{ color: '#64748b' }}>No exports generated yet.</td></tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
