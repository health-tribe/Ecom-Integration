import 'dart:async';
import 'package:flutter/material.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import '../data/care_repository.dart';
import '../domain/models/care_models.dart';
import 'care_controller.dart';
import 'care_theme.dart';

/// Push this page from Settings or contextual entry points.
/// Recreate with a new key, repository, and scope on each account transition.
class CustomerCarePage extends StatefulWidget {
  const CustomerCarePage({
    super.key,
    required this.repository,
    required this.scope,
    required this.currentScope,
    this.entryContext,
    this.verifiedContact,
    this.pickEvidence,
    this.draftPersistence,
    this.textTheme,
    this.initialTicketId,
    this.initialCallbackId,
    this.initialDeepLinkToken,
    this.initialScreen,
    this.intelligenceCoordinator,
    this.onOpenMarketplace,
  });

  final CareRepository repository;
  final CareScope scope;
  final ValueNotifier<CareScope?> currentScope;
  final CareContext? entryContext;
  final CareContact? verifiedContact;
  final Future<CareEvidenceFile?> Function(CarePickerSource)? pickEvidence;
  final CareDraftPersistence? draftPersistence;

  /// Inject the host's existing DM Sans TextTheme; no runtime font download required if preloaded.
  final TextTheme? textTheme;
  final String? initialTicketId;
  final String? initialCallbackId;
  final String? initialDeepLinkToken;
  final CareScreen? initialScreen;
  final CareIntelligenceCoordinator? intelligenceCoordinator;
  final Future<void> Function({
    String? query,
    String? brand,
    String? category,
  })? onOpenMarketplace;

  @override
  State<CustomerCarePage> createState() => _CustomerCarePageState();
}

class _CustomerCarePageState extends State<CustomerCarePage> {
  late final CareController c;
  final _chatInput = TextEditingController();
  final _ticketInput = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    final intelCtrl = widget.intelligenceCoordinator == null
        ? null
        : CareIntelligenceController(
            coordinator: widget.intelligenceCoordinator!,
            initialScope: CareSessionScope(
              accountId: widget.scope.accountId,
              sessionEpoch: widget.scope.epoch,
              screenEntityType: widget.entryContext?.entityType,
              screenEntityId: widget.entryContext?.entityId,
            ),
          );
    c = CareController(
      repository: widget.repository,
      scope: widget.scope,
      currentScope: widget.currentScope,
      contact: widget.verifiedContact,
      picker: widget.pickEvidence,
      draftPersistence: widget.draftPersistence,
      context: widget.entryContext,
      intelligenceController: intelCtrl,
      onOpenMarketplace: widget.onOpenMarketplace,
    );
    c.addListener(_changed);
    widget.currentScope.addListener(_scopeChanged);
    _chatInput.addListener(_chatDraftChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await c.initialize();
      if (!mounted || !c.valid) return;
      if (widget.initialDeepLinkToken != null &&
          widget.initialDeepLinkToken!.isNotEmpty) {
        await c.openFromDeepLinkToken(widget.initialDeepLinkToken!);
      } else if (widget.initialTicketId != null &&
          widget.initialTicketId!.isNotEmpty) {
        await c.openTicket(widget.initialTicketId!);
      } else if (widget.initialCallbackId != null &&
          widget.initialCallbackId!.isNotEmpty) {
        await c.openCallback(widget.initialCallbackId!);
      } else if (widget.initialScreen == CareScreen.requests) {
        await c.openRequests();
      } else if (widget.initialScreen == CareScreen.safety) {
        await c.openSafety();
      } else if (widget.initialScreen == CareScreen.human) {
        await c.openHuman();
      } else if (widget.initialScreen == CareScreen.callbackForm) {
        await c.openHuman();
        if (mounted && c.valid && c.capabilities.callbackEnabled) {
          c.openCallbackForm();
        }
      } else if (widget.initialScreen == CareScreen.orderHelp) {
        await c.openOrderHelp();
      } else if (widget.initialScreen == CareScreen.categories) {
        await c.openCategories();
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _chatDraftChanged() {
    if (c.valid && c.screen == CareScreen.chat && !c.chatMessagePending) {
      c.intelligenceController?.onChatDraftChanged(
        _chatInput.text,
        screenTag: CareScreen.chat.name,
      );
    }
  }

  void _scopeChanged() {
    if (widget.currentScope.value != widget.scope) {
      _chatInput.clear();
      _ticketInput.clear();
      unawaited(c.intelligenceController?.onHostSessionChanged(null));
    } else if (widget.currentScope.value != null) {
      final next = widget.currentScope.value!;
      unawaited(
        c.intelligenceController?.onHostSessionChanged(
          CareSessionScope(accountId: next.accountId, sessionEpoch: next.epoch),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _chatInput.removeListener(_chatDraftChanged);
    widget.currentScope.removeListener(_scopeChanged);
    c.removeListener(_changed);
    c.dispose();
    _chatInput.dispose();
    _ticketInput.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final theme = CareTheme.of(
      widget.textTheme == null
          ? base
          : base.copyWith(textTheme: widget.textTheme),
    );
    if (!c.valid) {
      return Theme(
        data: theme,
        child: Scaffold(
          appBar: AppBar(title: const Text('Customer Support')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Your session has ended. Sign in again to access support.',
              ),
            ),
          ),
        ),
      );
    }

    final chatScreen =
        c.screen == CareScreen.chat ||
        c.screen == CareScreen.ticketConversation;

    return Theme(
      data: theme,
      child: PopScope(
        canPop: !c.busy && !c.canGoBack,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) c.back();
        },
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.chevron_left_rounded, size: 28),
              onPressed: c.busy
                  ? null
                  : () {
                      if (c.canGoBack) {
                        c.back();
                      } else {
                        Navigator.maybePop(context);
                      }
                    },
            ),
            title: Text(
              _title(),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            actions: [
              if (c.screen != CareScreen.home)
                IconButton(
                  tooltip: 'Help centre',
                  onPressed: c.busy ? null : c.home,
                  icon: const Icon(Icons.home_outlined),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  children: [
                    if (widget.repository.isDemo)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          'DEMO · synthetic data only',
                          style: TextStyle(
                            fontSize: 12,
                            color: CareTheme.muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (c.busy) const LinearProgressIndicator(minHeight: 2),
                    if (c.error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: _Notice(
                          c.error!,
                          danger: true,
                          onDismiss: c.clearError,
                        ),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        key: ValueKey(c.screen),
                        controller: chatScreen ? _scroll : null,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _body()
                              .expand((w) => [w, const SizedBox(height: 12)])
                              .toList(),
                        ),
                      ),
                    ),
                    if (chatScreen)
                      _composer(c.screen == CareScreen.ticketConversation),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _title() => switch (c.screen) {
    CareScreen.home => 'Help centre',
    CareScreen.orderHelp => 'Order help',
    CareScreen.chat => 'Support chat',
    CareScreen.chooseContext => 'Select context',
    CareScreen.categories => 'Report a problem',
    CareScreen.details => 'Add details',
    CareScreen.review => 'Review request',
    CareScreen.received => 'Request received',
    CareScreen.requests => 'My requests',
    CareScreen.ticket => 'Request details',
    CareScreen.resolution => 'Resolution',
    CareScreen.feedback => 'Your feedback',
    CareScreen.feedbackDone => 'Thank you',
    CareScreen.safety => 'Report a safety issue',
    CareScreen.evidence => 'Add evidence',
    CareScreen.evidencePreview => 'Review attachment',
    CareScreen.human => 'Talk to Human',
    CareScreen.callbackForm => 'Request a callback',
    CareScreen.callbackReceived => 'Request received',
    CareScreen.callbackTracking => 'Callback request',
    CareScreen.knowledge => 'Help articles',
    CareScreen.article => 'Help article',
    CareScreen.ticketConversation => 'Support conversation',
  };

  Widget _note(String s) => Text(
    s,
    style: const TextStyle(color: CareTheme.muted, fontSize: 14, height: 1.35),
  );

  Widget _heading(String s) => Text(
    s,
    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
  );

  Widget _button(String label, VoidCallback? onTap) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      key: ValueKey(label),
      onPressed: c.busy ? null : onTap,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label, textAlign: TextAlign.center),
      ),
    ),
  );

  Widget _option(String label, VoidCallback? onTap, {String? sub}) =>
      _Option(label: label, subtitle: sub, onTap: c.busy ? null : onTap);

  Widget _card(
    String title,
    String detail, {
    String? tag,
    VoidCallback? onTap,
    bool filled = false,
  }) => _CareCard(
    title: title,
    detail: detail,
    tag: tag,
    onTap: c.busy ? null : onTap,
    filled: filled,
  );

  Widget _contextCard(CareContext context) => _card(
    context.display,
    context.status ?? 'Selected issue context',
    tag: 'SELECTED CONTEXT',
  );

  List<Widget> _missing(String message, VoidCallback? retry) => [
    _note(message),
    if (retry != null) _button('Retry', retry),
  ];

  List<Widget> _body() {
    switch (c.screen) {
      case CareScreen.home:
        final activeCount = c.bootstrap?.activeTicketCount ?? 0;
        return [
          _note('How can we help you today?'),
          if (c.ticketPending)
            _option('Resume pending request', () {
              c.go(CareScreen.review);
            }),
          if (c.callbackPending)
            _option('Resume pending callback', () {
              c.go(CareScreen.callbackForm);
            }),
          if (c.advisory != null) _Notice(c.advisory!),
          if (c.selectedContext != null) ...[
            _contextCard(c.selectedContext!),
            _button('Get help with this issue', () {
              c.openChat();
            }),
          ] else if (c.orders.isNotEmpty) ...[
            _card(
              c.orders.first.display,
              c.orders.first.status ?? 'Latest available order',
              tag: 'RECENT ORDER',
            ),
            _button('Get help with this order', () {
              c.chooseContext(c.orders.first);
            }),
          ],
          _option('Chat with support', () {
            c.openChat();
          }, sub: 'Ask a question or report a problem'),
          _option(
            'My requests',
            () {
              c.openRequests();
            },
            sub: activeCount > 0
                ? '$activeCount active support request(s)'
                : 'Track existing support requests & callbacks',
          ),
          _heading('Browse help topics'),
          _option('Orders, payments & refunds', () {
            c.openOrderHelp();
          }),
          _option('Rewards, challenges & activity', () {
            c.openChooseContext();
          }),
          _option('Account, app & other issues', () {
            c.openCategories();
          }),
          _option(
            'Find a product',
            () {
              c.openProductDiscovery();
            },
            sub: 'Search available products, brands, or prices in Shop',
          ),
          _option('Help articles', () {
            c.openKnowledge();
          }),
          _option('Talk to Human', () {
            c.openHuman();
          }),
          _option('Report a safety issue', () {
            c.openSafety();
          }),
        ];

      case CareScreen.orderHelp:
        final ss = c.selfServiceResult;
        return [
          _note('Choose an order or a relevant action.'),
          if (c.selectedContext != null) _contextCard(c.selectedContext!),
          if (ss != null && ss.advisoryMessage.isNotEmpty)
            _Notice(ss.advisoryMessage),
          if (ss != null && ss.activeMatchingTickets.isNotEmpty) ...[
            for (final mt in ss.activeMatchingTickets)
              _card(
                'Active request ${mt['ticket_number'] ?? ''}',
                'Open existing request to avoid duplicate tickets',
                tag: (mt['status']?.toString() ?? 'OPEN').toUpperCase(),
                onTap: mt['id'] is String
                    ? () {
                        c.openTicket(mt['id'] as String);
                      }
                    : null,
              ),
          ],
          if (c.selectedContext == null && c.orders.isEmpty)
            _note(
              'No recent orders are available. You can still submit a request.',
            ),
          if (c.selectedContext == null)
            for (final o in c.orders)
              _card(
                o.display,
                o.status ?? 'Select order',
                onTap: () {
                  c.chooseContext(o);
                },
              ),
          if (c.selectedContext != null) ...[
            _option('Track my order', () {
              c.openChat(initialText: 'Track my order');
            }),
            _option('Check cancellation eligibility', () {
              c.openChat(initialText: 'Check cancellation eligibility');
            }),
            _option('Check refund status', () {
              c.openChat(initialText: 'Check refund status');
            }),
          ],
          _option('Report a problem', () {
            c.openCategories();
          }),
          _option('Choose another order or topic', () {
            c.openChooseContext();
          }),
          _button('Chat with support', () {
            c.openChat();
          }),
        ];

      case CareScreen.chat:
        final s = c.chat;
        if (s == null) {
          return _missing(
            c.busy
                ? 'Opening your conversation…'
                : 'Unable to open the conversation.',
            () {
              c.openChat();
            },
          );
        }
        return [
          _note('Health Tribe · Automated assistance'),
          const _Bubble(
            text:
                'Hi! I can help you with orders, payments, rewards and your health activities.',
          ),
          if (s.context != null) _contextCard(s.context!),
          if (s.context == null && s.suggestions.isNotEmpty) ...[
            _card(
              'Is this the item you mean?',
              s.suggestions.first.display,
              tag: 'RECENT ACTIVITY',
            ),
            _option('Yes, help with this item', () {
              c.chooseContext(s.suggestions.first);
            }),
            _option('Choose a different item', () {
              c.openChooseContext();
            }),
          ],
          for (final msg in s.messages)
            _Bubble(text: msg.text, customer: msg.fromCustomer),
          if (s.linkedTicketId != null)
            _option('View linked support request', () {
              c.openTicket(s.linkedTicketId!);
            }),
          if (s.awaitsConfirmation) ...[
            _card(
              'Confirm this action',
              '${s.pendingAction?['handler_id'] ?? 'Requested action'} · ${s.context?.display ?? 'Your account'}. Review before proceeding.',
              tag: 'CONFIRMATION REQUIRED',
            ),
            _button('Confirm', () {
              c.confirmChat(true);
            }),
            _option('Decline', () {
              c.confirmChat(false);
            }),
          ] else
            for (final action in s.actions.where(
              (a) => a.enabled && a.id != 'human.handoff',
            ))
              _option(
                action.label,
                c.chatMessagePending
                    ? null
                    : () {
                        c.sendChat(action.label, actionId: action.id);
                      },
              ),
          for (final e in c.evidence)
            _card(e.name, 'Staged evidence · ${e.scanStatus}'),
          if (c.intelligenceController != null)
            CareIntelligenceAssistantCard(
              controller: c.intelligenceController!,
              onSafetyEscalationTap: () {
                final draft = _chatInput.text.trim();
                if (draft.isNotEmpty) {
                  c.draftChatQuery = draft;
                  if (c.description.trim().isEmpty) {
                    c.description = draft;
                  }
                }
                c.openSafety();
              },
              onSelectIntentCta: (intent) {
                c.activateSuggestedIntent(
                  intent,
                  currentDraftText: _chatInput.text,
                );
              },
              blockedHandlers: {
                for (final a in s.actions)
                  if (!a.enabled) a.id,
              },
              blockedIntentIds: {
                if (!c.capabilities.callbackEnabled) 'REQUEST_CALLBACK',
              },
            ),
          if (c.chatMessagePending)
            _option('Retry previous message', () {
              c.retryChat();
            }),
          _option('Refresh conversation', () {
            c.refreshChat();
          }),
          if (s.linkedTicketId == null)
            _option('Create support request from chat', () {
              c.escalateChatToTicket();
            }),
          _option('Something else', () {
            c.openCategories(preservedDraft: _chatInput.text);
          }),
          _option('Talk to Human', () {
            c.openHuman();
          }),
          _option('Report a safety issue', () {
            c.openSafety();
          }),
        ];

      case CareScreen.chooseContext:
        final combined = <CareContext>[
          ...c.domainContexts,
          for (final o in c.orders)
            if (!c.domainContexts.any(
              (d) => d.entityType == o.entityType && d.entityId == o.entityId,
            ))
              o,
          if (c.chat?.suggestions != null)
            for (final s in c.chat!.suggestions)
              if (!c.domainContexts.any(
                (d) => d.entityType == s.entityType && d.entityId == s.entityId,
              ))
                s,
        ];
        return [
          _note(
            'Select the order, payment, reward, or activity you need help with.',
          ),
          if (combined.isEmpty && !c.busy)
            _note('No linked order or activity items are available.'),
          for (final item in combined)
            _card(
              item.display,
              item.status ?? item.entityType,
              tag: item.entityType,
              onTap: () {
                c.chooseContext(item);
              },
            ),
          _option('My issue is not about an order', () {
            c.chooseContext(null);
          }),
        ];

      case CareScreen.categories:
        final parentId = c.selectedParentCategoryId;
        final visibleCategories = parentId == null
            ? c.categories
                  .where((cat) => cat.parentId == null)
                  .toList(growable: false)
            : c.categories
                  .where((cat) => cat.parentId == parentId)
                  .toList(growable: false);
        final categoriesToShow = visibleCategories.isNotEmpty
            ? visibleCategories
            : c.categories;
        return [
          if (c.selectedContext != null) _contextCard(c.selectedContext!),
          if (c.draftChatQuery != null && c.draftChatQuery!.isNotEmpty)
            _card(
              'Your message',
              c.draftChatQuery!,
              tag: 'PRESERVED QUERY',
            ),
          _note(
            parentId == null
                ? 'Choose the issue that best describes your concern.'
                : 'Select the specific sub-topic for your issue:',
          ),
          if (parentId != null)
            _option('All support categories', () {
              c.clearParentCategory();
            }),
          if (c.categories.isEmpty)
            ..._missing(
              c.busy
                  ? 'Loading categories…'
                  : 'Support categories are unavailable.',
              () {
                c.openCategories(preservedDraft: c.draftChatQuery);
              },
            ),
          for (final cat in categoriesToShow)
            _option(
              cat.label,
              () {
                if (parentId == null) {
                  c.selectParentCategory(cat);
                } else {
                  c.chooseCategory(cat);
                }
              },
              sub: cat.evidenceRequired && !cat.safety
                  ? 'Evidence attachment required'
                  : cat.description,
            ),
          _heading('None of these / Still need help?'),
          _option(
            'Find a product in Shop',
            () {
              final q = (c.draftChatQuery?.trim().isNotEmpty ?? false)
                  ? c.draftChatQuery
                  : (_chatInput.text.trim().isNotEmpty
                        ? _chatInput.text.trim()
                        : null);
              c.openProductDiscovery(query: q);
            },
            sub: 'Browse products without creating a support request',
          ),
          _option(
            c.chat != null
                ? 'Continue in free-text chat'
                : 'Start free-text support chat',
            () {
              if ((c.draftChatQuery?.isNotEmpty ?? false) &&
                  _chatInput.text.trim().isEmpty) {
                _chatInput.text = c.draftChatQuery!;
              }
              c.returnToChatFromFallback();
            },
          ),
          if (c.capabilities.callbackEnabled)
            _option('Request a callback', () {
              c.openHuman(preservedDraft: c.draftChatQuery);
            }),
        ];

      case CareScreen.details:
        final cat = c.selectedCategory;
        return [
          if (cat != null)
            _card(
              cat.label,
              c.selectedContext?.display ?? 'General support',
              tag: 'SELECTED ISSUE',
            ),
          _heading('Tell us what happened'),
          TextFormField(
            key: ValueKey('details-${cat?.id}'),
            initialValue: c.description,
            enabled: !c.busy && !c.ticketPending,
            maxLength: 4000,
            minLines: 4,
            maxLines: 8,
            onChanged: (v) => c.description = v,
            decoration: const InputDecoration(
              hintText: 'Describe your concern…',
            ),
          ),
          if (cat != null)
            for (final field in cat.formFields) ...[
              if ((field.fieldType == 'SELECT' ||
                      field.fieldType == 'SINGLE_SELECT') &&
                  field.options.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: c.dynamicFormValues[field.key],
                  decoration: InputDecoration(
                    labelText: field.required
                        ? '${field.label} *'
                        : field.label,
                  ),
                  items: field.options
                      .map(
                        (opt) => DropdownMenuItem(value: opt, child: Text(opt)),
                      )
                      .toList(),
                  onChanged: c.busy || c.ticketPending
                      ? null
                      : (v) {
                          if (v != null) c.dynamicFormValues[field.key] = v;
                        },
                )
              else
                TextFormField(
                  initialValue: c.dynamicFormValues[field.key] ?? '',
                  enabled: !c.busy && !c.ticketPending,
                  keyboardType: field.fieldType == 'NUMBER'
                      ? TextInputType.number
                      : TextInputType.text,
                  decoration: InputDecoration(
                    labelText: field.required
                        ? '${field.label} *'
                        : field.label,
                    hintText: field.hint,
                  ),
                  onChanged: (v) => c.dynamicFormValues[field.key] = v,
                ),
            ],
          for (final e in c.evidence)
            _card(
              e.name,
              'Scan status: ${e.scanStatus}',
              onTap: c.ticketPending
                  ? null
                  : () {
                      c.removeEvidence(e.id);
                    },
            ),
          _option(
            '+ Add photo or document',
            c.ticketPending
                ? null
                : () {
                    c.openEvidence();
                  },
            sub: (cat?.evidenceRequired ?? false)
                ? 'Required for ${cat?.label}'
                : 'Attach relevant evidence only',
          ),
          if (c.intelligenceController != null)
            CareIntelligenceAssistantCard(
              controller: c.intelligenceController!,
              onSafetyEscalationTap: c.openSafety,
              onSelectCategory: (cat) {
                final match = c.categories.where((x) => x.code == cat.categoryCode).firstOrNull;
                if (match != null) c.chooseCategory(match);
              },
            ),
          _note('Do not include passwords or payment credentials.'),
          _button('Review request', c.review),
        ];

      case CareScreen.review:
        return [
          _note('Check your details before submitting.'),
          if (c.selectedCategory != null)
            _card(
              c.selectedCategory!.label,
              c.selectedContext?.display ?? 'General support',
              tag: 'REQUEST SUMMARY',
            ),
          _card('Description', c.description),
          if (c.dynamicFormValues.isNotEmpty)
            _card(
              'Additional details',
              c.dynamicFormValues.entries
                  .map((e) => '${e.key}: ${e.value}')
                  .join('\n'),
            ),
          _card(
            'Evidence',
            c.evidence.isEmpty
                ? 'No attachment added.'
                : c.evidence
                      .map((e) => '${e.name} · ${e.scanStatus}')
                      .join('\n'),
          ),
          _note(
            'Submitting a complaint does not automatically approve a refund or replacement.',
          ),
          if (c.ticketPending)
            const _Notice(
              'Submission may already have reached the server. Retrying uses the same request identity.',
            ),
          _button(
            c.ticketPending ? 'Retry submission' : 'Confirm and submit',
            () {
              c.submitTicket();
            },
          ),
          _option(
            'Edit details',
            c.ticketPending
                ? null
                : () {
                    c.go(CareScreen.details);
                  },
          ),
        ];

      case CareScreen.received:
        final t = c.activeTicket;
        if (t == null) {
          return [_note('Open My requests to check your submission.')];
        }
        return [
          _card(
            'Support request ${t.number}',
            t.subject,
            tag: t.statusLabel.toUpperCase(),
            filled: true,
          ),
          _heading('Your request has been submitted.'),
          _note('Updates will appear in My requests when available.'),
          _button('View request', () {
            c.openTicket(t.id);
          }),
          _option('Back to Help centre', c.home),
        ];

      case CareScreen.requests:
        return [
          _note('Open and previous support requests.'),
          _option('Refresh requests', () {
            c.refreshRequests();
          }),
          if (c.tickets.isEmpty && c.callbacks.isEmpty && !c.busy)
            _note(
              'No requests are available. Create a request when you need help.',
            ),
          for (final t in c.tickets)
            _card(
              t.subject,
              '${t.number} · ${t.updatedAt}',
              tag: t.statusLabel.toUpperCase(),
              onTap: () {
                c.openTicket(t.id);
              },
            ),
          for (final cb in c.callbacks)
            _card(
              'Callback request',
              '${cb.reference} · ${cb.maskedContact}',
              tag: cb.statusLabel.toUpperCase(),
              onTap: () {
                c.openCallback(cb.id);
              },
            ),
          _button('Start a new request', () {
            c.openCategories();
          }),
        ];

      case CareScreen.ticket:
        final t = c.activeTicket;
        if (t == null) return [_note('Open a request from My requests.')];
        return [
          _note('${t.number} · ${t.subject}'),
          if (t.context != null) _contextCard(t.context!),
          _card(
            t.statusLabel,
            'Last updated: ${t.updatedAt}${t.financialStatus != null ? '\nFinancial status: ${t.financialStatus}' : ''}',
            tag: 'CURRENT STATUS',
            filled: true,
          ),
          if (c.cancellationStatusMessage != null)
            _Notice(c.cancellationStatusMessage!),
          _heading('Updates'),
          if (c.ticketMessages.isEmpty)
            _note('No public messages are available.'),
          for (final msg in c.ticketMessages)
            _Bubble(text: msg.text, customer: msg.fromCustomer),
          if (t.relatedCallbacks.isNotEmpty) ...[
            _heading('Related callbacks'),
            for (final rc in t.relatedCallbacks)
              _card(
                rc.callbackNumber,
                '${rc.statusLabel} · Attempts: ${rc.attemptCount}',
                tag: rc.status,
                onTap: () => c.openCallback(rc.id),
              ),
          ],
          _option('Refresh request', () {
            c.refreshTicket();
          }),
          if (t.status != 'CLOSED') ...[
            _option('Send a message or evidence', () {
              c.go(CareScreen.ticketConversation);
            }),
            if (t.canCancelOrder)
              _option('Request order cancellation', () {
                _cancelOrderDialog();
              }),
            _option('Request a callback', () {
              c.openHuman();
            }),
          ],
          if (t.resolved)
            _option('View resolution & feedback', () {
              c.go(CareScreen.resolution);
            }),
          _button('Back to My requests', () {
            c.openRequests();
          }),
        ];

      case CareScreen.ticketConversation:
        return [
          _note(c.activeTicket?.number ?? 'Support request'),
          for (final msg in c.ticketMessages)
            _Bubble(text: msg.text, customer: msg.fromCustomer),
          if (c.ticketMessages.isEmpty) _note('No public messages yet.'),
          if (c.ticketMessagePending)
            _option('Retry previous message', () {
              c.sendTicketMessage(c.pendingTicketMessage!);
            }),
          _option('Refresh messages', () {
            c.refreshTicket();
          }),
          _option('Add evidence', () {
            c.openEvidence(forTicket: true);
          }),
        ];

      case CareScreen.resolution:
        final t = c.activeTicket;
        if (t == null) return [_note('Resolution is unavailable.')];
        return [
          _card(
            t.statusLabel,
            '${t.number} · ${t.subject}',
            tag: 'REQUEST STATUS',
          ),
          for (final msg in c.ticketMessages.where((m) => !m.fromCustomer))
            _Bubble(text: msg.text),
          if (t.resolved) ...[
            if (t.status == 'RESOLVED')
              _button('Yes, this is resolved', () {
                c.respondToResolution(true);
              }),
            _option('I still need help', () {
              _disputeDialog();
            }),
            if (c.existingFeedback.isEmpty)
              _option('Rate your experience', () {
                c.go(CareScreen.feedback);
              })
            else
              _card(
                'Feedback submitted (${c.existingFeedback.first.score}/5)',
                c.existingFeedback.first.comment ?? 'Thank you for rating.',
                tag: 'FEEDBACK',
              ),
          ],
          _note('Feedback is separate from confirming resolution.'),
        ];

      case CareScreen.feedback:
        return [
          _note('How was your support experience?'),
          RadioGroup<int>(
            groupValue: c.feedbackScore,
            onChanged: c.busy || c.feedbackPending
                ? (_) {}
                : (v) {
                    if (v != null) setState(() => c.feedbackScore = v);
                  },
            child: Column(
              children: [
                for (final entry in const [
                  (5, 'Very satisfied'),
                  (4, 'Satisfied'),
                  (3, 'Neutral'),
                  (2, 'Dissatisfied'),
                  (1, 'Very dissatisfied'),
                ])
                  RadioListTile<int>(title: Text(entry.$2), value: entry.$1),
              ],
            ),
          ),
          TextFormField(
            initialValue: c.feedbackComment,
            maxLength: 2000,
            enabled: !c.busy && !c.feedbackPending,
            minLines: 2,
            maxLines: 4,
            onChanged: (v) => c.feedbackComment = v,
            decoration: const InputDecoration(
              labelText: 'Additional feedback (optional)',
            ),
          ),
          _button(c.feedbackPending ? 'Retry feedback' : 'Submit feedback', () {
            c.submitFeedback();
          }),
        ];

      case CareScreen.feedbackDone:
        return [
          _card(
            'Feedback received',
            'Your support experience has been recorded.',
          ),
          _button('Back to My requests', () {
            c.openRequests();
          }),
          _option('Return to Help centre', c.home),
        ];

      case CareScreen.safety:
        return [
          const _Notice(
            'Stop using the product if you suspect it is unsafe. If you need urgent medical help, seek appropriate medical care.',
            danger: true,
          ),
          _note(
            'You can submit a safety concern without an attachment. Do not wait for a callback.',
          ),
          if (c.selectedContext != null) _contextCard(c.selectedContext!),
          TextFormField(
            initialValue: c.description,
            enabled: !c.busy && !c.ticketPending,
            maxLength: 4000,
            minLines: 3,
            maxLines: 6,
            onChanged: (v) => c.description = v,
            decoration: const InputDecoration(
              hintText: 'Describe what happened (if you can)',
            ),
          ),
          _option(
            'Add photo or batch details',
            c.ticketPending
                ? null
                : () {
                    c.openEvidence();
                  },
          ),
          for (final e in c.evidence)
            _card(e.name, 'Scan status: ${e.scanStatus}'),
          _button(
            c.ticketPending ? 'Retry safety concern' : 'Submit safety concern',
            () {
              c.submitTicket(urgent: true);
            },
          ),
        ];

      case CareScreen.evidence:
        return [
          _note('Attach a relevant file to your request.'),
          _option('Take a photo', () {
            c.pickEvidence(CarePickerSource.camera);
          }),
          _option('Choose from gallery', () {
            c.pickEvidence(CarePickerSource.gallery);
          }),
          _option('Choose a document', () {
            c.pickEvidence(CarePickerSource.document);
          }),
          _note('JPEG, PNG, WebP or PDF · up to 25 MB.'),
          _option('Continue without attachment', c.back),
        ];

      case CareScreen.evidencePreview:
        final f = c.selectedFile;
        if (f == null) {
          return [
            _note('No file selected.'),
            _option('Choose another file', c.back),
          ];
        }
        return [
          _card(
            f.name,
            '${(f.bytes.length / 1024).toStringAsFixed(1)} KB · ${f.mimeType}',
            tag: 'SELECTED FILE',
          ),
          if (f.mimeType.startsWith('image/'))
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.memory(
                f.bytes,
                height: 180,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('Preview unavailable'),
              ),
            ),
          if (c.intelligenceController != null)
            CareIntelligenceAssistantCard(
              controller: c.intelligenceController!,
              onSafetyEscalationTap: c.openSafety,
              onRetakeRequested: () => c.openEvidence(forTicket: c.activeTicket != null),
            ),
          _note(
            'Files are verified by the backend. Upload success does not mean the file has passed security scanning.',
          ),
          _button('Attach file', () {
            c.uploadEvidence();
          }),
          _option('Cancel and choose another file', c.back),
        ];

      case CareScreen.human:
        final nextDay = c.capabilities.nextWorkingDayIso;
        final hrsLabel =
            '${c.capabilities.callbackOpeningTime}–${c.capabilities.callbackClosingTime} ${c.capabilities.callbackOperatingTimezone}';
        final cbDetail = c.capabilitiesLoadFailed
            ? 'Unable to verify callback slot availability right now. Tap retry or continue with free-text support.'
            : c.capabilities.callbackEnabled
            ? (c.capabilities.callbackWithinOperatingHours
                  ? 'Operating hours: $hrsLabel. Preferred windows are advisory and not a confirmed appointment.'
                  : 'Currently outside operating hours ($hrsLabel)${nextDay != null ? '; requests queue for $nextDay' : ''}. Urgent P0 safety remains unblocked.')
            : 'Callback requests are currently unavailable.';
        return [
          if (c.advisory != null) _Notice(c.advisory!),
          if (c.capabilitiesLoadFailed)
            const _Notice(
              'Live callback availability failed to load. Retry below or continue in chat.',
            ),
          _note('Choose how you would like to get assistance.'),
          _card(
            'Request a callback',
            cbDetail,
            tag: c.capabilitiesLoadFailed
                ? 'UNAVAILABLE'
                : (c.capabilities.callbackEnabled
                      ? 'AVAILABLE'
                      : 'CURRENTLY UNAVAILABLE'),
            filled: true,
          ),
          if (c.capabilitiesLoadFailed)
            _button('Retry availability', () {
              c.openHuman();
            })
          else
            _button(
              'Request a callback',
              c.capabilities.callbackEnabled ? c.openCallbackForm : null,
            ),
          _card(
            'Live chat with an agent',
            'Live-agent chat is not enabled at launch. Request a callback instead.',
            tag: 'FUTURE CAPABILITY',
            onTap: () {
              c.tryLiveAgentChat();
            },
          ),
          _option('Continue automated chat', () {
            c.openChat();
          }),
          _option('Report a safety issue', () {
            c.openSafety();
          }),
        ];

      case CareScreen.callbackForm:
        final dates = c.capabilities.availableDates;
        final activeDate =
            c.selectedCallbackDate ??
            (dates.isNotEmpty ? dates.first : c.capabilities.nextWorkingDayIso);
        final dateSlots = activeDate != null
            ? c.capabilities.selectableOptionsForDate(activeDate)
            : const <CareCallbackSlot>[];
        return [
          _note('We will use your verified account contact to follow up.'),
          if (!c.capabilities.callbackWithinOperatingHours)
            _Notice(
              'Outside operating hours (${c.capabilities.callbackOpeningTime}–${c.capabilities.callbackClosingTime} ${c.capabilities.callbackOperatingTimezone}). Choose an upcoming eligible date${c.capabilities.nextWorkingDayIso != null ? ' starting ${c.capabilities.nextWorkingDayIso}' : ''}.',
            ),
          _card(
            'Contact number',
            c.contact?.maskedNumber ??
                'No verified contact reference found. Update your account phone number first.',
            tag: 'VERIFIED CONTACT',
            filled: true,
          ),
          if (dates.isNotEmpty) ...[
            _heading('Eligible working date (${c.capabilities.callbackOperatingTimezone})'),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: dates
                  .map(
                    (d) => ChoiceChip(
                      label: Text(d),
                      selected: activeDate == d,
                      onSelected: c.busy || c.callbackPending
                          ? null
                          : (_) => setState(() => c.selectCallbackDate(d)),
                    ),
                  )
                  .toList(),
            ),
          ],
          _heading('Preferred callback window (${c.callbackTimezone})'),
          if (dateSlots.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: dateSlots
                  .map(
                    (slot) => ChoiceChip(
                      label: Text(
                        slot.available
                            ? slot.label
                            : '${slot.label} (${slot.unavailableReason == 'CAPACITY_FULL' ? 'Full' : 'Unavailable'})',
                      ),
                      selected: c.selectedCallbackSlot?.slotId == slot.slotId,
                      onSelected: (c.busy || c.callbackPending || !slot.available)
                          ? null
                          : (_) => setState(() => c.selectCallbackSlot(slot)),
                    ),
                  )
                  .toList(),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: CallbackPreference.values
                  .map(
                    (p) => ChoiceChip(
                      label: Text(p.label),
                      selected: c.callbackPreference == p,
                      onSelected: c.busy || c.callbackPending
                          ? null
                          : (_) => setState(() => c.callbackPreference = p),
                    ),
                  )
                  .toList(),
            ),
          if (c.capabilities.callbackHolidays.isNotEmpty)
            _note('Holidays excluded: ${c.capabilities.callbackHolidays.join(', ')}'),
          if (c.callbackContext != null) _contextCard(c.callbackContext!),
          if (c.callbackTicketId != null)
            _card('Existing request', c.callbackTicketId!),
          TextFormField(
            initialValue: c.callbackDetails,
            enabled: !c.busy && !c.callbackPending,
            maxLength: 1000,
            minLines: 3,
            maxLines: 5,
            onChanged: (v) => c.callbackDetails = v,
            decoration: const InputDecoration(
              labelText: 'What do you need help with?',
            ),
          ),
          CheckboxListTile(
            value: c.callbackConsent,
            title: const Text('I agree to be contacted about this request.'),
            contentPadding: EdgeInsets.zero,
            onChanged: c.busy || c.callbackPending
                ? null
                : (v) => setState(() => c.callbackConsent = v ?? false),
          ),
          _note('Your preferred time window is advisory and is not a confirmed appointment.'),
          if (c.callbackPending)
            const _Notice('Retry uses the same callback request identity.'),
          _button(
            c.callbackPending
                ? 'Retry callback request'
                : 'Submit callback request',
            c.contact != null && (c.callbackConsent || c.callbackPending)
                ? () {
                    c.submitCallback();
                  }
                : null,
          ),
          _option('Back to support options', c.back),
        ];

      case CareScreen.callbackReceived:
        final cb = c.activeCallback;
        if (cb == null) {
          return [_note('Open My requests to check your callback.')];
        }
        return [
          _card(
            'Callback request ${cb.reference}',
            'Preferred window: ${cb.preference.label} · ${cb.timezone}',
            tag: cb.statusLabel.toUpperCase(),
            filled: true,
          ),
          _note(
            'Your callback request has been recorded. A callback appointment time has not been confirmed.',
          ),
          _button('Track callback request', () {
            c.openCallback(cb.id);
          }),
          _option('Return to Help centre', c.home),
        ];

      case CareScreen.callbackTracking:
        final cb = c.activeCallback;
        if (cb == null) return [_note('Callback status unavailable.')];
        return [
          if (c.advisory != null) _Notice(c.advisory!),
          _note(cb.reference),
          _card(
            cb.statusLabel,
            cb.confirmedAppointment != null
                ? 'Confirmed appointment: ${cb.confirmedAppointment}'
                : cb.assignedAgentId != null
                ? 'Assigned to support team · Preferred window remains advisory.'
                : 'No confirmed callback appointment yet.',
            tag: cb.status,
            filled: true,
          ),
          if (cb.legacyOutOfHours && cb.canModify)
            const _Notice(
              'This callback was booked under previous operating hours. Please reschedule into an active 9 AM–6 PM IST window.',
            ),
          _card(
            'Contact & preference',
            '${cb.maskedContact} · ${cb.preference.label} (${cb.timezone})\nAttempts recorded: ${cb.attemptCount}${cb.lastAttemptOutcome != null ? ' (Last: ${CareCallbackHistoryEntry.safeOutcomeLabel(cb.lastAttemptOutcome)})' : ''}',
          ),
          if (cb.nextUpdate != null)
            _card('Target follow-up SLA', cb.nextUpdate!),
          if (cb.history.any((h) => h.isCustomerVisible)) ...[
            _heading('Attempt & status history'),
            for (final h in cb.history.where((h) => h.isCustomerVisible))
              _card(
                h.customerDisplayTitle,
                '${h.occurredAt}${h.attemptOutcome != null ? ' · ${CareCallbackHistoryEntry.safeOutcomeLabel(h.attemptOutcome)}' : ''}',
                tag: h.toStatus,
              ),
          ],
          if (cb.canModify) ...[
            _option('Reschedule preferred window', () {
              _rescheduleCallbackDialog(cb);
            }),
            _option('Cancel callback request', () {
              _cancelCallbackDialog();
            }),
          ],
          if (cb.ticketId != null)
            _option('View linked support request', () {
              c.openTicket(cb.ticketId!);
            }),
          _option('Refresh callback status', () {
            c.openCallback(cb.id);
          }),
          _button('Back to My requests', () {
            c.openRequests();
          }),
          _option('Continue automated support', () {
            c.openChat();
          }),
        ];

      case CareScreen.knowledge:
        return [
          TextFormField(
            initialValue: c.query,
            onChanged: (v) => c.query = v,
            onFieldSubmitted: (_) => c.searchKnowledge(),
            decoration: const InputDecoration(
              hintText: 'Search help articles',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          _button('Search', () {
            c.searchKnowledge();
          }),
          if (c.articles.isEmpty && !c.busy)
            _note('No matching articles are available.'),
          for (final a in c.articles)
            _card(
              a.title,
              a.summary,
              onTap: () {
                c.openArticle(a.slug);
              },
            ),
          _option('Chat with support', () {
            c.openChat();
          }),
        ];

      case CareScreen.article:
        final a = c.activeArticle;
        return [
          if (a != null) ...[
            _heading(a.title),
            Text(a.body, style: const TextStyle(fontSize: 15, height: 1.5)),
          ],
          _button('Still need help?', () {
            c.openChat();
          }),
        ];
    }
  }

  Future<void> _disputeDialog() async {
    final text = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tell us what is unresolved'),
        content: TextField(
          controller: text,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, text.text.trim()),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    text.dispose();
    if (mounted && reason != null) {
      await c.respondToResolution(false, reason: reason);
    }
  }

  Future<void> _cancelOrderDialog() async {
    final text = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Request order cancellation'),
        content: TextField(
          controller: text,
          maxLength: 300,
          minLines: 2,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Reason for cancellation request',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, text.text.trim()),
            child: const Text('Submit request'),
          ),
        ],
      ),
    );
    text.dispose();
    if (mounted && reason != null) {
      await c.submitOrderCancellation(reason);
    }
  }

  Future<void> _rescheduleCallbackDialog(CareCallback cb) async {
    final liveSlots = [
      ...c.capabilities.eligibleSlots.where((s) => s.available),
      if (c.capabilities.anyAvailableSupported)
        ...c.capabilities.anyAvailableOptions.where((s) => s.available),
    ];
    if (liveSlots.isNotEmpty) {
      var pickedSlot =
          liveSlots
              .where((s) => s.slotId == cb.preferredSlotId)
              .firstOrNull ??
          liveSlots.first;
      final confirmedSlot = await showDialog<CareCallbackSlot>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('Reschedule callback window'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final slot in liveSlots.take(12))
                    RadioListTile<String>(
                      value: slot.slotId,
                      groupValue: pickedSlot.slotId,
                      title: Text('${slot.dateLocal} · ${slot.label}'),
                      onChanged: (_) => setLocal(() => pickedSlot = slot),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, pickedSlot),
                child: const Text('Save window'),
              ),
            ],
          ),
        ),
      );
      if (mounted && confirmedSlot != null) {
        await c.rescheduleActiveCallback(
          confirmedSlot.asPreference,
          slot: confirmedSlot,
        );
      }
      return;
    }

    var picked = cb.preference;
    final confirmed = await showDialog<CallbackPreference>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Reschedule callback window'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioGroup<CallbackPreference>(
                groupValue: picked,
                onChanged: (v) {
                  if (v != null) setLocal(() => picked = v);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final pref in CallbackPreference.values)
                      RadioListTile<CallbackPreference>(
                        value: pref,
                        title: Text(pref.label),
                      ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, picked),
              child: const Text('Save window'),
            ),
          ],
        ),
      ),
    );
    if (mounted && confirmed != null) {
      await c.rescheduleActiveCallback(confirmed);
    }
  }

  Future<void> _cancelCallbackDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel callback request?'),
        content: const Text(
          'Your linked support ticket remains open if you still need help.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel callback'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await c.cancelActiveCallback();
    }
  }

  Widget _composer(bool ticket) {
    final input = ticket ? _ticketInput : _chatInput;
    final pending = ticket ? c.ticketMessagePending : c.chatMessagePending;
    final canSend =
        !c.busy &&
        !pending &&
        (ticket
            ? c.activeTicket != null && c.activeTicket!.status != 'CLOSED'
            : c.chat != null && !c.chat!.awaitsConfirmation);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: CareTheme.border),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            children: [
              TextField(
                controller: input,
                enabled: canSend,
                minLines: 1,
                maxLines: 4,
                maxLength: ticket ? 10000 : 4000,
                decoration: const InputDecoration(
                  hintText: 'Type your message…',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  counterText: '',
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextButton(
                      onPressed: c.busy
                          ? null
                          : () {
                              if (ticket) {
                                c.openEvidence(forTicket: true);
                              } else {
                                c.openEvidence();
                              }
                            },
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '+ Attach file',
                          style: TextStyle(
                            color: CareTheme.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: TextButton(
                      onPressed: canSend
                          ? () async {
                              final value = input.text;
                              if (value.trim().isEmpty) return;
                              if (ticket) {
                                await c.sendTicketMessage(value);
                              } else {
                                await c.sendChat(value);
                              }
                              if (mounted && c.valid && c.error == null) {
                                input.clear();
                              }
                              if (mounted && _scroll.hasClients) {
                                _scroll.animateTo(
                                  _scroll.position.maxScrollExtent,
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOut,
                                );
                              }
                            }
                          : null,
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Send  ›',
                          style: TextStyle(
                            color: CareTheme.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.label, this.subtitle, this.onTap});

  final String label;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: CareTheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: onTap == null ? CareTheme.muted : CareTheme.ink,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: CareTheme.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: CareTheme.muted),
          ],
        ),
      ),
    ),
  );
}

class _CareCard extends StatelessWidget {
  const _CareCard({
    required this.title,
    required this.detail,
    this.tag,
    this.onTap,
    this.filled = false,
  });

  final String title;
  final String detail;
  final String? tag;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) => Material(
    color: filled ? CareTheme.pale : Colors.white,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: CareTheme.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tag != null) ...[
              Text(
                tag!,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: CareTheme.accent,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              style: const TextStyle(
                fontSize: 14,
                color: CareTheme.muted,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, this.customer = false});

  final String text;
  final bool customer;

  @override
  Widget build(BuildContext context) => Align(
    alignment: customer ? Alignment.centerRight : Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: customer ? 283 : 331),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: customer ? CareTheme.pale : CareTheme.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Text(text, style: const TextStyle(fontSize: 15, height: 1.35)),
        ),
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice(this.message, {this.danger = false, this.onDismiss});

  final String message;
  final bool danger;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: danger ? CareTheme.dangerSurface : CareTheme.surface,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              fontSize: 14,
              color: danger ? CareTheme.danger : CareTheme.muted,
            ),
          ),
        ),
        if (onDismiss != null)
          IconButton(
            tooltip: 'Dismiss',
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    ),
  );
}
