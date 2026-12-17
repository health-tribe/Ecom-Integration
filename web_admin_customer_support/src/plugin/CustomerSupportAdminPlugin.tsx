import React, { useEffect, useMemo, useState } from 'react';
import {
  LayoutDashboard,
  Ticket,
  Handshake,
  IndianRupee,
  PhoneCall,
  Sliders,
  BarChart3,
  Download,
} from 'lucide-react';
import { SupportAdminClient } from '../api/supportAdminClient';
import { UnauthorizedPanel } from '../components/SupportUi';
import {
  SUPPORT_ADMIN_SIDEBAR_ITEMS,
  type SupportAdminHostAdapter,
  type SupportAdminSectionKey,
} from '../contracts/hostAdapter';
import { hasCapability, type TicketSearchFilters } from '../contracts/types';
import { CallbacksConsoleScreen } from '../screens/CallbacksConsoleScreen';
import { ConfigurationConsoleScreen } from '../screens/ConfigurationConsoleScreen';
import { DownloadsConsoleScreen } from '../screens/DownloadsConsoleScreen';
import { FinancialResolutionScreen } from '../screens/FinancialResolutionScreen';
import { OperationsDashboardScreen } from '../screens/OperationsDashboardScreen';
import { PartnerCasesScreen } from '../screens/PartnerCasesScreen';
import { ReportsConsoleScreen } from '../screens/ReportsConsoleScreen';
import { TicketsWorkspaceScreen } from '../screens/TicketsWorkspaceScreen';
import '../styles/support-admin.css';

const ICONS: Record<SupportAdminSectionKey, React.ReactNode> = {
  dashboard: <LayoutDashboard size={15} />,
  tickets: <Ticket size={15} />,
  partners: <Handshake size={15} />,
  finance: <IndianRupee size={15} />,
  callbacks: <PhoneCall size={15} />,
  configuration: <Sliders size={15} />,
  reports: <BarChart3 size={15} />,
  downloads: <Download size={15} />,
};

class SupportSectionErrorBoundary extends React.Component<
  { section: string; children: React.ReactNode },
  { error: Error | null }
> {
  constructor(props: { section: string; children: React.ReactNode }) {
    super(props);
    this.state = { error: null };
  }
  static getDerivedStateFromError(error: Error) {
    return { error };
  }
  componentDidUpdate(prevProps: { section: string }) {
    if (prevProps.section !== this.props.section && this.state.error) {
      this.setState({ error: null });
    }
  }
  render() {
    if (this.state.error) {
      return (
        <div className="ht-sa-banner error" role="alert">
          <div>
            <strong>Support section render error ({this.props.section}):</strong>{' '}
            {this.state.error.message}
          </div>
          <button
            type="button"
            className="ht-sa-btn"
            onClick={() => this.setState({ error: null })}
          >
            Recover
          </button>
        </div>
      );
    }
    return this.props.children;
  }
}

/**
 * Pluggable Customer Support Web Admin feature module.
 * Consumes host-provided authentication, transport, and design tokens via [adapter].
 */
export function CustomerSupportAdminPlugin({
  adapter,
  initialSection,
  onSectionChange,
  headerSlot,
}: {
  adapter: SupportAdminHostAdapter;
  initialSection?: SupportAdminSectionKey;
  onSectionChange?: (section: SupportAdminSectionKey) => void;
  headerSlot?: React.ReactNode;
}) {
  const client = useMemo(() => new SupportAdminClient(adapter), [adapter]);
  const actorScopeKey = useMemo(() => {
    const a = adapter.actor;
    const base = a
      ? `${a.id}|${a.role}|${a.principalType}|${[...(a.partnerIds ?? [])].sort().join(',')}|${[...(a.teamScopes ?? [])].sort().join(',')}`
      : 'ANON';
    return `${adapter.sessionKey ?? ''}:${base}`;
  }, [adapter.actor, adapter.sessionKey]);

  useEffect(() => () => {
    client.destroy();
  }, [client]);

  const visibleItems = useMemo(
    () =>
      SUPPORT_ADMIN_SIDEBAR_ITEMS.filter((item) =>
        hasCapability(adapter.actor, item.requiredCapability),
      ),
    [adapter.actor],
  );

  const defaultSection: SupportAdminSectionKey =
    initialSection ?? visibleItems[0]?.key ?? 'dashboard';
  const [section, setSection] = useState<SupportAdminSectionKey>(defaultSection);
  const [selectedTicketId, setSelectedTicketId] = useState<string | null>(null);
  const [drillFilters, setDrillFilters] = useState<TicketSearchFilters | null>(null);
  const [drillLabel, setDrillLabel] = useState<string | null>(null);
  const [callbackView, setCallbackView] = useState<string>('ALL_OPEN');
  const [exportSelectedIds, setExportSelectedIds] = useState<string[]>([]);

  useEffect(() => {
    setSelectedTicketId(null);
    setDrillFilters(null);
    setDrillLabel(null);
    setCallbackView('ALL_OPEN');
    setExportSelectedIds([]);
  }, [actorScopeKey]);

  useEffect(() => {
    if (initialSection && initialSection !== section) {
      setSection(initialSection);
    }
  }, [initialSection]);

  const navigateSection = (next: SupportAdminSectionKey) => {
    setSection(next);
    onSectionChange?.(next);
  };

  const activeItem = SUPPORT_ADMIN_SIDEBAR_ITEMS.find((i) => i.key === section);
  const isAuthorizedForSection = activeItem
    ? hasCapability(adapter.actor, activeItem.requiredCapability)
    : false;

  const customVars = {
    '--ht-primary': adapter.themeTokens?.primaryColor ?? '#14ae5c',
    '--ht-bg': adapter.themeTokens?.surfaceBg ?? '#f5f7fa',
    '--ht-card': adapter.themeTokens?.cardBg ?? '#ffffff',
    '--ht-border': adapter.themeTokens?.borderColor ?? '#dce2ea',
  } as React.CSSProperties;

  return (
    <div className="ht-sa-root" style={customVars}>
      <aside className="ht-sa-sidebar" aria-label="Customer Support Admin Navigation">
        <div className="ht-sa-brand">
          <h1>Customer Support</h1>
          <span>
            {adapter.actor
              ? `${adapter.actor.role} (${adapter.actor.id})`
              : 'Unauthenticated'}
          </span>
        </div>
        {visibleItems.map((item) => (
          <button
            key={item.key}
            type="button"
            className={`ht-sa-nav-btn ${section === item.key ? 'active' : ''}`}
            onClick={() => navigateSection(item.key)}
          >
            {ICONS[item.key]}
            <span>{item.label}</span>
          </button>
        ))}
        {visibleItems.length === 0 && (
          <div style={{ padding: 10, fontSize: 12, color: '#fca5a5' }}>
            No permitted sections for current principal.
          </div>
        )}
      </aside>

      <main className="ht-sa-main">
        <header className="ht-sa-topbar">
          <div>
            <strong>{activeItem?.label ?? 'Customer Support'}</strong>{' '}
            <span style={{ color: '#64748b', fontSize: 12 }}>
              · Mount <code>{adapter.mountBasePath ?? '/support-admin'}</code>
            </span>
          </div>
          {headerSlot}
        </header>

        <div className="ht-sa-content">
          {!adapter.actor || !isAuthorizedForSection ? (
            <UnauthorizedPanel role={adapter.actor?.role} action={activeItem?.label ?? section} />
          ) : (
            <SupportSectionErrorBoundary key={actorScopeKey} section={section}>
              {section === 'dashboard' && (
                <OperationsDashboardScreen
                  client={client}
                  actor={adapter.actor}
                  onSelectTicket={(tid) => {
                    setSelectedTicketId(tid);
                    navigateSection('tickets');
                  }}
                  onDrillDownFilters={(f, label) => {
                    setDrillFilters(f);
                    setDrillLabel(label ?? null);
                    navigateSection('tickets');
                  }}
                  onOpenCallbackQueue={(view) => {
                    setCallbackView(view ?? 'ALL_OPEN');
                    navigateSection('callbacks');
                  }}
                />
              )}
              {section === 'tickets' && (
                <TicketsWorkspaceScreen
                  client={client}
                  actor={adapter.actor}
                  initialTicketId={selectedTicketId}
                  initialFilters={drillFilters}
                  initialLabel={drillLabel}
                  onSendFiltersToExports={(f, selIds) => {
                    setDrillFilters(f);
                    setExportSelectedIds(selIds);
                    navigateSection('downloads');
                  }}
                />
              )}
              {section === 'partners' && (
                <PartnerCasesScreen client={client} actor={adapter.actor} />
              )}
              {section === 'finance' && (
                <FinancialResolutionScreen client={client} actor={adapter.actor} />
              )}
              {section === 'callbacks' && (
                <CallbacksConsoleScreen
                  client={client}
                  actor={adapter.actor}
                  initialView={callbackView}
                  onSelectTicket={(tid) => {
                    setSelectedTicketId(tid);
                    navigateSection('tickets');
                  }}
                />
              )}
              {section === 'configuration' && (
                <ConfigurationConsoleScreen client={client} actor={adapter.actor} />
              )}
              {section === 'reports' && (
                <ReportsConsoleScreen client={client} actor={adapter.actor} />
              )}
              {section === 'downloads' && (
                <DownloadsConsoleScreen
                  client={client}
                  actor={adapter.actor}
                  getAccessToken={adapter.getAccessToken}
                  activeFilters={drillFilters}
                  activeSelectedIds={exportSelectedIds}
                />
              )}
            </SupportSectionErrorBoundary>
          )}
        </div>
      </main>
    </div>
  );
}
