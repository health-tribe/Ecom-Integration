export type SupportRole =
  | 'CUSTOMER_CARE'
  | 'SUPPORT_SUPERVISOR'
  | 'OPERATIONS_ADMIN'
  | 'FINANCE_ADMIN'
  | 'COMPLIANCE_OFFICER'
  | 'TECHNICAL_ADMIN'
  | 'SUPER_ADMIN'
  | 'PARTNER_AGENT'
  | 'PARTNER_ADMIN';

export type SupportPrincipalType = 'ADMIN' | 'PARTNER';

export interface SupportActor {
  id: string;
  displayName?: string;
  role: SupportRole;
  principalType: SupportPrincipalType;
  partnerIds?: string[];
  teamScopes?: string[];
}

export type AdminCapability =
  | 'DASHBOARD_VIEW'
  | 'TICKETS_READ'
  | 'TICKETS_WRITE'
  | 'TICKETS_ASSIGN'
  | 'TICKETS_INTERNAL_NOTES'
  | 'PARTNERS_MANAGE'
  | 'FINANCE_PROPOSE'
  | 'FINANCE_APPROVE'
  | 'FINANCE_EXECUTE'
  | 'FINANCE_RECONCILE'
  | 'FINANCE_EXPOSURE_REPORT'
  | 'CALLBACKS_VIEW'
  | 'CALLBACKS_MANAGE'
  | 'CALLBACKS_ASSIGN'
  | 'CHANNELS_CONFIGURE'
  | 'COMPLIANCE_LEGAL_HOLD'
  | 'COMPLIANCE_ERASURE_CHECK'
  | 'CONFIG_MANAGE'
  | 'AUTOMATION_KILL_SWITCH'
  | 'DLQ_REPLAY'
  | 'CONVERSATIONAL_CONFIG'
  | 'REPORTS_OPS_VIEW'
  | 'REPORTS_PARTNERS_VIEW'
  | 'REPORTS_SKU_VIEW'
  | 'REPORTS_AUTOMATION_VIEW';

export const ROLE_CAPABILITIES: Record<SupportRole, readonly AdminCapability[]> = {
  CUSTOMER_CARE: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_WRITE',
    'TICKETS_ASSIGN',
    'TICKETS_INTERNAL_NOTES',
    'CALLBACKS_VIEW',
    'CALLBACKS_MANAGE',
    'FINANCE_PROPOSE',
  ],
  SUPPORT_SUPERVISOR: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_WRITE',
    'TICKETS_ASSIGN',
    'TICKETS_INTERNAL_NOTES',
    'PARTNERS_MANAGE',
    'FINANCE_PROPOSE',
    'FINANCE_APPROVE',
    'CALLBACKS_VIEW',
    'CALLBACKS_MANAGE',
    'CALLBACKS_ASSIGN',
    'CONFIG_MANAGE',
    'CONVERSATIONAL_CONFIG',
    'REPORTS_OPS_VIEW',
    'REPORTS_PARTNERS_VIEW',
  ],
  OPERATIONS_ADMIN: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_WRITE',
    'TICKETS_ASSIGN',
    'TICKETS_INTERNAL_NOTES',
    'PARTNERS_MANAGE',
    'FINANCE_PROPOSE',
    'FINANCE_EXECUTE',
    'FINANCE_RECONCILE',
    'CALLBACKS_VIEW',
    'CALLBACKS_MANAGE',
    'CALLBACKS_ASSIGN',
    'CHANNELS_CONFIGURE',
    'CONFIG_MANAGE',
    'AUTOMATION_KILL_SWITCH',
    'REPORTS_OPS_VIEW',
    'REPORTS_PARTNERS_VIEW',
    'REPORTS_SKU_VIEW',
    'REPORTS_AUTOMATION_VIEW',
  ],
  FINANCE_ADMIN: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_INTERNAL_NOTES',
    'FINANCE_PROPOSE',
    'FINANCE_APPROVE',
    'FINANCE_EXECUTE',
    'FINANCE_RECONCILE',
    'FINANCE_EXPOSURE_REPORT',
    'REPORTS_OPS_VIEW',
    'REPORTS_PARTNERS_VIEW',
  ],
  COMPLIANCE_OFFICER: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_WRITE',
    'TICKETS_INTERNAL_NOTES',
    'COMPLIANCE_LEGAL_HOLD',
    'COMPLIANCE_ERASURE_CHECK',
    'CALLBACKS_VIEW',
    'REPORTS_OPS_VIEW',
    'REPORTS_SKU_VIEW',
  ],
  TECHNICAL_ADMIN: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_INTERNAL_NOTES',
    'CONFIG_MANAGE',
    'AUTOMATION_KILL_SWITCH',
    'DLQ_REPLAY',
    'CONVERSATIONAL_CONFIG',
    'REPORTS_OPS_VIEW',
    'REPORTS_AUTOMATION_VIEW',
  ],
  SUPER_ADMIN: [
    'DASHBOARD_VIEW',
    'TICKETS_READ',
    'TICKETS_WRITE',
    'TICKETS_ASSIGN',
    'TICKETS_INTERNAL_NOTES',
    'PARTNERS_MANAGE',
    'FINANCE_PROPOSE',
    'FINANCE_APPROVE',
    'FINANCE_EXECUTE',
    'FINANCE_RECONCILE',
    'FINANCE_EXPOSURE_REPORT',
    'CALLBACKS_VIEW',
    'CALLBACKS_MANAGE',
    'CALLBACKS_ASSIGN',
    'CHANNELS_CONFIGURE',
    'COMPLIANCE_LEGAL_HOLD',
    'COMPLIANCE_ERASURE_CHECK',
    'CONFIG_MANAGE',
    'AUTOMATION_KILL_SWITCH',
    'DLQ_REPLAY',
    'CONVERSATIONAL_CONFIG',
    'REPORTS_OPS_VIEW',
    'REPORTS_PARTNERS_VIEW',
    'REPORTS_SKU_VIEW',
    'REPORTS_AUTOMATION_VIEW',
  ],
  PARTNER_AGENT: ['PARTNERS_MANAGE'],
  PARTNER_ADMIN: ['PARTNERS_MANAGE'],
};

export function hasCapability(actor: SupportActor | null, cap: AdminCapability): boolean {
  if (!actor) return false;
  return ROLE_CAPABILITIES[actor.role]?.includes(cap) ?? false;
}

export interface TicketEntityLinkDto {
  entity_type: string;
  entity_id: string;
  partner_id?: string | null;
  line_id?: string | null;
  brand_id?: string | null;
  brand_name?: string | null;
  product_id?: string | null;
  product_name?: string | null;
  sku_id?: string | null;
  batch_number?: string | null;
  fulfilment_provider?: string | null;
  shipment_id?: string | null;
}

export interface DashboardIntelligenceDto {
  total_distinct_open_tickets: number;
  total_sla_clocks: number;
  indicators: {
    p0_safety: number;
    sla_breached: number;
    sla_approaching_breach: number;
    payment_disputes_and_refunds: number;
    concentrated_brand_complaints: number;
    repeated_sku_issues: number;
    unassigned_tickets: number;
    pending_partner_responses: number;
    pending_callbacks: number;
    unassigned_callbacks?: number;
    due_today_callbacks?: number;
    overdue_callbacks?: number;
    p0_safety_callbacks?: number;
    follow_up_callbacks?: number;
    exhausted_callbacks?: number;
    financial_approvals_and_uncertain: number;
  };
  callback_operations_summary?: {
    open_callbacks: number;
    unassigned_callbacks: number;
    due_today_callbacks: number;
    overdue_callbacks: number;
    p0_safety_callbacks: number;
    follow_up_callbacks: number;
    exhausted_callbacks: number;
    completed_callbacks: number;
    slot_workload: Array<{ slot_id?: string | null; slot_code: string; booked_count: number }>;
    executive_workload: Array<{
      agent_id?: string | null;
      open_count: number;
      overdue_count: number;
      completed_count: number;
      attempts_total: number;
    }>;
  };
  priority_buckets: Array<{
    bucket_id: string;
    bucket_type: string;
    bucket_name: string;
    distinct_open_ticket_count: number;
    p0_p1_count: number;
    sla_clock_count: number;
    breached_count: number;
    at_risk_count: number;
    oldest_outstanding_at?: string | null;
    earliest_sla_deadline?: string | null;
    prioritization_reason: string;
    assigned_queue_or_owner: string;
    filter_preset: TicketSearchFilters;
  }>;
}

export interface TicketSearchFilters {
  q?: string;
  brands?: string[];
  products?: string[];
  skus?: string[];
  batches?: string[];
  domains?: string[];
  category_ids?: string[];
  subcategory_ids?: string[];
  partner_ids?: string[];
  fulfilment_providers?: string[];
  order_ids?: string[];
  shipment_ids?: string[];
  payment_states?: string[];
  priorities?: string[];
  statuses?: string[];
  sla_states?: string[];
  sla_timers?: string[];
  agent_ids?: string[];
  queue_ids?: string[];
  assignment_states?: string[];
  channels?: string[];
  callback_states?: string[];
  ageing_buckets?: string[];
  resolution_codes?: string[];
  unattributed_brand_only?: boolean;
  created_from?: string;
  created_to?: string;
  updated_from?: string;
  updated_to?: string;
  resolved_from?: string;
  resolved_to?: string;
  sla_due_from?: string;
  sla_due_to?: string;
  sort_by?: string;
  sort_dir?: string;
  limit?: number;
  offset?: number;
}

export interface TicketSearchResultDto {
  total_distinct_tickets: number;
  sla_clock_count: number;
  breached_sla_clocks: number;
  at_risk_sla_clocks: number;
  limit: number;
  offset: number;
  items: Array<
    AdminTicketDto & {
      brands?: Array<{ brand_id: string; brand_name: string }>;
      brand_status?: string;
      skus?: string[];
      partner_ids?: string[];
      sla_states?: string[];
    }
  >;
}

export interface IssueBucketsResponseDto {
  dimension: string;
  secondary_dimension?: string | null;
  total_distinct_tickets: number;
  sum_bucket_memberships: number;
  total_sla_clocks: number;
  buckets: Array<{
    bucket_key: string;
    primary_key: string;
    secondary_key?: string | null;
    bucket_name: string;
    distinct_ticket_count: number;
    p0_count: number;
    p0_p1_count: number;
    sla_clock_count: number;
    breached_count: number;
    at_risk_count: number;
    oldest_created_at?: string | null;
    earliest_sla_deadline?: string | null;
    ticket_ids: string[];
  }>;
}

export interface SavedViewDto {
  id: string;
  owner_actor_id: string;
  scope_type: 'TICKET_QUEUE' | 'REPORT';
  name: string;
  is_personal_default: boolean;
  filters: Record<string, unknown>;
  grouping: Record<string, unknown>;
  columns: string[];
  created_at: string;
  updated_at: string;
}

export interface DataExportJobDto {
  id: string;
  requested_by: string;
  actor_role: string;
  partner_scope: string[];
  dataset: string;
  export_format: 'CSV' | 'XLSX' | 'PDF' | 'JSON';
  status: 'PROCESSING' | 'READY' | 'FAILED' | 'EXPIRED' | 'CANCELLED';
  row_count: number;
  content_sha256?: string | null;
  mime_type?: string | null;
  expires_at: string;
  error_message?: string | null;
  created_at: string;
  updated_at: string;
}

export interface AdminTicketDto {
  id: string;
  ticket_number: string;
  customer_id: string;
  intake_verified: boolean;
  category_id: string;
  subcategory_id?: string | null;
  domain_category: string;
  subject: string;
  description: string;
  source_channel: string;
  status: string;
  priority: string;
  severity: string;
  assigned_queue_id?: string | null;
  assigned_agent_id?: string | null;
  policy_version_id: string;
  row_version: number;
  created_at: string;
  updated_at: string;
  resolved_at?: string | null;
  closed_at?: string | null;
  entity_links: TicketEntityLinkDto[];
  related_callbacks?: Array<{
    id: string;
    callback_number: string;
    status: string;
    priority: string;
    is_safety_urgent?: boolean;
    attempt_count: number;
    last_attempt_outcome?: string | null;
    assigned_agent_id?: string | null;
    is_overdue?: boolean;
    next_action?: string | null;
    sla_due_at?: string | null;
  }>;
}

export interface TicketMessageDto {
  id: string;
  ticket_id: string;
  sender_type: string;
  sender_id: string;
  visibility: 'CUSTOMER_PUBLIC' | 'PUBLIC' | 'INTERNAL_ONLY' | 'PARTNER_SHARED';
  body: string;
  partner_case_id?: string | null;
  created_at: string;
}

export interface TicketAttachmentDto {
  id: string;
  ticket_id: string;
  partner_id?: string | null;
  filename: string;
  mime_type: string;
  size_bytes: number;
  sha256: string;
  scan_status: 'QUARANTINED' | 'CLEAN' | 'INFECTED' | 'FAILED';
  visibility: string;
  legal_hold: boolean;
  created_at: string;
}

export interface PartnerCaseDto {
  id: string;
  ticket_id: string;
  partner_id: string;
  scope_key: string;
  status: string;
  proposed_action?: string | null;
  resolution_notes?: string | null;
  row_version: number;
  created_at: string;
  updated_at: string;
}

export interface SlaInstanceDto {
  id: string;
  ticket_id: string;
  partner_case_id?: string | null;
  timer_type: string;
  state: string;
  policy_id: string;
  due_at?: string | null;
  warn_at?: string | null;
  breached_at?: string | null;
  generation: number;
  row_version: number;
}

export interface ResolutionActionDto {
  id: string;
  ticket_id: string;
  action_type: string;
  command_key: string;
  payload_hash: string;
  amount?: string | null;
  currency: string;
  partner_id?: string | null;
  proposed_by: string;
  approval_state: string;
  execution_state: string;
  financial_state: string;
  partner_recovery_state: string;
  external_ref?: string | null;
  row_version: number;
  created_at: string;
}

export interface CallbackWindowConfigDto {
  code: string;
  label?: string;
  start: string;
  end: string;
  capacity?: number | null;
}

export interface CallbackRequestDto {
  id: string;
  callback_number: string;
  customer_id: string;
  contact_ref: string;
  contact_masked: string;
  status: string;
  ticket_id?: string | null;
  chat_session_id?: string | null;
  domain_category: string;
  priority: string;
  is_safety_urgent: boolean;
  preferred_window_start?: string | null;
  preferred_window_end?: string | null;
  preferred_slot_id?: string | null;
  preferred_slot_code?: string | null;
  scheduled_slot_id?: string | null;
  scheduled_slot_code?: string | null;
  preferred_window_is_advisory: boolean;
  confirmed_appointment_guaranteed?: boolean;
  legacy_out_of_hours?: boolean;
  reschedule_recommended?: boolean;
  legacy_reason?: string | null;
  customer_timezone: string;
  issue_summary?: string | null;
  explicit_consent_confirmed: boolean;
  assigned_queue_id?: string | null;
  assigned_team_id?: string | null;
  assigned_agent_id?: string | null;
  assignment_reason?: string | null;
  attempt_count: number;
  last_attempt_outcome?: string | null;
  last_call_mode?: string | null;
  last_duration_seconds?: number | null;
  last_disposition?: string | null;
  source_surface?: string | null;
  next_action?: string | null;
  is_overdue?: boolean;
  is_due_today?: boolean;
  sla_remaining_seconds?: number | null;
  enquiry_closed_without_ticket?: boolean;
  sla_due_at?: string | null;
  row_version: number;
  created_at: string;
  updated_at: string;
  completed_at?: string | null;
  cancelled_at?: string | null;
  cancel_reason?: string | null;
  linked_ticket?: {
    id: string;
    ticket_number: string;
    status: string;
    priority: string;
    domain_category: string;
    subject: string;
    assigned_queue_id?: string | null;
    assigned_agent_id?: string | null;
  } | null;
  history?: Array<{
    id: string;
    event_type: string;
    actor_id?: string | null;
    actor_role: string;
    from_status?: string | null;
    to_status?: string | null;
    attempt_number?: number | null;
    attempt_outcome?: string | null;
    duration_seconds?: number | null;
    disposition?: string | null;
    next_action?: string | null;
    call_mode?: string | null;
    linked_ticket_id?: string | null;
    notes_sanitized?: string | null;
    occurred_at: string;
  }>;
}

export interface CallbackQueueResponseDto {
  items: CallbackRequestDto[];
  total: number;
  limit: number;
  offset: number;
  kpis: Record<string, number>;
  executive_workload: Array<{
    agent_id?: string | null;
    label: string;
    open_count: number;
    overdue_count: number;
    completed_count: number;
    attempts_total: number;
  }>;
  slot_workload: Array<{
    slot_id?: string | null;
    slot_code: string;
    date_local: string;
    booked_count: number;
    safety_urgent_count: number;
  }>;
  computed_at: string;
}

export interface HumanChannelConfigDto {
  channel_type: 'CALLBACK_REQUEST' | 'LIVE_AGENT_CHAT';
  enabled: boolean;
  operating_timezone: string;
  operating_hours: Record<string, Array<[string, string]>>;
  holidays: string[];
  callback_windows?: CallbackWindowConfigDto[];
  sla_target_seconds: number;
  max_attempts: number;
  row_version: number;
  updated_by?: string | null;
  updated_at?: string | null;
}
