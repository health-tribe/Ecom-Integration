export { CustomerSupportAdminPlugin } from './plugin/CustomerSupportAdminPlugin';
export { SupportAdminClient, SupportApiError } from './api/supportAdminClient';
export {
  SUPPORT_ADMIN_SIDEBAR_ITEMS,
  type SupportAdminHostAdapter,
  type SupportAdminSectionKey,
  type SupportAdminSidebarItem,
  type SupportAdminThemeTokens,
  type SupportAdminTransport,
} from './contracts/hostAdapter';
export {
  hasCapability,
  ROLE_CAPABILITIES,
  type AdminCapability,
  type AdminTicketDto,
  type CallbackRequestDto,
  type HumanChannelConfigDto,
  type PartnerCaseDto,
  type ResolutionActionDto,
  type SlaInstanceDto,
  type SupportActor,
  type SupportPrincipalType,
  type SupportRole,
  type TicketAttachmentDto,
  type TicketMessageDto,
} from './contracts/types';

export { OperationsDashboardScreen } from './screens/OperationsDashboardScreen';
export { TicketsWorkspaceScreen } from './screens/TicketsWorkspaceScreen';
export { PartnerCasesScreen } from './screens/PartnerCasesScreen';
export { FinancialResolutionScreen } from './screens/FinancialResolutionScreen';
export { CallbacksConsoleScreen } from './screens/CallbacksConsoleScreen';
export { ConfigurationConsoleScreen } from './screens/ConfigurationConsoleScreen';
export { ReportsConsoleScreen } from './screens/ReportsConsoleScreen';
export { DownloadsConsoleScreen } from './screens/DownloadsConsoleScreen';
