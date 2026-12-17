import { useCallback, useEffect, useState } from 'react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { ConfirmActionModal, ErrorBanner, StatusBadge } from '../components/SupportUi';
import type {
  AdminTicketDto,
  IssueBucketsResponseDto,
  PartnerCaseDto,
  ResolutionActionDto,
  SavedViewDto,
  SlaInstanceDto,
  SupportActor,
  TicketAttachmentDto,
  TicketMessageDto,
  TicketSearchFilters,
} from '../contracts/types';
import { hasCapability } from '../contracts/types';

type WorkspaceTab = 'all' | 'brand' | 'issue' | 'sla' | 'combined';

type SearchTicketItem = AdminTicketDto & {
  brands?: Array<{ brand_id: string; brand_name: string }>;
  brand_status?: string;
  skus?: string[];
  partner_ids?: string[];
  sla_states?: string[];
};

function splitCsvInput(raw: string): string[] {
  return raw
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
}

export function TicketsWorkspaceScreen({
  client,
  actor,
  initialTicketId,
  initialFilters,
  initialLabel,
  onSendFiltersToExports,
}: {
  client: SupportAdminClient;
  actor: SupportActor | null;
  initialTicketId?: string | null;
  initialFilters?: TicketSearchFilters | null;
  initialLabel?: string | null;
  onSendFiltersToExports?: (filters: TicketSearchFilters, selectedIds: string[]) => void;
}) {
  const [tab, setTab] = useState<WorkspaceTab>('all');
  const [filters, setFilters] = useState<TicketSearchFilters>(() => initialFilters ?? { limit: 50, offset: 0, sort_by: 'created_at', sort_dir: 'desc' });
  const [filterDrawerOpen, setFilterDrawerOpen] = useState(false);

  // Quick & multi-select filter inputs
  const [searchQ, setSearchQ] = useState('');
  const [statusSel, setStatusSel] = useState<string[]>(initialFilters?.statuses ?? []);
  const [prioSel, setPrioSel] = useState<string[]>(initialFilters?.priorities ?? []);
  const [domainSel, setDomainSel] = useState<string[]>(initialFilters?.domains ?? []);
  const [slaSel, setSlaSel] = useState<string[]>(initialFilters?.sla_states ?? []);
  const [assignSel, setAssignSel] = useState<string[]>(initialFilters?.assignment_states ?? []);
  const [brandInput, setBrandInput] = useState((initialFilters?.brands ?? []).join(', '));
  const [skuInput, setSkuInput] = useState((initialFilters?.skus ?? []).join(', '));
  const [productInput, setProductInput] = useState((initialFilters?.products ?? []).join(', '));
  const [batchInput, setBatchInput] = useState((initialFilters?.batches ?? []).join(', '));
  const [partnerInput, setPartnerInput] = useState((initialFilters?.partner_ids ?? []).join(', '));
  const [orderInput, setOrderInput] = useState((initialFilters?.order_ids ?? []).join(', '));
  const [ageingSel, setAgeingSel] = useState<string[]>(initialFilters?.ageing_buckets ?? []);
  const [paymentInput, setPaymentInput] = useState((initialFilters?.payment_states ?? []).join(', '));
  const [unattribOnly, setUnattribOnly] = useState(Boolean(initialFilters?.unattributed_brand_only));
  const [sortBy, setSortBy] = useState(initialFilters?.sort_by ?? 'created_at');
  const [sortDir, setSortDir] = useState(initialFilters?.sort_dir ?? 'desc');

  const [tickets, setTickets] = useState<SearchTicketItem[]>([]);
  const [totalDistinct, setTotalDistinct] = useState<number>(0);
  const [slaClockCount, setSlaClockCount] = useState<number>(0);
  const [buckets, setBuckets] = useState<IssueBucketsResponseDto | null>(null);
  const [combinedPrimary, setCombinedPrimary] = useState('BRAND');
  const [combinedSecondary, setCombinedSecondary] = useState('ISSUE_CATEGORY');

  const [savedViews, setSavedViews] = useState<SavedViewDto[]>([]);
  const [viewNameInput, setViewNameInput] = useState('');
  const [viewPersonalDefault, setViewPersonalDefault] = useState(false);

  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [bulkQueueId, setBulkQueueId] = useState('default');
  const [bulkAgentId, setBulkAgentId] = useState('care-1');
  const [bulkResult, setBulkResult] = useState<Array<{ ticket_id: string; status: string; message: string }>>([]);

  const [selectedId, setSelectedId] = useState<string | null>(initialTicketId ?? null);
  const [detail, setDetail] = useState<AdminTicketDto | null>(null);
  const [messages, setMessages] = useState<TicketMessageDto[]>([]);
  const [attachments, setAttachments] = useState<TicketAttachmentDto[]>([]);
  const [slas, setSlas] = useState<SlaInstanceDto[]>([]);
  const [partnerCases, setPartnerCases] = useState<PartnerCaseDto[]>([]);
  const [actions, setActions] = useState<ResolutionActionDto[]>([]);
  const [erasureHold, setErasureHold] = useState<Record<string, unknown> | null>(null);
  const [connectorCtx, setConnectorCtx] = useState<Record<string, unknown> | null>(null);
  const [auditEntries, setAuditEntries] = useState<Array<Record<string, unknown>>>([]);
  const [replyText, setReplyText] = useState('');
  const [replyVisibility, setReplyVisibility] = useState<'CUSTOMER_PUBLIC' | 'INTERNAL_ONLY'>('CUSTOMER_PUBLIC');
  const [nextStatus, setNextStatus] = useState('IN_PROGRESS');
  const [confirmTransitionOpen, setConfirmTransitionOpen] = useState(false);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    if (initialFilters) {
      setTab('all');
      setFilters({ ...initialFilters, limit: 50, offset: 0 });
      setStatusSel(initialFilters.statuses ?? []);
      setPrioSel(initialFilters.priorities ?? []);
      setDomainSel(initialFilters.domains ?? []);
      setSlaSel(initialFilters.sla_states ?? []);
      setAssignSel(initialFilters.assignment_states ?? []);
      setBrandInput((initialFilters.brands ?? []).join(', '));
      setSkuInput((initialFilters.skus ?? []).join(', '));
    }
  }, [initialFilters]);

  const loadList = useCallback(async () => {
    setError(null);
    try {
      const res = await client.searchTickets(filters).catch(async (err) => {
        // Fallback cleanly for legacy test mocks without /admin/tickets/search
        if (err && typeof err === 'object' && 'status' in err && Number((err as { status: number }).status) >= 400) {
          throw err;
        }
        const basic = await client.listTickets({ limit: 100 });
        return {
          total_distinct_tickets: Array.isArray(basic) ? basic.length : 0,
          sla_clock_count: 0,
          breached_sla_clocks: 0,
          at_risk_sla_clocks: 0,
          limit: 100,
          offset: 0,
          items: Array.isArray(basic) ? basic : [],
        };
      });
      const list = Array.isArray(res?.items) ? res.items : await client.listTickets({ limit: 100 });
      setTickets(list);
      setTotalDistinct(typeof res?.total_distinct_tickets === 'number' ? res.total_distinct_tickets : list.length);
      setSlaClockCount(typeof res?.sla_clock_count === 'number' ? res.sla_clock_count : 0);
      if (!selectedId && list.length > 0) {
        setSelectedId(list[0].id);
      }
    } catch (err) {
      setError(err);
    }
  }, [client, filters, selectedId]);

  const loadViews = useCallback(async () => {
    const views = await client.listSavedViews('TICKET_QUEUE').catch(() => [] as SavedViewDto[]);
    setSavedViews(Array.isArray(views) ? views : []);
  }, [client]);

  const loadBucketTab = useCallback(async (t: WorkspaceTab) => {
    if (t === 'all') return;
    setError(null);
    try {
      if (t === 'brand') {
        setBuckets(await client.getIssueBuckets({ dimension: 'BRAND' }));
      } else if (t === 'issue') {
        setBuckets(await client.getIssueBuckets({ dimension: 'ISSUE_CATEGORY' }));
      } else if (t === 'sla') {
        setBuckets(await client.getIssueBuckets({ dimension: 'SLA' }));
      } else if (t === 'combined') {
        setBuckets(await client.getIssueBuckets({ dimension: combinedPrimary, secondary_dimension: combinedSecondary }));
      }
    } catch (err) {
      setError(err);
    }
  }, [client, combinedPrimary, combinedSecondary]);

  const loadDetail = useCallback(async (id: string) => {
    setError(null);
    try {
      const [t, msgs, atts, tSlas, pCases, acts, aud] = await Promise.all([
        client.getTicket(id),
        client.getTicketMessages(id).catch(() => []),
        client.listTicketAttachments(id).catch(() => ({ items: [] })),
        client.getTicketSlas(id).catch(() => ({ ticket_id: id, instances: [], events: [], config_alerts: [] })),
        client.getTicketPartnerCases(id).catch(() => []),
        client.listTicketActions(id).catch(() => []),
        client.getTicketAudit(id).catch(() => [] as Array<Record<string, unknown>>),
      ]);
      setDetail(t);
      setMessages(Array.isArray(msgs) ? msgs : []);
      setAttachments(Array.isArray(atts?.items) ? atts.items : []);
      setSlas(Array.isArray(tSlas?.instances) ? tSlas.instances : []);
      setPartnerCases(Array.isArray(pCases) ? pCases : []);
      setActions(Array.isArray(acts) ? acts : []);
      setAuditEntries(Array.isArray(aud) ? aud : []);
      if (hasCapability(actor, 'COMPLIANCE_ERASURE_CHECK')) {
        client.getCustomerErasureHold(t.customer_id).then(setErasureHold).catch(() => setErasureHold(null));
      } else {
        setErasureHold(null);
      }
      client.getTicketConnectorContext(id).then(setConnectorCtx).catch(() => setConnectorCtx(null));
    } catch (err) {
      setError(err);
    }
  }, [client, actor]);

  useEffect(() => {
    void loadList();
    void loadViews();
  }, [loadList, loadViews]);

  useEffect(() => {
    if (tab !== 'all') void loadBucketTab(tab);
  }, [tab, loadBucketTab]);

  useEffect(() => {
    if (selectedId) void loadDetail(selectedId);
  }, [selectedId, loadDetail]);

  const applyFilterState = (nextOffset = 0) => {
    setFilters({
      q: searchQ.trim() || undefined,
      statuses: statusSel,
      priorities: prioSel,
      domains: domainSel,
      sla_states: slaSel,
      assignment_states: assignSel,
      brands: splitCsvInput(brandInput),
      skus: splitCsvInput(skuInput),
      products: splitCsvInput(productInput),
      batches: splitCsvInput(batchInput),
      partner_ids: splitCsvInput(partnerInput),
      order_ids: splitCsvInput(orderInput),
      payment_states: splitCsvInput(paymentInput),
      ageing_buckets: ageingSel,
      unattributed_brand_only: unattribOnly ? true : undefined,
      sort_by: sortBy,
      sort_dir: sortDir,
      limit: 50,
      offset: nextOffset,
    });
  };

  const clearAllFilters = () => {
    setSearchQ('');
    setStatusSel([]);
    setPrioSel([]);
    setDomainSel([]);
    setSlaSel([]);
    setAssignSel([]);
    setBrandInput('');
    setSkuInput('');
    setProductInput('');
    setBatchInput('');
    setPartnerInput('');
    setOrderInput('');
    setPaymentInput('');
    setAgeingSel([]);
    setUnattribOnly(false);
    setFilters({ limit: 50, offset: 0, sort_by: 'created_at', sort_dir: 'desc' });
  };

  const drillIntoBucket = (primaryKey: string, dimension: string, secondaryKey?: string | null) => {
    const next: TicketSearchFilters = { limit: 50, offset: 0, sort_by: 'created_at', sort_dir: 'desc' };
    if (dimension === 'BRAND') next.brands = [primaryKey];
    if (dimension === 'ISSUE_CATEGORY') next.domains = [primaryKey];
    if (dimension === 'SLA' && primaryKey !== 'NO_ACTIVE_SLA') next.sla_states = [primaryKey];
    if (dimension === 'PRODUCT') next.products = [primaryKey];
    if (dimension === 'SKU') next.skus = [primaryKey];
    if (dimension === 'PARTNER' && primaryKey !== 'PLATFORM') next.partner_ids = [primaryKey];
    if (secondaryKey && combinedSecondary === 'ISSUE_CATEGORY') next.domains = [secondaryKey];
    setFilters(next);
    setBrandInput((next.brands ?? []).join(', '));
    setDomainSel(next.domains ?? []);
    setSlaSel(next.sla_states ?? []);
    setTab('all');
  };

  const toggleVal = (arr: string[], setArr: (v: string[]) => void, val: string) => {
    setArr(arr.includes(val) ? arr.filter((x) => x !== val) : [...arr, val]);
  };

  const partnerRoutes = Array.isArray(connectorCtx?.partner_routes) ? (connectorCtx.partner_routes as Array<Record<string, unknown>>) : [];
  const shipments = Array.isArray(connectorCtx?.shipments) ? (connectorCtx.shipments as Array<Record<string, unknown>>) : [];
  const incidents = Array.isArray(connectorCtx?.incidents) ? (connectorCtx.incidents as Array<Record<string, unknown>>) : [];

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18 }}>
            Issue Queue & Bucket Workspace {initialLabel ? `· ${initialLabel}` : ''}
          </h2>
          <div style={{ fontSize: 12, color: '#64748b' }}>
            Distinct Matched Tickets: <strong>{totalDistinct}</strong> · Active SLA Clocks: <strong>{slaClockCount}</strong>
          </div>
        </div>
        <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
          {(
            [
              ['all', 'All Issue Queues'],
              ['brand', 'Brand Buckets'],
              ['issue', 'Issue Category Buckets'],
              ['sla', 'SLA & Breach Buckets'],
              ['combined', 'Combined Dimensions'],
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

      <ErrorBanner error={error} onRetry={() => void (tab === 'all' ? loadList() : loadBucketTab(tab))} />

      {tab !== 'all' ? (
        <div className="ht-sa-table-wrap">
          <div style={{ padding: '10px 12px', display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8, borderBottom: '1px solid #dce2ea' }}>
            <div>
              <strong>{buckets?.dimension ?? tab.toUpperCase()} Buckets</strong> · Distinct Open Tickets:{' '}
              <strong>{buckets?.total_distinct_tickets ?? 0}</strong> · Sum of Bucket Memberships (incl. multi-brand):{' '}
              <strong>{buckets?.sum_bucket_memberships ?? 0}</strong> · SLA Clocks: <strong>{buckets?.total_sla_clocks ?? 0}</strong>
            </div>
            {tab === 'combined' && (
              <div style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
                <select aria-label="Primary dimension" className="ht-sa-select" value={combinedPrimary} onChange={(e) => setCombinedPrimary(e.target.value)}>
                  <option value="BRAND">BRAND</option>
                  <option value="PARTNER">PARTNER</option>
                  <option value="SKU">SKU</option>
                  <option value="PRODUCT">PRODUCT</option>
                </select>
                <span>×</span>
                <select aria-label="Secondary dimension" className="ht-sa-select" value={combinedSecondary} onChange={(e) => setCombinedSecondary(e.target.value)}>
                  <option value="ISSUE_CATEGORY">ISSUE_CATEGORY</option>
                  <option value="SLA">SLA</option>
                  <option value="PARTNER">PARTNER</option>
                </select>
              </div>
            )}
          </div>
          <table className="ht-sa-table">
            <thead>
              <tr>
                <th>Bucket Key</th>
                <th>Bucket Name</th>
                <th>Distinct Tickets</th>
                <th>P0 / P1</th>
                <th>SLA Clocks</th>
                <th>Breached / Risk</th>
                <th>Oldest (UTC)</th>
                <th>Earliest SLA Due</th>
                <th>Drill-Down</th>
              </tr>
            </thead>
            <tbody>
              {(buckets?.buckets ?? []).map((b) => (
                <tr key={b.bucket_key}>
                  <td><code>{b.bucket_key}</code></td>
                  <td><strong>{b.bucket_name}</strong></td>
                  <td><strong>{b.distinct_ticket_count}</strong></td>
                  <td>{b.p0_count} P0 / {b.p0_p1_count} P0-P1</td>
                  <td>{b.sla_clock_count}</td>
                  <td>
                    <span className={`ht-sa-badge ${b.breached_count > 0 ? 'critical' : ''}`}>{b.breached_count} B</span>{' '}
                    <span className={`ht-sa-badge ${b.at_risk_count > 0 ? 'warn' : ''}`}>{b.at_risk_count} R</span>
                  </td>
                  <td style={{ fontSize: 11.5 }}>{b.oldest_created_at ?? '—'}</td>
                  <td style={{ fontSize: 11.5 }}>{b.earliest_sla_deadline ?? '—'}</td>
                  <td>
                    <button
                      type="button"
                      className="ht-sa-btn primary"
                      onClick={() => drillIntoBucket(b.primary_key, buckets?.dimension ?? 'ISSUE_CATEGORY', b.secondary_key)}
                    >
                      View Filtered Tickets
                    </button>
                  </td>
                </tr>
              ))}
              {(buckets?.buckets ?? []).length === 0 && (
                <tr><td colSpan={9} style={{ color: '#64748b' }}>No open tickets in selected bucket dimension.</td></tr>
              )}
            </tbody>
          </table>
        </div>
      ) : (
        <>
          <div className="ht-sa-card" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
              <input
                aria-label="Search tickets"
                className="ht-sa-input"
                placeholder="Search #, customer, SKU, order..."
                value={searchQ}
                onChange={(e) => setSearchQ(e.target.value)}
                style={{ minWidth: 200 }}
              />
              <button type="button" className="ht-sa-btn" onClick={() => setFilterDrawerOpen((v) => !v)}>
                {filterDrawerOpen ? 'Hide Multi-Filters' : 'Advanced Filters (19 dims)'}
              </button>
              <button type="button" className="ht-sa-btn primary" onClick={() => applyFilterState(0)}>
                Apply Filters
              </button>
              <button type="button" className="ht-sa-btn" onClick={clearAllFilters}>
                Clear Filters
              </button>
              <select aria-label="Sort field" className="ht-sa-select" value={sortBy} onChange={(e) => setSortBy(e.target.value)}>
                <option value="created_at">Sort: Created</option>
                <option value="updated_at">Sort: Updated</option>
                <option value="priority">Sort: Priority</option>
                <option value="status">Sort: Status</option>
              </select>
              <select aria-label="Sort direction" className="ht-sa-select" value={sortDir} onChange={(e) => setSortDir(e.target.value)}>
                <option value="desc">Desc</option>
                <option value="asc">Asc</option>
              </select>
              {onSendFiltersToExports && (
                <button
                  type="button"
                  className="ht-sa-btn"
                  onClick={() => onSendFiltersToExports(filters, selectedIds)}
                >
                  Export Scope ({selectedIds.length > 0 ? `${selectedIds.length} sel` : totalDistinct})
                </button>
              )}
            </div>

            {filterDrawerOpen && (
              <div style={{ borderTop: '1px solid #e2e8f0', paddingTop: 10, display: 'flex', flexDirection: 'column', gap: 8 }}>
                <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap', fontSize: 12 }}>
                  <div>
                    <strong>Status (OR): </strong>
                    {['NEW', 'TRIAGED', 'IN_PROGRESS', 'WAITING_CUSTOMER', 'WAITING_PARTNER', 'RESOLVED', 'CLOSED'].map((st) => (
                      <label key={st} style={{ marginRight: 6 }}>
                        <input type="checkbox" checked={statusSel.includes(st)} onChange={() => toggleVal(statusSel, setStatusSel, st)} /> {st}
                      </label>
                    ))}
                  </div>
                  <div>
                    <strong>Priority: </strong>
                    {['P0', 'P1', 'P2', 'P3'].map((pr) => (
                      <label key={pr} style={{ marginRight: 6 }}>
                        <input type="checkbox" checked={prioSel.includes(pr)} onChange={() => toggleVal(prioSel, setPrioSel, pr)} /> {pr}
                      </label>
                    ))}
                  </div>
                  <div>
                    <strong>SLA State: </strong>
                    {['RUNNING', 'AT_RISK', 'BREACHED', 'PAUSED', 'COMPLETED'].map((ss) => (
                      <label key={ss} style={{ marginRight: 6 }}>
                        <input type="checkbox" checked={slaSel.includes(ss)} onChange={() => toggleVal(slaSel, setSlaSel, ss)} /> {ss}
                      </label>
                    ))}
                  </div>
                  <div>
                    <strong>Ageing: </strong>
                    {['LT_24H', 'D1_TO_3D', 'GT_3D'].map((ag) => (
                      <label key={ag} style={{ marginRight: 6 }}>
                        <input type="checkbox" checked={ageingSel.includes(ag)} onChange={() => toggleVal(ageingSel, setAgeingSel, ag)} /> {ag}
                      </label>
                    ))}
                  </div>
                  <div>
                    <strong>Assignment: </strong>
                    {['ASSIGNED', 'UNASSIGNED'].map((asg) => (
                      <label key={asg} style={{ marginRight: 6 }}>
                        <input type="checkbox" checked={assignSel.includes(asg)} onChange={() => toggleVal(assignSel, setAssignSel, asg)} /> {asg}
                      </label>
                    ))}
                  </div>
                </div>
                <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                  <input aria-label="Brand filter CSV" className="ht-sa-input" placeholder="Brands CSV (brand-purefuel, UNATTRIBUTED)" value={brandInput} onChange={(e) => setBrandInput(e.target.value)} />
                  <input aria-label="SKU filter CSV" className="ht-sa-input" placeholder="SKUs CSV (SKU-WHEY-1)" value={skuInput} onChange={(e) => setSkuInput(e.target.value)} />
                  <input aria-label="Product filter CSV" className="ht-sa-input" placeholder="Products CSV" value={productInput} onChange={(e) => setProductInput(e.target.value)} />
                  <input aria-label="Batch filter CSV" className="ht-sa-input" placeholder="Batch # CSV" value={batchInput} onChange={(e) => setBatchInput(e.target.value)} />
                  <input aria-label="Partner filter CSV" className="ht-sa-input" placeholder="Partner IDs CSV" value={partnerInput} onChange={(e) => setPartnerInput(e.target.value)} />
                  <input aria-label="Order filter CSV" className="ht-sa-input" placeholder="Order IDs CSV" value={orderInput} onChange={(e) => setOrderInput(e.target.value)} />
                  <input aria-label="Payment state CSV" className="ht-sa-input" placeholder="Payment states (PROPOSED, UNCERTAIN)" value={paymentInput} onChange={(e) => setPaymentInput(e.target.value)} />
                  <label style={{ display: 'inline-flex', alignItems: 'center', gap: 4, fontSize: 12 }}>
                    <input type="checkbox" checked={unattribOnly} onChange={(e) => setUnattribOnly(e.target.checked)} /> Unattributed Brand Only
                  </label>
                </div>
                <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center', borderTop: '1px dashed #e2e8f0', paddingTop: 8 }}>
                  <strong style={{ fontSize: 12 }}>Saved Views ({savedViews.length}):</strong>
                  {savedViews.map((sv) => (
                    <span key={sv.id} style={{ display: 'inline-flex', gap: 4, alignItems: 'center' }}>
                      <button
                        type="button"
                        className="ht-sa-btn"
                        onClick={() => {
                          setFilters({ ...(sv.filters as TicketSearchFilters), limit: 50, offset: 0 });
                        }}
                      >
                        {sv.is_personal_default ? '★ ' : ''}{sv.name}
                      </button>
                      <button
                        type="button"
                        className="ht-sa-btn"
                        aria-label={`Delete view ${sv.name}`}
                        onClick={async () => {
                          await client.deleteSavedView(sv.id);
                          await loadViews();
                        }}
                      >
                        ×
                      </button>
                    </span>
                  ))}
                  <input
                    aria-label="New saved view name"
                    className="ht-sa-input"
                    placeholder="Save filter view name..."
                    value={viewNameInput}
                    onChange={(e) => setViewNameInput(e.target.value)}
                  />
                  <label style={{ fontSize: 12 }}>
                    <input type="checkbox" checked={viewPersonalDefault} onChange={(e) => setViewPersonalDefault(e.target.checked)} /> Default
                  </label>
                  <button
                    type="button"
                    className="ht-sa-btn"
                    disabled={!viewNameInput.trim()}
                    onClick={async () => {
                      await client.createSavedView({
                        scope_type: 'TICKET_QUEUE',
                        name: viewNameInput.trim(),
                        is_personal_default: viewPersonalDefault,
                        filters: filters as Record<string, unknown>,
                      });
                      setViewNameInput('');
                      await loadViews();
                    }}
                  >
                    Save View
                  </button>
                </div>
              </div>
            )}

            {hasCapability(actor, 'TICKETS_ASSIGN') && selectedIds.length > 0 && (
              <div className="ht-sa-banner info" style={{ flexWrap: 'wrap' }}>
                <span>
                  <strong>Bulk Queue Actions ({selectedIds.length} selected):</strong> Eligible assign/reassign/escalate only (zero bulk refunds/approvals).
                </span>
                <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                  <input aria-label="Bulk queue ID" className="ht-sa-input" value={bulkQueueId} onChange={(e) => setBulkQueueId(e.target.value)} placeholder="Queue ID (default)" style={{ width: 110 }} />
                  <input aria-label="Bulk agent ID" className="ht-sa-input" value={bulkAgentId} onChange={(e) => setBulkAgentId(e.target.value)} placeholder="Agent ID (care-1)" style={{ width: 110 }} />
                  <button
                    type="button"
                    className="ht-sa-btn primary"
                    onClick={async () => {
                      const itemsPayload = selectedIds.map((id) => {
                        const row = tickets.find((tk) => tk.id === id);
                        return { ticket_id: id, expected_row_version: row?.row_version ?? 1 };
                      });
                      const out = await client.executeBulkQueueOp({
                        operation: 'ASSIGN',
                        items: itemsPayload,
                        queue_id: bulkQueueId || undefined,
                        agent_id: bulkAgentId || undefined,
                        reason: 'Bulk queue assignment from Admin workspace',
                      });
                      setBulkResult(out.outcomes);
                      await loadList();
                    }}
                  >
                    Bulk Assign
                  </button>
                  <button
                    type="button"
                    className="ht-sa-btn"
                    onClick={async () => {
                      const itemsPayload = selectedIds.map((id) => {
                        const row = tickets.find((tk) => tk.id === id);
                        return { ticket_id: id, expected_row_version: row?.row_version ?? 1 };
                      });
                      const out = await client.executeBulkQueueOp({
                        operation: 'ESCALATE',
                        items: itemsPayload,
                        target_level: 2,
                        reason: 'Bulk escalation review from Admin workspace',
                      });
                      setBulkResult(out.outcomes);
                      await loadList();
                    }}
                  >
                    Bulk Escalate
                  </button>
                </div>
              </div>
            )}

            {bulkResult.length > 0 && (
              <div style={{ fontSize: 12, padding: '6px 10px', background: '#f8fafc', borderRadius: 6, border: '1px solid #cbd5e1' }}>
                <strong>Bulk Outcomes:</strong>{' '}
                {bulkResult.map((r) => `${r.ticket_id.slice(0, 8)}:${r.status}`).join(' · ')}
              </div>
            )}
          </div>

          <div className="ht-sa-split">
            <div className="ht-sa-table-wrap">
              <table className="ht-sa-table">
                <thead>
                  <tr>
                    <th style={{ width: 28 }}>
                      <input
                        type="checkbox"
                        aria-label="Select all visible tickets"
                        checked={tickets.length > 0 && selectedIds.length === tickets.length}
                        onChange={(e) => setSelectedIds(e.target.checked ? tickets.map((tk) => tk.id) : [])}
                      />
                    </th>
                    <th>Ticket</th>
                    <th>Subject & Brand</th>
                    <th>Priority</th>
                    <th>Status</th>
                    <th>Ver</th>
                  </tr>
                </thead>
                <tbody>
                  {tickets.map((t) => (
                    <tr
                      key={t.id}
                      onClick={() => setSelectedId(t.id)}
                      style={{ cursor: 'pointer', background: t.id === selectedId ? '#ecfdf5' : undefined }}
                    >
                      <td onClick={(e) => e.stopPropagation()}>
                        <input
                          type="checkbox"
                          aria-label={`Select ${t.ticket_number}`}
                          checked={selectedIds.includes(t.id)}
                          onChange={() => toggleVal(selectedIds, setSelectedIds, t.id)}
                        />
                      </td>
                      <td>
                        <strong>{t.ticket_number}</strong>
                        <div style={{ fontSize: 11, color: '#64748b' }}>{t.domain_category}</div>
                      </td>
                      <td>
                        <div>{t.subject}</div>
                        <div style={{ fontSize: 11, color: '#64748b' }}>
                          {t.brands && t.brands.length > 0
                            ? t.brands.map((b) => b.brand_name).join(', ')
                            : t.brand_status ?? '—'}
                          {t.skus && t.skus.length > 0 ? ` · ${t.skus.join(', ')}` : ''}
                        </div>
                      </td>
                      <td><StatusBadge value={t.priority} /></td>
                      <td><StatusBadge value={t.status} /></td>
                      <td>v{t.row_version}</td>
                    </tr>
                  ))}
                  {tickets.length === 0 && (
                    <tr><td colSpan={6} style={{ color: '#64748b' }}>No tickets match active filters.</td></tr>
                  )}
                </tbody>
              </table>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              {!detail ? (
                <div className="ht-sa-card">Select a ticket to inspect attribution, SLA timers, evidence, and audit.</div>
              ) : (
                <>
                  <div className="ht-sa-card">
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 10 }}>
                      <div>
                        <div style={{ fontSize: 11, color: '#64748b' }}>
                          {detail.ticket_number} · Customer <code>{detail.customer_id}</code> · Row v{detail.row_version}
                        </div>
                        <h3 style={{ margin: '4px 0' }}>{detail.subject}</h3>
                        <p style={{ margin: 0, color: '#334155' }}>{detail.description}</p>
                      </div>
                      <StatusBadge value={detail.status} />
                    </div>

                    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, marginTop: 10 }}>
                      {detail.entity_links.map((ln, idx) => (
                        <span key={idx} className="ht-sa-badge info">
                          {ln.entity_type}: {ln.entity_id}
                          {ln.brand_name ? ` · Brand: ${ln.brand_name}` : ''}
                          {ln.sku_id ? ` · SKU: ${ln.sku_id}` : ''}
                          {ln.batch_number ? ` · Batch: ${ln.batch_number}` : ''}
                          {ln.partner_id ? ` · Partner: ${ln.partner_id}` : ''}
                        </span>
                      ))}
                      {erasureHold && (
                        <span className="ht-sa-badge warn">
                          DPDP Erasure: {String(erasureHold.erasure_decision ?? 'CHECKED')}
                        </span>
                      )}
                    </div>

                    {hasCapability(actor, 'TICKETS_WRITE') && (
                      <div style={{ display: 'flex', gap: 8, marginTop: 12, flexWrap: 'wrap', alignItems: 'center' }}>
                        {hasCapability(actor, 'TICKETS_ASSIGN') && (
                          <button
                            type="button"
                            className="ht-sa-btn"
                            onClick={async () => {
                              try {
                                await client.claimTicket(detail.id, detail.row_version);
                                await loadDetail(detail.id);
                              } catch (err) { setError(err); }
                            }}
                          >
                            Claim Ticket
                          </button>
                        )}
                        <select
                          aria-label="Target ticket status"
                          className="ht-sa-select"
                          value={nextStatus}
                          onChange={(e) => setNextStatus(e.target.value)}
                        >
                          <option value="TRIAGED">TRIAGED</option>
                          <option value="IN_PROGRESS">IN_PROGRESS</option>
                          <option value="WAITING_CUSTOMER">WAITING_CUSTOMER</option>
                          <option value="RESOLVED">RESOLVED</option>
                          <option value="CLOSED">CLOSED</option>
                        </select>
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          onClick={() => setConfirmTransitionOpen(true)}
                        >
                          Transition Status
                        </button>
                      </div>
                    )}
                  </div>

                  <div className="ht-sa-card">
                    <strong>SLA Clocks ({slas.length}), Partner Cases ({partnerCases.length}) & Attribution</strong>
                    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
                      {slas.map((s) => (
                        <span key={s.id} className="ht-sa-badge">
                          {s.timer_type}: <StatusBadge value={s.state} />
                        </span>
                      ))}
                      {partnerCases.map((p) => (
                        <span key={p.id} className="ht-sa-badge info">
                          Partner {p.partner_id}: {p.status}
                        </span>
                      ))}
                      {actions.map((action) => (
                        <span key={action.id} className="ht-sa-badge warn">
                          {action.action_type} ({action.approval_state}/{action.execution_state})
                        </span>
                      ))}
                    </div>
                    {connectorCtx && (
                      <div style={{ marginTop: 10, display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))', gap: 8, fontSize: 12, background: '#f8fafc', padding: 8, borderRadius: 6 }}>
                        <div>
                          <div style={{ color: '#64748b', fontSize: 11 }}>Partner Scope</div>
                          <strong>{connectorCtx.partner_scoped ? 'Partner-Scoped' : 'Platform Admin View'}</strong>
                        </div>
                        <div>
                          <div style={{ color: '#64748b', fontSize: 11 }}>Historical Partner Routes</div>
                          <strong>{partnerRoutes.length} route(s)</strong>
                        </div>
                        <div>
                          <div style={{ color: '#64748b', fontSize: 11 }}>Tracked Shipments</div>
                          <strong>{shipments.length} shipment(s)</strong>
                        </div>
                        <div>
                          <div style={{ color: '#64748b', fontSize: 11 }}>Correlated Incidents</div>
                          <strong>{incidents.length} incident(s)</strong>
                        </div>
                      </div>
                    )}
                    {detail.related_callbacks && detail.related_callbacks.length > 0 && (
                      <div style={{ marginTop: 10 }}>
                        <strong style={{ fontSize: 12 }}>Related Callbacks ({detail.related_callbacks.length})</strong>
                        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, marginTop: 6 }}>
                          {detail.related_callbacks.map((rc) => (
                            <span key={rc.id} className={`ht-sa-badge ${rc.is_overdue ? 'critical' : rc.is_safety_urgent ? 'warn' : 'info'}`}>
                              {rc.callback_number} · {rc.status} · {rc.attempt_count} try{rc.attempt_count === 1 ? '' : 's'}
                              {rc.last_attempt_outcome ? ` (${rc.last_attempt_outcome})` : ''}
                              {rc.assigned_agent_id ? ` · ${rc.assigned_agent_id}` : ''}
                            </span>
                          ))}
                        </div>
                      </div>
                    )}
                  </div>

                  <div className="ht-sa-card">
                    <strong>Evidence & Quarantine Governance ({attachments.length})</strong>
                    <ul style={{ margin: '8px 0 0', paddingLeft: 18 }}>
                      {attachments.map((att) => (
                        <li key={att.id} style={{ marginBottom: 6 }}>
                          <strong>{att.filename}</strong> ({att.mime_type}, {att.size_bytes} B) ·{' '}
                          <StatusBadge value={att.scan_status} /> · <span>{att.visibility}</span>{' '}
                          {att.legal_hold && <StatusBadge value="LEGAL_HOLD" />}
                          {hasCapability(actor, 'COMPLIANCE_LEGAL_HOLD') && (
                            <button
                              type="button"
                              className="ht-sa-btn"
                              style={{ marginLeft: 8 }}
                              onClick={async () => {
                                try {
                                  await client.setAttachmentLegalHold(att.id, {
                                    legal_hold: !att.legal_hold,
                                    reason: 'Compliance hold update',
                                  });
                                  await loadDetail(detail.id);
                                } catch (err) { setError(err); }
                              }}
                            >
                              {att.legal_hold ? 'Release Hold' : 'Place Legal Hold'}
                            </button>
                          )}
                        </li>
                      ))}
                      {attachments.length === 0 && <li style={{ color: '#64748b' }}>No attachments uploaded.</li>}
                    </ul>
                  </div>

                  <div className="ht-sa-card">
                    <strong>Messages ({messages.length})</strong>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, marginTop: 8, maxHeight: 160, overflowY: 'auto' }}>
                      {messages.map((m) => (
                        <div key={m.id} style={{ padding: 8, borderRadius: 6, background: m.visibility === 'INTERNAL_ONLY' ? '#fffbeb' : '#f8fafc', border: '1px solid #e2e8f0' }}>
                          <div style={{ fontSize: 11, color: '#64748b' }}>{m.sender_type} ({m.sender_id}) · {m.visibility}</div>
                          <div>{m.body}</div>
                        </div>
                      ))}
                    </div>
                    {hasCapability(actor, 'TICKETS_WRITE') && (
                      <div style={{ display: 'flex', gap: 8, marginTop: 10 }}>
                        <select
                          aria-label="Message visibility"
                          className="ht-sa-select"
                          value={replyVisibility}
                          onChange={(e) => setReplyVisibility(e.target.value as 'CUSTOMER_PUBLIC' | 'INTERNAL_ONLY')}
                        >
                          <option value="CUSTOMER_PUBLIC">CUSTOMER_PUBLIC (Public)</option>
                          <option value="INTERNAL_ONLY">INTERNAL_ONLY</option>
                        </select>
                        <input
                          aria-label="Ticket reply message"
                          className="ht-sa-input"
                          style={{ flex: 1 }}
                          value={replyText}
                          onChange={(e) => setReplyText(e.target.value)}
                          placeholder="Write public reply or internal note..."
                        />
                        <button
                          type="button"
                          className="ht-sa-btn primary"
                          disabled={!replyText.trim()}
                          onClick={async () => {
                            try {
                              await client.postTicketMessage(detail.id, {
                                body: replyText.trim(),
                                visibility: replyVisibility,
                              });
                              setReplyText('');
                              await loadDetail(detail.id);
                            } catch (err) { setError(err); }
                          }}
                        >
                          Send
                        </button>
                      </div>
                    )}
                  </div>

                  <div className="ht-sa-card">
                    <strong>Immutable Audit Log ({auditEntries.length})</strong>
                    <div style={{ maxHeight: 130, overflowY: 'auto', marginTop: 6, fontSize: 11.5, color: '#475569' }}>
                      {auditEntries.slice(0, 12).map((ae, i) => (
                        <div key={i} style={{ padding: '3px 0', borderBottom: '1px solid #f1f5f9' }}>
                          {String(ae.occurred_at ?? '')} — <strong>{String(ae.action ?? '')}</strong> by{' '}
                          <code>{String(ae.actor_id ?? ae.actor_role ?? 'system')}</code>
                        </div>
                      ))}
                    </div>
                  </div>
                </>
              )}
            </div>
          </div>
        </>
      )}

      {detail && (
        <ConfirmActionModal
          open={confirmTransitionOpen}
          title={`Transition ${detail.ticket_number} -> ${nextStatus}`}
          summary={`Current row version: v${detail.row_version}. Stale versions fail cleanly with HTTP 409 conflict.`}
          confirmLabel={`Set ${nextStatus}`}
          onCancel={() => setConfirmTransitionOpen(false)}
          onConfirm={async (reason) => {
            try {
              await client.transitionTicket(detail.id, {
                to_status: nextStatus,
                expected_row_version: detail.row_version,
                reason,
                resolution_code: nextStatus === 'RESOLVED' ? 'EXPLAINED' : undefined,
              });
              setConfirmTransitionOpen(false);
              await loadDetail(detail.id);
              await loadList();
            } catch (err) {
              setConfirmTransitionOpen(false);
              setError(err);
            }
          }}
        />
      )}
    </div>
  );
}
