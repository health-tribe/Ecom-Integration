import type { AdminCapability, SupportActor } from './types';

export interface SupportAdminThemeTokens {
  primaryColor?: string;
  surfaceBg?: string;
  cardBg?: string;
  borderColor?: string;
  fontFamily?: string;
}

export type SupportAdminSectionKey =
  | 'dashboard'
  | 'tickets'
  | 'partners'
  | 'finance'
  | 'callbacks'
  | 'configuration'
  | 'reports'
  | 'downloads';

export interface SupportAdminSidebarItem {
  key: SupportAdminSectionKey;
  label: string;
  path: string;
  requiredCapability: AdminCapability;
}

export interface SupportAdminTransport {
  request<T>(opts: {
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
    path: string;
    query?: Record<string, string | number | boolean | undefined>;
    body?: unknown;
  }): Promise<T>;
}

/**
 * Host contract injected by the existing Health Tribe Web Admin portal.
 * Customer Support does NOT own Cognito login, JWT storage, or global routing;
 * the host portal supplies the active actor, bearer token provider, 401 handler,
 * and optional transport/theme overrides.
 */
export interface SupportAdminHostAdapter {
  /** Base origin for `/api/v1/support/*` requests (e.g. `https://api.healthtribe.in` or dev QA URL). */
  apiBaseUrl: string;
  /** Authenticated operator or partner principal resolved by host Admin auth. */
  actor: SupportActor | null;
  /** Optional host-managed session scope key partitioning UI/client state across identity or role changes. */
  sessionKey?: string;
  /** Optional live host session state used to detect logout, cross-tab switch, or role change mid-request. */
  getSessionState?: () => {
    authGeneration: number;
    scopeKey: string;
    isAuthenticated: boolean;
  };
  /** Returns current bearer token without embedding login UI or secret keys in the plugin. */
  getAccessToken: () => Promise<string | null> | string | null;
  /** Optional single-flight refresh callback invoked on HTTP 401 before falling back to [onUnauthorized]. */
  refreshAccessToken?: () => Promise<string | null>;
  /** Called when backend returns HTTP 401 for the currently active session. */
  onUnauthorized?: (context?: { authGeneration?: number; scopeKey?: string }) => void;
  /** Optional host-managed fetch/axios transport override. */
  transport?: SupportAdminTransport;
  /** Optional host design system tokens merged over compact desktop defaults. */
  themeTokens?: SupportAdminThemeTokens;
  /** Base mount path inside the host router (defaults to `/support-admin`). */
  mountBasePath?: string;
  /** True only in explicit local preview harness; MUST be false in production host integration. */
  isDevPreviewHarness?: boolean;
}

export const SUPPORT_ADMIN_SIDEBAR_ITEMS: readonly SupportAdminSidebarItem[] = [
  { key: 'dashboard', label: 'Operations Dashboard', path: '/support-admin/dashboard', requiredCapability: 'DASHBOARD_VIEW' },
  { key: 'tickets', label: 'Tickets & Escalations', path: '/support-admin/tickets', requiredCapability: 'TICKETS_READ' },
  { key: 'partners', label: 'Partner Cases (PTR)', path: '/support-admin/partners', requiredCapability: 'PARTNERS_MANAGE' },
  { key: 'finance', label: 'Financial Resolution', path: '/support-admin/finance', requiredCapability: 'FINANCE_PROPOSE' },
  { key: 'callbacks', label: 'Callbacks & Channels', path: '/support-admin/callbacks', requiredCapability: 'CALLBACKS_VIEW' },
  { key: 'configuration', label: 'Policy, SLA & Chat Config', path: '/support-admin/configuration', requiredCapability: 'CONFIG_MANAGE' },
  { key: 'reports', label: 'Analytics & Reports', path: '/support-admin/reports', requiredCapability: 'REPORTS_OPS_VIEW' },
  { key: 'downloads', label: 'Data Downloads', path: '/support-admin/downloads', requiredCapability: 'TICKETS_READ' },
];
