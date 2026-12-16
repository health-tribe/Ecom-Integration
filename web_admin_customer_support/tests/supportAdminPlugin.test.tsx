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
    async request<T>({ method, path, body }: { method: string; path: string; body?: unknown }): Promise<T> {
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
            financial_approvals_and_uncertain: 1,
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
      if (path === '/api/v1/support/admin/callbacks') {
        return {
          items: [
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
              preferred_window_is_advisory: true,
              customer_timezone: 'Asia/Kolkata',
              explicit_consent_confirmed: true,
              attempt_count: 0,
              row_version: 1,
              created_at: '2026-12-16T10:00:00Z',
              updated_at: '2026-12-16T10:00:00Z',
            },
          ],
        } as T;
      }
      if (path === '/api/v1/support/admin/human-channels') {
        return {
          items: [
            {
              channel_type: 'CALLBACK_REQUEST',
              enabled: true,
              operating_timezone: 'Asia/Kolkata',
              operating_hours: {},
              holidays: [],
              sla_target_seconds: 3600,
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
});
