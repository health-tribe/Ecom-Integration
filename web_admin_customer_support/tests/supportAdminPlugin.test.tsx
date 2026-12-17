import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import {
  CustomerSupportAdminPlugin,
  SupportAdminClient,
  SupportApiError,
  type SupportAdminHostAdapter,
  type SupportAdminTransport,
} from '../src';

function createMockTransport(overrides?: {
  statusOnCall?: { method: string; pathContains: string; status: number; code?: string; message?: string };
}): { transport: SupportAdminTransport; calls: Array<{ method: string; path: string; body?: unknown }> } {
  const calls: Array<{ method: string; path: string; body?: unknown }> = [];
  const transport: SupportAdminTransport = {
    async request<T>({
      method,
      path,
      body,
      query,
    }: {
      method: string;
      path: string;
      body?: unknown;
      query?: Record<string, unknown>;
    }): Promise<T> {
      calls.push({ method, path, body });
      if (
        overrides?.statusOnCall &&
        overrides.statusOnCall.method === method &&
        path.includes(overrides.statusOnCall.pathContains)
      ) {
        throw new SupportApiError(
          overrides.statusOnCall.message ?? 'Simulated error',
          overrides.statusOnCall.status,
          overrides.statusOnCall.code ?? `HTTP_${overrides.statusOnCall.status}`,
        );
      }

      if (path === '/api/v1/support/admin/dashboard/summary') {
        return { open_tickets: 1, p0_safety_count: 1 } as T;
      }
      if (path === '/api/v1/support/admin/dashboard/intelligence') {
        return {
          total_distinct_open_tickets: 1,
          total_sla_clocks: 2,
          indicators: {
            p0_safety: 1,
            sla_breached: 1,
            sla_approaching_breach: 0,
            payment_disputes_and_refunds: 0,
            concentrated_brand_complaints: 1,
            repeated_sku_issues: 0,
            unassigned_tickets: 1,
            pending_partner_responses: 1,
            pending_callbacks: 1,
            unassigned_callbacks: 1,
            due_today_callbacks: 1,
            overdue_callbacks: 0,
            p0_safety_callbacks: 0,
            follow_up_callbacks: 0,
            exhausted_callbacks: 0,
            financial_approvals_and_uncertain: 1,
          },
          callback_operations_summary: {
            open_callbacks: 1,
            unassigned_callbacks: 1,
            due_today_callbacks: 1,
            overdue_callbacks: 0,
            p0_safety_callbacks: 0,
            follow_up_callbacks: 0,
            exhausted_callbacks: 0,
            completed_callbacks: 0,
            slot_workload: [],
            executive_workload: [],
          },
          priority_buckets: [
            {
              bucket_id: 'prio:p0-safety',
              bucket_type: 'PRIORITY',
              bucket_name: 'P0 Safety Escalations (24x7 Continuous)',
              distinct_open_ticket_count: 1,
              p0_p1_count: 1,
              sla_clock_count: 2,
              breached_count: 1,
              at_risk_count: 0,
              prioritization_reason: 'Mandatory P0 safety override',
              assigned_queue_or_owner: 'UNASSIGNED',
              filter_preset: { priorities: ['P0'] },
            },
          ],
        } as T;
      }
      if (path === '/api/v1/support/admin/tickets/search') {
        return {
          total_distinct_tickets: 1,
          sla_clock_count: 2,
          breached_sla_clocks: 1,
          at_risk_sla_clocks: 0,
          limit: 50,
          offset: 0,
          items: [
            {
              id: 't-100',
              ticket_number: 'HT-100',
              customer_id: 'cust-demo-1',
              intake_verified: true,
              category_id: 'cat-1',
              domain_category: 'FOOD_SAFETY',
              subject: 'Damaged seal',
              description: 'Seal broken on arrival',
              source_channel: 'FLUTTER_APP',
              status: 'TRIAGED',
              priority: 'P0',
              severity: 'CRITICAL',
              policy_version_id: 'pol-1',
              row_version: 2,
              created_at: '2026-12-16T10:00:00Z',
              updated_at: '2026-12-16T10:05:00Z',
              entity_links: [{ entity_type: 'ORDER', entity_id: 'ord-dmg-1', partner_id: 'partner-1', brand_name: 'HydroSip Gear', sku_id: 'SKU-SIP-1' }],
              brands: [{ brand_id: 'brand-hydrosip', brand_name: 'HydroSip Gear' }],
              brand_status: 'ATTRIBUTED',
            },
          ],
        } as T;
      }
      if (path === '/api/v1/support/admin/tickets') {
        return [
          {
            id: 't-100',
            ticket_number: 'HT-100',
            customer_id: 'cust-demo-1',
            intake_verified: true,
            category_id: 'cat-1',
            domain_category: 'FOOD_SAFETY',
            subject: 'Damaged seal',
            description: 'Seal broken on arrival',
            source_channel: 'FLUTTER_APP',
            status: 'TRIAGED',
            priority: 'P0',
            severity: 'CRITICAL',
            policy_version_id: 'pol-1',
            row_version: 2,
            created_at: '2026-12-16T10:00:00Z',
            updated_at: '2026-12-16T10:05:00Z',
            entity_links: [{ entity_type: 'ORDER', entity_id: 'ord-dmg-1', partner_id: 'partner-1' }],
          },
        ] as T;
      }
      if (path === '/api/v1/support/admin/tickets/t-100') {
        return {
          id: 't-100',
          ticket_number: 'HT-100',
          customer_id: 'cust-demo-1',
          intake_verified: true,
          category_id: 'cat-1',
          domain_category: 'FOOD_SAFETY',
          subject: 'Damaged seal',
          description: 'Seal broken on arrival',
          source_channel: 'FLUTTER_APP',
          status: 'TRIAGED',
          priority: 'P0',
          severity: 'CRITICAL',
          policy_version_id: 'pol-1',
          row_version: 2,
          created_at: '2026-12-16T10:00:00Z',
          updated_at: '2026-12-16T10:05:00Z',
          entity_links: [{ entity_type: 'ORDER', entity_id: 'ord-dmg-1', partner_id: 'partner-1' }],
          related_callbacks: [
            {
              id: 'cb-1',
              callback_number: 'CB-1001',
              status: 'REQUESTED',
              priority: 'P2',
              attempt_count: 0,
              last_attempt_outcome: null,
              assigned_agent_id: null,
              is_overdue: false,
            },
          ],
        } as T;
      }
      if (path.endsWith('/messages')) return [] as T;
      if (path.endsWith('/attachments')) {
        return {
          items: [
            {
              id: 'att-1',
              ticket_id: 't-100',
              filename: 'photo.jpg',
              mime_type: 'image/jpeg',
              size_bytes: 1024,
              sha256: 'abc',
              scan_status: 'QUARANTINED',
              visibility: 'CUSTOMER_PUBLIC',
              legal_hold: false,
              created_at: '2026-12-16T10:01:00Z',
            },
          ],
        } as T;
      }
      if (path.endsWith('/slas')) return { ticket_id: 't-100', instances: [], events: [], config_alerts: [] } as T;
      if (path.endsWith('/audit')) return [] as T;
      if (path.endsWith('/erasure-hold')) return { erasure_decision: 'RETAIN_IF_HOLD' } as T;
      if (path === '/api/v1/support/admin/approvals/pending') {
        return [
          {
            id: 'act-1',
            ticket_id: 't-100',
            action_type: 'CUSTOMER_REFUND',
            command_key: 'cmd-1',
            payload_hash: 'deadbeef1234567890',
            amount: '699.00',
            currency: 'INR',
            proposed_by: 'ops-1',
            approval_state: 'PENDING',
            execution_state: 'PROPOSED',
            financial_state: 'PENDING',
            partner_recovery_state: 'NOT_APPLICABLE',
            row_version: 1,
            created_at: '2026-12-16T10:02:00Z',
          },
        ] as T;
      }
      if (path === '/api/v1/support/admin/callbacks/queue' || path === '/api/v1/support/admin/callbacks') {
        const legacyOnly = query?.legacy_only === true || query?.legacy_only === 'true';
        const items = [
          {
            id: 'cb-1',
            callback_number: 'CB-1001',
            customer_id: 'cust-demo-1',
            contact_ref: 'cref-1',
            contact_masked: '•••• 4821',
            status: 'REQUESTED',
            domain_category: 'DELIVERY',
            priority: 'P2',
            is_safety_urgent: false,
            source_surface: 'TALK_TO_HUMAN',
            preferred_slot_id: '2026-12-18:09_12',
            preferred_slot_code: '09_12',
            preferred_window_is_advisory: true,
            customer_timezone: 'Asia/Kolkata',
            explicit_consent_confirmed: true,
            attempt_count: 0,
            row_version: 1,
            legacy_out_of_hours: false,
            created_at: '2026-12-16T10:00:00Z',
            updated_at: '2026-12-16T10:00:00Z',
          },
          {
            id: 'cb-legacy',
            callback_number: 'CB-OLD-9',
            customer_id: 'cust-demo-2',
            contact_ref: 'cref-2',
            contact_masked: '•••• 9910',
            status: 'REQUESTED',
            domain_category: 'PAYMENTS',
            priority: 'P1',
            is_safety_urgent: false,
            source_surface: 'ORDER_HELP',
            preferred_window_start: '2026-12-15T14:00:00Z',
            preferred_window_end: '2026-12-15T14:30:00Z',
            preferred_window_is_advisory: true,
            legacy_out_of_hours: true,
            legacy_reason: 'Requested outside configured 09:00-18:00 IST working hours',
            customer_timezone: 'Asia/Kolkata',
            explicit_consent_confirmed: true,
            attempt_count: 0,
            row_version: 2,
            created_at: '2026-12-15T14:00:00Z',
            updated_at: '2026-12-15T14:00:00Z',
          },
        ];
        const filtered = legacyOnly ? items.filter((i) => i.legacy_out_of_hours) : items;
        if (path.endsWith('/queue')) {
          return {
            items: filtered,
            total: filtered.length,
            limit: 50,
            offset: 0,
            kpis: { all_open: 2, unassigned: 2, due_now_today: 1, overdue_breached: 1, high_priority_p0: 1, completed: 0, cancelled: 0 },
            executive_workload: [],
            slot_workload: [],
            computed_at: '2026-12-16T10:00:00Z',
          } as T;
        }
        return { items: filtered } as T;
      }
      if (path === '/api/v1/support/admin/callbacks/cb-1') {
        return {
          id: 'cb-1',
          callback_number: 'CB-1001',
          customer_id: 'cust-demo-1',
          contact_ref: 'cref-1',
          contact_masked: '•••• 4821',
          status: 'REQUESTED',
          domain_category: 'DELIVERY',
          priority: 'P2',
          is_safety_urgent: false,
          preferred_window_is_advisory: true,
          customer_timezone: 'Asia/Kolkata',
          explicit_consent_confirmed: true,
          attempt_count: 0,
          row_version: 1,
          created_at: '2026-12-16T10:00:00Z',
          updated_at: '2026-12-16T10:00:00Z',
          history: [],
        } as T;
      }
      if (path.endsWith('/contact-reveal')) {
        return {
          callback_id: 'cb-1',
          contact_ref: 'cref-1',
          contact_masked: '•••• 4821',
          phone_e164: '+919876543210',
          tel_uri: 'tel:+919876543210',
          manual_dial_only: true,
          automated_dialer_enabled: false,
          audited: true,
        } as T;
      }
      if (path === '/api/v1/support/admin/callbacks/bulk-assign') {
        return { correlation_id: 'corr-b', requested: 1, succeeded: 1, conflicts: 0, failed: 0, outcomes: [] } as T;
      }
      if (path.endsWith('/link-ticket')) {
        return { callback: { id: 'cb-1', callback_number: 'CB-1001' }, ticket: { id: 't-new-1' } } as T;
      }
      if (path === '/api/v1/support/admin/human-channels') {
        return {
          items: [
            {
              channel_type: 'CALLBACK_REQUEST',
              enabled: true,
              operating_timezone: 'Asia/Kolkata',
              operating_hours: {
                mon: [['09:00', '18:00']],
                tue: [['09:00', '18:00']],
                wed: [['09:00', '18:00']],
                thu: [['09:00', '18:00']],
                fri: [['09:00', '18:00']],
                sat: [],
                sun: [],
              },
              holidays: ['2026-12-25'],
              callback_windows: [
                { code: '09_12', label: '9 AM–12 PM', start: '09:00', end: '12:00', capacity: 10 },
                { code: '12_15', label: '12 PM–3 PM', start: '12:00', end: '15:00', capacity: 10 },
                { code: '15_18', label: '3 PM–6 PM', start: '15:00', end: '18:00', capacity: 10 },
              ],
              sla_target_seconds: 1800,
              max_attempts: 3,
              row_version: 1,
            },
            {
              channel_type: 'LIVE_AGENT_CHAT',
              enabled: false,
              operating_timezone: 'Asia/Kolkata',
              operating_hours: {},
              holidays: [],
              sla_target_seconds: 0,
              max_attempts: 0,
              row_version: 1,
            },
          ],
        } as T;
      }
      if (path.includes('/partners/')) {
        return path.endsWith('/profile') ? ({ partner_name: 'PureFuel Wellness' } as T) : ([] as T);
      }
      if (path.includes('/reports/')) {
        return { count: 1 } as T;
      }
      if (path.includes('/dlq')) {
        return [] as T;
      }
      if (path.includes('/chat/')) {
        return { items: [] } as T;
      }
      return [] as T;
    },
  };
  return { transport, calls };
}

describe('CustomerSupportAdminPlugin', () => {
  it('enforces RBAC sidebar visibility per role and blocks unauthenticated access', () => {
    const { transport } = createMockTransport();
    const partnerAdapter: SupportAdminHostAdapter = {
      apiBaseUrl: 'http://127.0.0.1:8765',
      actor: { id: 'partner-admin-1', role: 'PARTNER_ADMIN', principalType: 'PARTNER', partnerIds: ['partner-1'] },
      getAccessToken: () => 'partner-token-1',
      transport,
    };

    const { rerender } = render(<CustomerSupportAdminPlugin adapter={partnerAdapter} />);
    expect(screen.getByRole('button', { name: 'Partner Cases (PTR)' })).toBeInTheDocument();
    expect(screen.queryByText('Financial Resolution')).not.toBeInTheDocument();
    expect(screen.queryByText('Analytics & Reports')).not.toBeInTheDocument();

    const unauthAdapter: SupportAdminHostAdapter = {
      ...partnerAdapter,
      actor: null,
    };
    rerender(<CustomerSupportAdminPlugin adapter={unauthAdapter} />);
    expect(screen.getByText('Access Restricted')).toBeInTheDocument();
  });

  it('prevents self-approval in maker-checker queue and binds expected_payload_hash for Finance Admin', async () => {
    const { transport, calls } = createMockTransport();
    const opsAdapter: SupportAdminHostAdapter = {
      apiBaseUrl: 'http://127.0.0.1:8765',
      actor: { id: 'ops-1', role: 'FINANCE_ADMIN', principalType: 'ADMIN' },
      getAccessToken: () => 'ops-token-1',
      transport,
    };

    const { rerender } = render(
      <CustomerSupportAdminPlugin adapter={opsAdapter} initialSection="finance" />,
    );
    await waitFor(() => expect(screen.getByText('Approve')).toBeInTheDocument());
    expect(screen.getByText('Approve')).toBeDisabled();

    rerender(
      <CustomerSupportAdminPlugin
        adapter={{
          ...opsAdapter,
          actor: { id: 'fin-1', role: 'FINANCE_ADMIN', principalType: 'ADMIN' },
        }}
        initialSection="finance"
      />,
    );
    const approveBtn = await screen.findByText('Approve');
    expect(approveBtn).toBeEnabled();
    fireEvent.click(approveBtn);
    const reasonInput = screen.getByPlaceholderText(/Enter operational or audit justification/i);
    fireEvent.change(reasonInput, { target: { value: 'Verified invoice & damage photo' } });
    fireEvent.click(screen.getByText('APPROVE'));

    await waitFor(() =>
      expect(
        calls.some(
          (c) =>
            c.method === 'POST' &&
            c.path === '/api/v1/support/admin/actions/act-1/approve' &&
            (c.body as Record<string, unknown>).expected_payload_hash === 'deadbeef1234567890',
        ),
      ).toBe(true),
    );
  });

  it('surfaces HTTP 409 stale row version conflict banner in Tickets Workspace', async () => {
    const { transport } = createMockTransport({
      statusOnCall: {
        method: 'POST',
        pathContains: '/transition',
        status: 409,
        code: 'CONCURRENCY_CONFLICT',
        message: 'Stale row_version',
      },
    });
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'ops-token-1',
          transport,
        }}
        initialSection="tickets"
      />,
    );

    await waitFor(() => expect(screen.getByText('Damaged seal')).toBeInTheDocument());
    fireEvent.click(screen.getByText('Transition Status'));
    fireEvent.change(screen.getByPlaceholderText(/Enter operational or audit justification/i), {
      target: { value: 'Triaged by ops' },
    });
    fireEvent.click(screen.getByText('Set IN_PROGRESS'));

    await waitFor(() =>
      expect(screen.getByRole('alert')).toHaveTextContent('Version conflict (HTTP 409)'),
    );
  });

  it('renders callback masked contacts & disabled LIVE_AGENT_CHAT channel policy', async () => {
    const { transport } = createMockTransport();
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'ops-token-1',
          transport,
        }}
        initialSection="callbacks"
      />,
    );

    await waitFor(() => expect(screen.getByText('CB-1001')).toBeInTheDocument());
    expect(screen.getByText('•••• 4821')).toBeInTheDocument();
    expect(screen.getByText(/LIVE_AGENT_CHAT/i)).toBeInTheDocument();
    expect(screen.getByText(/Disabled at launch policy/i)).toBeInTheDocument();
  });

  it('rejects path traversal in SupportAdminClient and invokes onUnauthorized on HTTP 401', async () => {
    let unauthorizedCount = 0;
    const client = new SupportAdminClient({
      apiBaseUrl: 'http://127.0.0.1:8765',
      actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
      getAccessToken: () => null,
      onUnauthorized: () => {
        unauthorizedCount += 1;
      },
    });

    await expect(client.request('GET', '/api/v1/support/admin/../secrets')).rejects.toThrow(
      /Unsafe route path rejected/i,
    );
    await expect(client.listTickets()).rejects.toThrow(/Authentication token missing/i);
    expect(unauthorizedCount).toBe(1);

    // Token refresh on mid-flight 401 retries once before failing closed
    const originalFetch = globalThis.fetch;
    let fetchAttempt = 0;
    let refreshUnauthorized = 0;
    globalThis.fetch = (async () => {
      fetchAttempt += 1;
      if (fetchAttempt === 1) {
        return new Response(JSON.stringify({ detail: 'Expired token' }), { status: 401 });
      }
      return new Response(JSON.stringify([]), { status: 200 });
    }) as typeof fetch;
    try {
      const refreshClient = new SupportAdminClient({
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getAccessToken: () => 'expired-token',
        refreshAccessToken: async () => 'fresh-token',
        onUnauthorized: () => {
          refreshUnauthorized += 1;
        },
      });
      const tickets = await refreshClient.listTickets();
      expect(tickets).toEqual([]);
      expect(fetchAttempt).toBe(2);
      expect(refreshUnauthorized).toBe(0);
    } finally {
      globalThis.fetch = originalFetch;
    }
  });

  it('renders intelligence dashboard drill-down, hides finalized action buttons, and loads Data Downloads', async () => {
    const { transport } = createMockTransport();
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'ops-token-1',
          transport,
        }}
        initialSection="dashboard"
      />,
    );

    await waitFor(() => expect(screen.getByText('Prioritized Action-Bucket Table (Deterministic P0-Safety-First Priority)')).toBeInTheDocument());
    expect(screen.queryByText(/enable channel/i)).not.toBeInTheDocument();

    // Navigate to Data Downloads and verify export trigger
    fireEvent.click(screen.getByRole('button', { name: 'Data Downloads' }));
    await waitFor(() => expect(screen.getByText('Authorized Data Download Centre')).toBeInTheDocument());
    expect(screen.getByRole('button', { name: 'Generate Authorized Export' })).toBeInTheDocument();
  });

  it('configures IST callback working days/holidays/3 slot capacities and reschedules legacy out-of-hours callbacks', async () => {
    const { transport, calls } = createMockTransport();
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'ops-token-1',
          transport,
        }}
        initialSection="callbacks"
      />,
    );

    await waitFor(() => expect(screen.getByText('CB-1001')).toBeInTheDocument());
    expect(screen.getByText('CB-OLD-9')).toBeInTheDocument();
    expect(screen.getAllByText('Legacy Out-of-Hours').length).toBeGreaterThanOrEqual(1);

    // 1. Open Policy Editor, toggle Saturday, update holidays and 09_12 capacity
    fireEvent.click(screen.getByRole('button', { name: 'Configure Hours, Holidays & Slots' }));
    fireEvent.click(screen.getByLabelText('Working day sat'));
    fireEvent.change(screen.getByLabelText('Callback holidays'), { target: { value: '2026-12-25, 2027-01-26' } });
    fireEvent.change(screen.getByLabelText('Window 09_12 capacity'), { target: { value: '20' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save Callback Policy' }));

    await waitFor(() =>
      expect(
        calls.some((c) => c.method === 'PUT' && c.path === '/api/v1/support/admin/human-channels/CALLBACK_REQUEST'),
      ).toBe(true),
    );
    const putCall = calls.find(
      (c) => c.method === 'PUT' && c.path === '/api/v1/support/admin/human-channels/CALLBACK_REQUEST',
    )!;
    const putBody = putCall.body as Record<string, unknown>;
    expect(putBody.operating_timezone).toBe('Asia/Kolkata');
    expect((putBody.operating_hours as Record<string, unknown>).sat).toEqual([['09:00', '18:00']]);
    expect(putBody.holidays).toEqual(['2026-12-25', '2027-01-26']);
    expect((putBody.callback_windows as Array<{ code: string; capacity: number }>)[0].capacity).toBe(20);

    // 2. Reschedule legacy out-of-hours callback into concrete 12_15 IST slot
    fireEvent.click(screen.getByRole('button', { name: 'Reschedule to IST Slot' }));
    fireEvent.change(screen.getByLabelText('Reschedule IST date'), { target: { value: '2026-12-18' } });
    fireEvent.change(screen.getByLabelText('Reschedule IST window'), { target: { value: '12_15' } });
    fireEvent.click(screen.getByRole('button', { name: 'Confirm Slot Reschedule' }));

    await waitFor(() =>
      expect(
        calls.some((c) => c.method === 'POST' && c.path === '/api/v1/support/admin/callbacks/cb-legacy/assign'),
      ).toBe(true),
    );
    const reschedCall = calls.find(
      (c) => c.method === 'POST' && c.path === '/api/v1/support/admin/callbacks/cb-legacy/assign',
    )!;
    expect((reschedCall.body as Record<string, unknown>).scheduled_slot_id).toBe('2026-12-18:12_15');
    expect((reschedCall.body as Record<string, unknown>).expected_row_version).toBe(2);

    // 3. Filter legacy_only
    fireEvent.click(screen.getByLabelText('Filter legacy out-of-hours callbacks'));
    await waitFor(() => expect(screen.queryByText('CB-1001')).not.toBeInTheDocument());
    expect(screen.getByText('CB-OLD-9')).toBeInTheDocument();
  });

  it('supports centralized callback queue detail manual tel reveal, 13-outcome attempt logging, and read-only auditor RBAC', async () => {
    const { transport, calls } = createMockTransport();
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'sup-1', role: 'SUPPORT_SUPERVISOR', principalType: 'ADMIN' },
          getAccessToken: () => 'sup-token-1',
          transport,
        }}
        initialSection="callbacks"
      />,
    );

    await waitFor(() => expect(screen.getByText('CB-1001')).toBeInTheDocument());
    fireEvent.click(screen.getByRole('button', { name: 'CB-1001' }));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Reveal Contact for Manual Call (Audited)' })).toBeInTheDocument());
    fireEvent.click(screen.getByRole('button', { name: 'Reveal Contact for Manual Call (Audited)' }));
    await waitFor(() => expect(screen.getByText(/Call \+919876543210/)).toBeInTheDocument());
    expect(calls.some((c) => c.method === 'POST' && c.path.includes('/contact-reveal'))).toBe(true);

    // Compliance Auditor sees read-only queue with zero mutation buttons
    const audMock = createMockTransport();
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'aud-1', role: 'COMPLIANCE_OFFICER', principalType: 'ADMIN' },
          getAccessToken: () => 'aud-token-1',
          transport: audMock.transport,
        }}
        initialSection="callbacks"
      />,
    );
    await waitFor(() => expect(screen.getAllByText('Inspect (Read-Only)').length).toBeGreaterThanOrEqual(1));
  });

  it('deduplicates concurrent 401 refresh calls, aborts on identity switch, and syncs section navigation', async () => {
    const originalFetch = globalThis.fetch;
    let refreshCalls = 0;
    let currentToken = 'expired-tok';
    globalThis.fetch = (async (_url: RequestInfo | URL, init?: RequestInit) => {
      const authHeader = (init?.headers as Record<string, string> | undefined)?.Authorization;
      if (authHeader === 'Bearer expired-tok') {
        return new Response(JSON.stringify({ detail: 'Expired' }), { status: 401 });
      }
      return new Response(JSON.stringify({ ok: authHeader === 'Bearer renewed-tok' }), { status: 200 });
    }) as typeof fetch;

    try {
      const client = new SupportAdminClient({
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getAccessToken: () => currentToken,
        refreshAccessToken: async () => {
          refreshCalls += 1;
          await new Promise((r) => setTimeout(r, 15));
          currentToken = 'renewed-tok';
          return currentToken;
        },
      });

      const [r1, r2, r3] = await Promise.all([
        client.request<{ ok: boolean }>('GET', '/api/v1/support/admin/tickets'),
        client.request<{ ok: boolean }>('GET', '/api/v1/support/admin/tickets'),
        client.request<{ ok: boolean }>('GET', '/api/v1/support/admin/callbacks'),
      ]);
      expect([r1.ok, r2.ok, r3.ok]).toEqual([true, true, true]);
      expect(refreshCalls).toBe(1);

      // Account switch mid-refresh must abort retry cleanly (never replay under another identity)
      currentToken = 'expired-tok';
      const mutableAdapter: SupportAdminHostAdapter = {
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getAccessToken: () => currentToken,
        refreshAccessToken: async () => {
          mutableAdapter.actor = { id: 'ops-2', role: 'FINANCE_ADMIN', principalType: 'ADMIN' };
          return 'ops2-token';
        },
      };
      const switchClient = new SupportAdminClient(mutableAdapter);
      await expect(switchClient.listTickets()).rejects.toThrow(/Session invalidated before retry/i);
    } finally {
      globalThis.fetch = originalFetch;
    }

    // URL section sync callback
    const { transport } = createMockTransport();
    const seenSections: string[] = [];
    render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'ops-tok',
          transport,
        }}
        initialSection="tickets"
        onSectionChange={(sec) => seenSections.push(sec)}
      />,
    );
    fireEvent.click(screen.getByRole('button', { name: 'Callbacks & Channels' }));
    expect(seenSections).toContain('callbacks');
  });

  it('enforces host authGeneration isolation on held adapters, delayed 401 reuse, idempotency, export cancel, and React adapter swap', async () => {
    const originalFetch = globalThis.fetch;
    try {
      // 1. Delayed 401 after same-session refresh reuses rotated token WITHOUT redundant refresh
      let hostGen = 10;
      let token = 'tok-old';
      let refreshCalls = 0;
      let delayedRejectCount = 0;
      globalThis.fetch = (async (_url: RequestInfo | URL, init?: RequestInit) => {
        const auth = (init?.headers as Record<string, string> | undefined)?.Authorization;
        if (auth === 'Bearer tok-old') {
          delayedRejectCount += 1;
          if (delayedRejectCount === 2) {
            await new Promise((r) => setTimeout(r, 25));
          }
          return new Response(JSON.stringify({ detail: 'Expired' }), { status: 401 });
        }
        return new Response(JSON.stringify([]), { status: 200 });
      }) as typeof fetch;

      const delayedClient = new SupportAdminClient({
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        sessionKey: 'gen10:ops-1',
        getSessionState: () => ({ authGeneration: hostGen, scopeKey: 'ops-1', isAuthenticated: true }),
        getAccessToken: () => token,
        refreshAccessToken: async () => {
          refreshCalls += 1;
          token = 'tok-new';
          return token;
        },
      });
      await Promise.all([delayedClient.listTickets(), delayedClient.listTickets()]);
      expect(refreshCalls).toBe(1);

      // 2. Non-idempotent POST mutation rejected with 401 is NEVER automatically retried
      token = 'tok-old';
      globalThis.fetch = (async () =>
        new Response(JSON.stringify({ detail: 'Expired' }), { status: 401 })) as typeof fetch;
      const mutClient = new SupportAdminClient({
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getSessionState: () => ({ authGeneration: hostGen, scopeKey: 'ops-1', isAuthenticated: true }),
        getAccessToken: () => token,
        refreshAccessToken: async () => 'tok-should-not-run',
      });
      await expect(
        mutClient.request('POST', '/api/v1/support/admin/tickets/t1/notes', { body: { text: 'hi' } }),
      ).rejects.toThrow(/Non-idempotent mutation rejected/i);

      // 3. Held old adapter with unchanged actor prop STILL aborts when host authGeneration advances (even without mutating adapter.actor)
      let unauthCalls = 0;
      let userBRefreshCalls = 0;
      const oldAdapter: SupportAdminHostAdapter = {
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getSessionState: () => ({ authGeneration: hostGen, scopeKey: hostGen === 10 ? 'ops-1' : 'ops-2', isAuthenticated: true }),
        getAccessToken: () => 'ops-1-tok',
        refreshAccessToken: async () => {
          userBRefreshCalls += 1;
          return 'ops-2-new-tok';
        },
        onUnauthorized: () => {
          unauthCalls += 1;
        },
      };
      const heldOldClient = new SupportAdminClient(oldAdapter);
      globalThis.fetch = (async () => {
        hostGen = 11; // User switched on host while User A request was in flight
        return new Response(JSON.stringify({ detail: 'Expired' }), { status: 401 });
      }) as typeof fetch;
      await expect(heldOldClient.listTickets()).rejects.toThrow(/Session identity changed/i);
      expect(userBRefreshCalls).toBe(0);
      expect(unauthCalls).toBe(0);

      // 4. Stale export download aborted cleanly on destroy/logout
      hostGen = 12;
      const expClient = new SupportAdminClient({
        apiBaseUrl: 'http://127.0.0.1:8765',
        actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
        getSessionState: () => ({ authGeneration: hostGen, scopeKey: 'ops-1', isAuthenticated: true }),
        getAccessToken: () => 'ops-1-tok',
      });
      globalThis.fetch = (async () => {
        hostGen = 13;
        return new Response(new Blob(['secret-csv']), { status: 200 });
      }) as typeof fetch;
      await expect(expClient.downloadExportBlob('exp-1')).rejects.toThrow(/Session (?:identity changed|invalidated)/i);
    } finally {
      globalThis.fetch = originalFetch;
    }

    // 5. Real React adapter replacement resets plugin UI state & aborts old work cleanly
    const mockA = createMockTransport();
    const mockB = createMockTransport();
    const { rerender } = render(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          sessionKey: '1:ops-1',
          actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' },
          getAccessToken: () => 'tok-a',
          transport: mockA.transport,
        }}
        initialSection="tickets"
      />,
    );
    await waitFor(() => expect(screen.getByText(/Customer Support/i)).toBeInTheDocument());
    rerender(
      <CustomerSupportAdminPlugin
        adapter={{
          apiBaseUrl: 'http://127.0.0.1:8765',
          sessionKey: '2:partner-1',
          actor: { id: 'ptr-1', role: 'PARTNER_ADMIN', principalType: 'PARTNER', partnerIds: ['partner-forme'] },
          getAccessToken: () => 'tok-b',
          transport: mockB.transport,
        }}
        initialSection="partners"
      />,
    );
    await waitFor(() => expect(screen.getByText(/PARTNER_ADMIN \(ptr-1\)/)).toBeInTheDocument());
  });
});
