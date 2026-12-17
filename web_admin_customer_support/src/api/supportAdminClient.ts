import type { SupportAdminHostAdapter } from '../contracts/hostAdapter';
import type {
  AdminTicketDto,
  CallbackQueueResponseDto,
  CallbackRequestDto,
  DashboardIntelligenceDto,
  DataExportJobDto,
  HumanChannelConfigDto,
  IssueBucketsResponseDto,
  PartnerCaseDto,
  ResolutionActionDto,
  SavedViewDto,
  SlaInstanceDto,
  TicketAttachmentDto,
  TicketMessageDto,
  TicketSearchFilters,
  TicketSearchResultDto,
} from '../contracts/types';

export class SupportApiError extends Error {
  constructor(
    message: string,
    public readonly status: number,
    public readonly code: string,
    public readonly details?: unknown,
  ) {
    super(message);
    this.name = 'SupportApiError';
  }

  get isStaleRowVersion(): boolean {
    return this.status === 409;
  }

  get isForbidden(): boolean {
    return this.status === 403;
  }

  get isUnauthorized(): boolean {
    return this.status === 401;
  }
}

import type { SupportActor } from '../contracts/types';

function actorFingerprint(actor: SupportActor | null): string {
  if (!actor) return 'ANON';
  const partners = [...(actor.partnerIds ?? [])].sort().join(',');
  const teams = [...(actor.teamScopes ?? [])].sort().join(',');
  return `${actor.id}|${actor.role}|${actor.principalType}|${partners}|${teams}`;
}

interface BoundSessionSnapshot {
  actorKey: string;
  authGeneration: number | null;
  scopeKey: string | null;
}

function isSafeRetryableMutation(method: string, urlStr: string, bodyStr?: string): boolean {
  const upper = method.toUpperCase();
  if (upper === 'GET' || upper === 'HEAD') return true;
  let path = '';
  try {
    path = new URL(urlStr, 'http://localhost').pathname;
  } catch {
    path = urlStr;
  }
  // Read-only search endpoint uses POST for structured filter body.
  if (upper === 'POST' && path.endsWith('/admin/tickets/search')) return true;
  if (!bodyStr) return false;
  try {
    const parsed = JSON.parse(bodyStr) as Record<string, unknown> | null;
    if (!parsed || typeof parsed !== 'object') return false;
    if (typeof parsed.idempotency_key === 'string' && parsed.idempotency_key.trim().length > 0) {
      return true;
    }
    if (typeof parsed.expected_row_version === 'number') return true;
    if (typeof parsed.expected_payload_hash === 'string' && parsed.expected_payload_hash.length > 0) {
      return true;
    }
    if (
      Array.isArray(parsed.items) &&
      parsed.items.length > 0 &&
      parsed.items.every(
        (it) => it && typeof it === 'object' && typeof (it as { expected_row_version?: unknown }).expected_row_version === 'number',
      )
    ) {
      return true;
    }
  } catch {
    return false;
  }
  return false;
}

export class SupportAdminClient {
  private destroyed = false;
  private readonly activeControllers = new Set<AbortController>();
  private inFlightRefresh: {
    actorKey: string;
    authGeneration: number | null;
    token: string;
    promise: Promise<string | null>;
  } | null = null;

  constructor(private readonly adapter: SupportAdminHostAdapter) {}

  destroy(): void {
    this.destroyed = true;
    this.inFlightRefresh = null;
    for (const ctrl of this.activeControllers) {
      ctrl.abort();
    }
    this.activeControllers.clear();
  }

  private captureSessionSnapshot(): BoundSessionSnapshot | null {
    if (this.destroyed || !this.adapter.actor) return null;
    const hostState = this.adapter.getSessionState?.();
    if (hostState && !hostState.isAuthenticated) return null;
    return {
      actorKey: actorFingerprint(this.adapter.actor),
      authGeneration: hostState ? hostState.authGeneration : null,
      scopeKey: hostState ? hostState.scopeKey : (this.adapter.sessionKey ?? null),
    };
  }

  private isSameActiveSession(expected: BoundSessionSnapshot): boolean {
    if (this.destroyed || !this.adapter.actor) return false;
    if (actorFingerprint(this.adapter.actor) !== expected.actorKey) return false;
    const hostState = this.adapter.getSessionState?.();
    if (hostState) {
      if (!hostState.isAuthenticated) return false;
      if (expected.authGeneration !== null && hostState.authGeneration !== expected.authGeneration) {
        return false;
      }
      if (expected.scopeKey !== null && hostState.scopeKey !== expected.scopeKey) {
        return false;
      }
    } else if (expected.scopeKey !== null && (this.adapter.sessionKey ?? null) !== expected.scopeKey) {
      return false;
    }
    return true;
  }

  private notifyUnauthorizedIfSameSession(expected: BoundSessionSnapshot): void {
    if (!this.isSameActiveSession(expected)) return;
    this.adapter.onUnauthorized?.({
      authGeneration: expected.authGeneration ?? undefined,
      scopeKey: expected.scopeKey ?? undefined,
    });
  }

  private buildUrl(
    path: string,
    query?: Record<string, string | number | boolean | undefined>,
  ): string {
    const base = this.adapter.apiBaseUrl.replace(/\/+$/, '');
    const normalizedPath = path.startsWith('/') ? path : `/${path}`;
    if (normalizedPath.includes('..') || normalizedPath.toLowerCase().includes('%2e') || normalizedPath.includes('\\')) {
      throw new SupportApiError('Unsafe route path rejected', 400, 'INVALID_PATH');
    }
    const url = new URL(`${base}${normalizedPath}`);
    if (query) {
      for (const [k, v] of Object.entries(query)) {
        if (v !== undefined && v !== '') {
          url.searchParams.set(k, String(v));
        }
      }
    }
    return url.toString();
  }

  private async singleFlightRefresh(
    expected: BoundSessionSnapshot,
    failedToken: string,
  ): Promise<string | null> {
    if (!this.adapter.refreshAccessToken || !this.isSameActiveSession(expected)) {
      this.inFlightRefresh = null;
      return null;
    }

    // Delayed 401 after another same-session call already rotated credentials: reuse current token without redundant refresh.
    const latestToken = await this.adapter.getAccessToken();
    if (!this.isSameActiveSession(expected)) {
      this.inFlightRefresh = null;
      return null;
    }
    if (latestToken && latestToken !== failedToken) {
      return latestToken;
    }

    if (
      this.inFlightRefresh &&
      this.inFlightRefresh.actorKey === expected.actorKey &&
      this.inFlightRefresh.authGeneration === expected.authGeneration &&
      this.inFlightRefresh.token === failedToken
    ) {
      return this.inFlightRefresh.promise;
    }

    const refreshFn = this.adapter.refreshAccessToken;
    const entry: {
      actorKey: string;
      authGeneration: number | null;
      token: string;
      promise: Promise<string | null>;
    } = {
      actorKey: expected.actorKey,
      authGeneration: expected.authGeneration,
      token: failedToken,
      promise: Promise.resolve(null),
    };
    entry.promise = (async () => {
      try {
        const nextToken = await refreshFn();
        // Do not reuse a refreshed token if logout, cross-tab switch, or account/role/partner switch occurred mid-refresh.
        if (!nextToken || !this.isSameActiveSession(expected)) {
          return null;
        }
        return nextToken;
      } catch {
        return null;
      } finally {
        if (this.inFlightRefresh === entry) {
          this.inFlightRefresh = null;
        }
      }
    })();

    this.inFlightRefresh = entry;
    return entry.promise;
  }

  private async fetchWithSingleFlightAuth(
    url: string,
    init: { method: string; body?: string },
  ): Promise<{ response: Response; session: BoundSessionSnapshot; controller: AbortController }> {
    const bound = this.captureSessionSnapshot();
    if (!bound) {
      this.inFlightRefresh = null;
      throw new SupportApiError('Authenticated actor required', 401, 'UNAUTHENTICATED');
    }

    const controller = new AbortController();
    this.activeControllers.add(controller);

    try {
      const token = await this.adapter.getAccessToken();
      if (!token) {
        if (this.isSameActiveSession(bound)) {
          this.notifyUnauthorizedIfSameSession(bound);
        }
        throw new SupportApiError('Authentication token missing', 401, 'UNAUTHENTICATED');
      }
      if (!this.isSameActiveSession(bound) || controller.signal.aborted) {
        throw new SupportApiError('Session identity changed before request dispatch', 401, 'IDENTITY_CHANGED');
      }

      const performFetch = (rawToken: string) => {
        const headers: Record<string, string> = {
          Authorization: rawToken.startsWith('Bearer ') ? rawToken : `Bearer ${rawToken}`,
          'Cache-Control': 'no-store',
        };
        if (init.body !== undefined) {
          headers['Content-Type'] = 'application/json';
        }
        return fetch(url, {
          method: init.method,
          headers,
          body: init.body,
          signal: controller.signal,
        });
      };

      let res = await performFetch(token);

      if (!this.isSameActiveSession(bound) || controller.signal.aborted) {
        throw new SupportApiError('Session identity changed while request was in flight', 401, 'IDENTITY_CHANGED');
      }

      if (res.status === 401 && this.adapter.refreshAccessToken) {
        if (!isSafeRetryableMutation(init.method, url, init.body)) {
          this.notifyUnauthorizedIfSameSession(bound);
          throw new SupportApiError(
            'Non-idempotent mutation rejected with 401 and will not be automatically retried',
            401,
            'MUTATION_RETRY_BLOCKED',
          );
        }
        const refreshed = await this.singleFlightRefresh(bound, token);
        if (!this.isSameActiveSession(bound) || controller.signal.aborted) {
          throw new SupportApiError('Session invalidated before retry', 401, 'IDENTITY_CHANGED');
        }
        if (refreshed && refreshed !== token) {
          // Maximum 1 retry per eligible request after single-flight refresh; never replay if identity changed.
          res = await performFetch(refreshed);
          if (!this.isSameActiveSession(bound) || controller.signal.aborted) {
            throw new SupportApiError('Session identity changed after retry', 401, 'IDENTITY_CHANGED');
          }
        } else if (!refreshed && this.isSameActiveSession(bound)) {
          this.notifyUnauthorizedIfSameSession(bound);
          return { response: res, session: bound, controller };
        }
      }

      if (res.status === 401) {
        this.notifyUnauthorizedIfSameSession(bound);
      }

      return { response: res, session: bound, controller };
    } finally {
      this.activeControllers.delete(controller);
    }
  }

  async request<T>(
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    path: string,
    opts?: {
      query?: Record<string, string | number | boolean | undefined>;
      body?: unknown;
    },
  ): Promise<T> {
    if (this.adapter.transport) {
      return this.adapter.transport.request<T>({
        method,
        path,
        query: opts?.query,
        body: opts?.body,
      });
    }

    const url = this.buildUrl(path, opts?.query);
    const bodyStr = opts?.body === undefined ? undefined : JSON.stringify(opts.body);
    const { response: res, session, controller } = await this.fetchWithSingleFlightAuth(url, { method, body: bodyStr });

    const rawText = await res.text();
    if (!this.isSameActiveSession(session) || controller.signal.aborted) {
      throw new SupportApiError('Session invalidated before response delivery', 401, 'IDENTITY_CHANGED');
    }
    let parsed: unknown = null;
    if (rawText) {
      try {
        parsed = JSON.parse(rawText);
      } catch {
        parsed = rawText;
      }
    }

    if (!res.ok) {
      const detail =
        typeof parsed === 'object' && parsed !== null && 'detail' in parsed
          ? (parsed as { detail: unknown }).detail
          : parsed;
      const msg =
        typeof detail === 'object' && detail !== null && 'message' in detail
          ? String((detail as { message: unknown }).message)
          : typeof detail === 'string'
            ? detail
            : `Support API error HTTP ${res.status}`;
      const code =
        typeof detail === 'object' && detail !== null && 'code' in detail
          ? String((detail as { code: unknown }).code)
          : `HTTP_${res.status}`;
      throw new SupportApiError(msg, res.status, code, detail);
    }

    return parsed as T;
  }

  async downloadExportBlob(exportId: string): Promise<Blob> {
    const url = this.buildUrl(`/api/v1/support/admin/exports/${encodeURIComponent(exportId)}/download`);
    const { response: res, session, controller } = await this.fetchWithSingleFlightAuth(url, { method: 'GET' });
    if (!res.ok) {
      const errBody = await res.json().catch(() => ({}));
      const msg = errBody?.detail?.message ?? `Download failed HTTP ${res.status}`;
      throw new SupportApiError(msg, res.status, errBody?.detail?.code ?? `HTTP_${res.status}`, errBody);
    }
    const blob = await res.blob();
    if (!this.isSameActiveSession(session) || controller.signal.aborted) {
      throw new SupportApiError('Session invalidated before download completion', 401, 'IDENTITY_CHANGED');
    }
    return blob;
  }

  // --- Operations Dashboard, Intelligence, Buckets, Search, Bulk Ops, Views, Downloads & SLA ---
  getDashboardSummary() {
    return this.request<Record<string, unknown>>('GET', '/api/v1/support/admin/dashboard/summary');
  }
  getDashboardIntelligence(partnerId?: string) {
    return this.request<DashboardIntelligenceDto>('GET', '/api/v1/support/admin/dashboard/intelligence', {
      query: partnerId ? { partner_id: partnerId } : undefined,
    });
  }
  getIssueBuckets(params: { dimension: string; secondary_dimension?: string; include_closed?: boolean }) {
    return this.request<IssueBucketsResponseDto>('GET', '/api/v1/support/admin/buckets', { query: params });
  }
  searchTickets(filters: TicketSearchFilters) {
    return this.request<TicketSearchResultDto>('POST', '/api/v1/support/admin/tickets/search', { body: filters });
  }
  executeBulkQueueOp(body: {
    operation: 'ASSIGN' | 'REASSIGN' | 'ESCALATE';
    items: Array<{ ticket_id: string; expected_row_version: number }>;
    queue_id?: string;
    agent_id?: string;
    target_level?: number;
    priority_override?: string;
    reason: string;
  }) {
    return this.request<{
      operation: string;
      total: number;
      succeeded: number;
      conflicts: number;
      failed: number;
      outcomes: Array<{ ticket_id: string; status: string; message: string; new_row_version?: number }>;
    }>('POST', '/api/v1/support/admin/tickets/bulk-operations', { body });
  }
  listSavedViews(scopeType?: 'TICKET_QUEUE' | 'REPORT') {
    return this.request<SavedViewDto[]>('GET', '/api/v1/support/admin/views', {
      query: scopeType ? { scope_type: scopeType } : undefined,
    });
  }
  createSavedView(body: {
    scope_type: 'TICKET_QUEUE' | 'REPORT';
    name: string;
    is_personal_default: boolean;
    filters: Record<string, unknown>;
    grouping?: Record<string, unknown>;
    columns?: string[];
  }) {
    return this.request<SavedViewDto>('POST', '/api/v1/support/admin/views', { body });
  }
  deleteSavedView(viewId: string) {
    return this.request<{ deleted: boolean; view_id: string }>(
      'DELETE',
      `/api/v1/support/admin/views/${encodeURIComponent(viewId)}`,
    );
  }
  createDataExport(body: {
    dataset: string;
    export_format: 'CSV' | 'XLSX' | 'PDF' | 'JSON';
    filters?: Record<string, unknown>;
    selected_ids?: string[];
    columns?: string[];
  }) {
    return this.request<DataExportJobDto>('POST', '/api/v1/support/admin/exports', { body });
  }
  listDataExports() {
    return this.request<DataExportJobDto[]>('GET', '/api/v1/support/admin/exports');
  }
  cancelDataExport(exportId: string) {
    return this.request<DataExportJobDto>(
      'POST',
      `/api/v1/support/admin/exports/${encodeURIComponent(exportId)}/cancel`,
      { body: {} },
    );
  }
  getExportDownloadUrl(exportId: string) {
    const base = this.adapter.apiBaseUrl.replace(/\/$/, '');
    return `${base}/api/v1/support/admin/exports/${encodeURIComponent(exportId)}/download`;
  }
  listSlaInstances(params?: { state?: string; ticket_id?: string }) {
    return this.request<SlaInstanceDto[]>('GET', '/api/v1/support/admin/sla/instances', { query: params });
  }
  listPendingApprovals() {
    return this.request<ResolutionActionDto[]>(
      'GET',
      '/api/v1/support/admin/approvals/pending',
    );
  }

  // --- Ticket Management (ADM-01..ADM-08) ---
  listTickets(params?: { status?: string; partner_id?: string; limit?: number; offset?: number }) {
    return this.request<AdminTicketDto[]>('GET', '/api/v1/support/admin/tickets', { query: params });
  }
  getTicket(ticketId: string) {
    return this.request<AdminTicketDto>('GET', `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}`);
  }
  getTicketMessages(ticketId: string) {
    return this.request<TicketMessageDto[]>(
      'GET',
      `/api/v1/support/tickets/${encodeURIComponent(ticketId)}/messages`,
    );
  }
  postTicketMessage(
    ticketId: string,
    body: { body: string; visibility: 'CUSTOMER_PUBLIC' | 'PUBLIC' | 'INTERNAL_ONLY' | 'PARTNER_SHARED'; partner_case_id?: string },
  ) {
    return this.request<TicketMessageDto>(
      'POST',
      `/api/v1/support/tickets/${encodeURIComponent(ticketId)}/messages`,
      { body },
    );
  }
  claimTicket(ticketId: string, expected_row_version: number) {
    return this.request<unknown>(
      'POST',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/claim`,
      { body: { expected_row_version } },
    );
  }
  assignTicket(
    ticketId: string,
    body: { queue_id?: string; agent_id?: string; expected_row_version: number; reason: string },
  ) {
    return this.request<unknown>(
      'POST',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/assign`,
      { body },
    );
  }
  transitionTicket(
    ticketId: string,
    body: { to_status: string; expected_row_version: number; reason?: string; resolution_code?: string },
  ) {
    return this.request<AdminTicketDto>(
      'POST',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/transition`,
      { body },
    );
  }
  getTicketSlas(ticketId: string) {
    return this.request<{
      ticket_id: string;
      instances: SlaInstanceDto[];
      events: Array<Record<string, unknown>>;
      config_alerts: Array<Record<string, unknown>>;
    }>('GET', `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/slas`);
  }
  getTicketAudit(ticketId: string) {
    return this.request<Array<Record<string, unknown>>>(
      'GET',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/audit`,
    );
  }
  getTicketConnectorContext(ticketId: string) {
    return this.request<Record<string, unknown>>(
      'GET',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/connector-context`,
    );
  }
  listTicketAttachments(ticketId: string) {
    return this.request<{ items: TicketAttachmentDto[] }>(
      'GET',
      `/api/v1/support/tickets/${encodeURIComponent(ticketId)}/attachments`,
    );
  }
  setAttachmentLegalHold(attachmentId: string, body: { legal_hold: boolean; reason: string }) {
    return this.request<TicketAttachmentDto>(
      'POST',
      `/api/v1/support/admin/attachments/${encodeURIComponent(attachmentId)}/legal-hold`,
      { body },
    );
  }
  getCustomerErasureHold(customerId: string) {
    return this.request<Record<string, unknown>>(
      'GET',
      `/api/v1/support/admin/customers/${encodeURIComponent(customerId)}/erasure-hold`,
    );
  }

  // --- Partners (PTR-01..PTR-04 & Admin Partner Views) ---
  getTicketPartnerCases(ticketId: string) {
    return this.request<PartnerCaseDto[]>(
      'GET',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/partner-cases`,
    );
  }
  listPartnerCases(partnerId: string) {
    return this.request<PartnerCaseDto[]>(
      'GET',
      `/api/v1/support/partners/${encodeURIComponent(partnerId)}/cases`,
    );
  }
  acknowledgePartnerCase(partnerId: string, caseId: string, expected_row_version: number) {
    return this.request<PartnerCaseDto>(
      'POST',
      `/api/v1/support/partners/${encodeURIComponent(partnerId)}/cases/${encodeURIComponent(caseId)}/acknowledge`,
      { body: { expected_row_version } },
    );
  }
  proposePartnerResolution(
    partnerId: string,
    caseId: string,
    body: { expected_row_version: number; proposed_action: string; reason: string },
  ) {
    return this.request<PartnerCaseDto>(
      'POST',
      `/api/v1/support/partners/${encodeURIComponent(partnerId)}/cases/${encodeURIComponent(caseId)}/propose-resolution`,
      { body },
    );
  }
  getPartnerProfile(partnerId: string) {
    return this.request<Record<string, unknown>>(
      'GET',
      `/api/v1/support/partners/${encodeURIComponent(partnerId)}/profile`,
    );
  }

  // --- Financial Resolution & Maker-Checker ---
  listTicketActions(ticketId: string) {
    return this.request<ResolutionActionDto[]>(
      'GET',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/actions`,
    );
  }
  proposeResolutionAction(
    ticketId: string,
    body: {
      action_type: string;
      command_key: string;
      reason: string;
      amount?: string;
      currency?: string;
      partner_id?: string;
      order_id?: string;
      payment_id?: string;
    },
  ) {
    return this.request<ResolutionActionDto>(
      'POST',
      `/api/v1/support/admin/tickets/${encodeURIComponent(ticketId)}/actions`,
      { body },
    );
  }
  approveAction(
    actionId: string,
    body: { decision: 'APPROVED' | 'REJECTED'; expected_row_version: number; expected_payload_hash: string; remarks?: string },
  ) {
    return this.request<{ action: ResolutionActionDto; approval: unknown }>(
      'POST',
      `/api/v1/support/admin/actions/${encodeURIComponent(actionId)}/approve`,
      { body },
    );
  }
  executeAction(actionId: string, expected_row_version: number) {
    return this.request<ResolutionActionDto>(
      'POST',
      `/api/v1/support/admin/actions/${encodeURIComponent(actionId)}/execute`,
      { body: { expected_row_version } },
    );
  }
  reconcileAction(actionId: string) {
    return this.request<ResolutionActionDto>(
      'POST',
      `/api/v1/support/admin/actions/${encodeURIComponent(actionId)}/reconcile`,
      { body: {} },
    );
  }
  recordPartnerRecovery(
    actionId: string,
    body: { expected_row_version: number; partner_recovery_state: string; notes?: string },
  ) {
    return this.request<ResolutionActionDto>(
      'POST',
      `/api/v1/support/admin/actions/${encodeURIComponent(actionId)}/partner-recovery`,
      { body },
    );
  }

  // --- Human Channels & Callback Administration (CS19-CS23 Admin) ---
  listCallbacks(
    status?: string,
    opts?: { legacyOnly?: boolean; ticketId?: string; assignedAgentId?: string },
  ) {
    return this.request<{ items: CallbackRequestDto[] }>('GET', '/api/v1/support/admin/callbacks', {
      query: {
        status,
        legacy_only: opts?.legacyOnly ? true : undefined,
        ticket_id: opts?.ticketId,
        assigned_agent_id: opts?.assignedAgentId,
      },
    });
  }
  searchCallbackQueue(params: {
    view?: string;
    status?: string;
    priority?: string;
    domain_category?: string;
    source_surface?: string;
    assigned_agent_id?: string;
    slot_code?: string;
    preferred_date?: string;
    q?: string;
    sort_by?: string;
    limit?: number;
    offset?: number;
  }) {
    return this.request<CallbackQueueResponseDto>('GET', '/api/v1/support/admin/callbacks/queue', {
      query: params,
    });
  }
  getCallbackDetail(callbackId: string) {
    return this.request<CallbackRequestDto>(
      'GET',
      `/api/v1/support/admin/callbacks/${encodeURIComponent(callbackId)}`,
    );
  }
  revealCallbackContact(callbackId: string, reason: string) {
    return this.request<{
      callback_id: string;
      contact_ref: string;
      contact_masked: string;
      phone_e164?: string | null;
      tel_uri?: string | null;
      manual_dial_only: boolean;
      automated_dialer_enabled: boolean;
      audited: boolean;
    }>('POST', `/api/v1/support/admin/callbacks/${encodeURIComponent(callbackId)}/contact-reveal`, {
      body: { reason },
    });
  }
  assignCallback(
    callbackId: string,
    body: {
      assigned_agent_id: string;
      assigned_queue_id?: string;
      assigned_team_id?: string;
      assignment_reason?: string;
      next_action?: string;
      scheduled_slot_id?: string;
      scheduled_window_start?: string;
      scheduled_window_end?: string;
      expected_row_version: number;
    },
  ) {
    return this.request<CallbackRequestDto>(
      'POST',
      `/api/v1/support/admin/callbacks/${encodeURIComponent(callbackId)}/assign`,
      { body },
    );
  }
  bulkAssignCallbacks(body: {
    items: Array<{ callback_id: string; expected_row_version: number }>;
    assigned_agent_id: string;
    assigned_queue_id?: string;
    assigned_team_id?: string;
    reason: string;
  }) {
    return this.request<{
      correlation_id: string;
      requested: number;
      succeeded: number;
      conflicts: number;
      failed: number;
      outcomes: Array<{ callback_id: string; status: string; new_row_version?: number; message?: string }>;
    }>('POST', '/api/v1/support/admin/callbacks/bulk-assign', { body });
  }
  linkCallbackTicket(
    callbackId: string,
    body: {
      mode: 'LINK_EXISTING' | 'CREATE_TICKET' | 'ESCALATE_SAFETY';
      ticket_id?: string;
      subject?: string;
      description?: string;
      domain_category?: string;
      priority?: string;
      expected_row_version: number;
    },
  ) {
    return this.request<{ callback: CallbackRequestDto; ticket: Record<string, unknown> }>(
      'POST',
      `/api/v1/support/admin/callbacks/${encodeURIComponent(callbackId)}/link-ticket`,
      { body },
    );
  }
  recordCallbackAttempt(
    callbackId: string,
    body: {
      outcome: string;
      expected_row_version: number;
      notes?: string;
      duration_seconds?: number;
      disposition?: string;
      next_action?: string;
      call_mode?: string;
      close_as_enquiry?: boolean;
      link_ticket_id?: string;
      create_follow_up_ticket?: boolean;
      follow_up_subject?: string;
      escalate_to_safety?: boolean;
      next_window_start?: string;
      next_window_end?: string;
      next_slot_id?: string;
    },
  ) {
    return this.request<CallbackRequestDto>(
      'POST',
      `/api/v1/support/admin/callbacks/${encodeURIComponent(callbackId)}/attempts`,
      { body },
    );
  }
  listHumanChannels() {
    return this.request<{ items: HumanChannelConfigDto[] }>('GET', '/api/v1/support/admin/human-channels');
  }
  updateHumanChannel(channelType: string, body: Record<string, unknown>) {
    return this.request<HumanChannelConfigDto>(
      'PUT',
      `/api/v1/support/admin/human-channels/${encodeURIComponent(channelType)}`,
      { body },
    );
  }

  // --- Configuration, Automation, DLQ & Conversational Admin ---
  listCategories() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/categories');
  }
  listQueues() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/queues');
  }
  listRoutingRules() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/routing-rules');
  }
  listCalendars() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/calendars');
  }
  listSlaPolicies() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/sla-policies');
  }
  listResolutionPolicies() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/resolution-policies');
  }
  listKbArticles() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/kb/articles');
  }
  listNotificationTemplates() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/notifications/templates');
  }
  listAutomationRules() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/automation/rules');
  }
  toggleAutomationKillSwitch(ruleId: string, enabled: boolean) {
    return this.request<Record<string, unknown>>(
      'POST',
      `/api/v1/support/admin/automation/rules/${encodeURIComponent(ruleId)}/kill-switch`,
      { body: { enabled } },
    );
  }
  listDlqJobs() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/automation/dlq');
  }
  replayDlqJob(dlqId: string) {
    return this.request<Record<string, unknown>>(
      'POST',
      `/api/v1/support/admin/automation/dlq/${encodeURIComponent(dlqId)}/replay`,
      { body: {} },
    );
  }
  listChatIntentRules() {
    return this.request<{ items: Array<Record<string, unknown>> }>('GET', '/api/v1/support/admin/chat/intent-rules');
  }
  listChatFlows() {
    return this.request<{ items: Array<Record<string, unknown>> }>('GET', '/api/v1/support/admin/chat/flows');
  }
  simulateChat(body: { utterance: string; entity_type?: string; entity_id?: string }) {
    return this.request<Record<string, unknown>>('POST', '/api/v1/support/admin/chat/simulate', { body });
  }
  listGlobalAudit() {
    return this.request<Array<Record<string, unknown>>>('GET', '/api/v1/support/admin/audit');
  }

  // --- Reports (All 15 Default Operational, Brand, Safety, Finance & CSAT Reports) ---
  getReportSummary(
    report:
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
      | 'notifications'
      | 'automation',
    range?: { from_utc?: string; to_utc?: string; timezone_name?: string; group_by?: string },
  ) {
    const now = new Date();
    const from = range?.from_utc ?? new Date(now.getTime() - 30 * 24 * 60 * 60 * 1000).toISOString();
    const to = range?.to_utc ?? now.toISOString();
    return this.request<Record<string, unknown>>('GET', `/api/v1/support/admin/reports/${report}`, {
      query: {
        from_utc: from,
        to_utc: to,
        timezone_name: range?.timezone_name ?? 'UTC',
        ...(range?.group_by ? { group_by: range.group_by } : {}),
      },
    });
  }
}
