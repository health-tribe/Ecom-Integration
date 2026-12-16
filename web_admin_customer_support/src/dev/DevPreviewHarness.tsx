import { useMemo, useState } from 'react';
import { CustomerSupportAdminPlugin } from '../plugin/CustomerSupportAdminPlugin';
import type { SupportAdminHostAdapter } from '../contracts/hostAdapter';
import type { SupportActor, SupportRole } from '../contracts/types';

/**
 * STRICTLY DEVELOPMENT-ONLY PREVIEW HARNESS.
 * Never ship synthetic tokens or role switchers inside production Web Admin builds.
 */
const DEV_PERSONAS: Array<{ token: string; actor: SupportActor }> = [
  { token: 'ops-token-1', actor: { id: 'ops-1', role: 'OPERATIONS_ADMIN', principalType: 'ADMIN' } },
  { token: 'care-token-1', actor: { id: 'care-1', role: 'CUSTOMER_CARE', principalType: 'ADMIN' } },
  { token: 'sup-token-1', actor: { id: 'sup-1', role: 'SUPPORT_SUPERVISOR', principalType: 'ADMIN' } },
  { token: 'fin-token-1', actor: { id: 'fin-1', role: 'FINANCE_ADMIN', principalType: 'ADMIN' } },
  { token: 'comp-token-1', actor: { id: 'comp-1', role: 'COMPLIANCE_OFFICER', principalType: 'ADMIN' } },
  { token: 'tech-token-1', actor: { id: 'tech-1', role: 'TECHNICAL_ADMIN', principalType: 'ADMIN' } },
  { token: 'super-token-1', actor: { id: 'super-1', role: 'SUPER_ADMIN', principalType: 'ADMIN' } },
  {
    token: 'partner-token-1',
    actor: { id: 'partner-admin-1', role: 'PARTNER_ADMIN', principalType: 'PARTNER', partnerIds: ['partner-1'] },
  },
];

export function DevPreviewHarness() {
  const initialRole =
    typeof window !== 'undefined'
      ? (new URLSearchParams(window.location.search).get('role') as SupportRole | null)
      : null;
  const matchedIdx = Math.max(
    0,
    DEV_PERSONAS.findIndex((p) => p.actor.role === initialRole),
  );
  const [idx, setIdx] = useState(matchedIdx);
  const persona = DEV_PERSONAS[idx];

  const urlApi =
    typeof window !== 'undefined'
      ? new URLSearchParams(window.location.search).get('api')
      : null;
  const apiBaseUrl =
    urlApi ||
    (import.meta as unknown as { env?: Record<string, string> }).env?.VITE_SUPPORT_API_BASE_URL ||
    'http://127.0.0.1:8765';

  const adapter: SupportAdminHostAdapter = useMemo(
    () => ({
      apiBaseUrl,
      actor: persona.actor,
      getAccessToken: () => persona.token,
      isDevPreviewHarness: true,
      mountBasePath: '/support-admin',
    }),
    [apiBaseUrl, persona],
  );

  return (
    <CustomerSupportAdminPlugin
      adapter={adapter}
      headerSlot={
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <span className="ht-sa-badge warn">DEV PREVIEW HARNESS</span>
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 12 }}>
            Persona:
            <select
              aria-label="Dev RBAC Persona"
              className="ht-sa-select"
              value={idx}
              onChange={(e) => setIdx(Number(e.target.value))}
            >
              {DEV_PERSONAS.map((p, i) => (
                <option key={p.token} value={i}>
                  {p.actor.role} ({p.actor.id})
                </option>
              ))}
            </select>
          </label>
        </div>
      }
    />
  );
}
