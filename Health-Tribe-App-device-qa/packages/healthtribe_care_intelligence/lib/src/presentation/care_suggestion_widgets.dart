import 'package:flutter/material.dart';

import '../models/analysis_status.dart';
import '../models/context_models.dart';
import '../models/entity_models.dart';
import '../models/image_quality_models.dart';
import '../models/intent_models.dart';
import '../models/safety_models.dart';
import 'care_intelligence_controller.dart';

/// Visual tokens matching `Health-Tribe-App-integration/lib/features/customer_support/presentation/care_theme.dart`.
class CareIntelligenceUiPalette {
  const CareIntelligenceUiPalette._();

  static const Color primary = Color(0xFF14AE5C);
  static const Color ink = Color(0xFF182620);
  static const Color mutedInk = Color(0xFF4F6058);
  static const Color surface = Color(0xFFF6FAF7);
  static const Color warningBg = Color(0xFFFFF8E6);
  static const Color warningBorder = Color(0xFFE0A800);
  static const Color safetyBg = Color(0xFFFFEFEF);
  static const Color safetyBorder = Color(0xFFD93025);
}

/// Non-intrusive inline assistant panel rendering advisory ML Kit / NLP
/// suggestions inside existing Health Tribe Customer Care screens.
///
/// Strictly advisory: never auto-submits messages, tickets, or refunds,
/// and always exposes "Continue without smart suggestions".
class CareIntelligenceAssistantCard extends StatelessWidget {
  const CareIntelligenceAssistantCard({
    super.key,
    required this.controller,
    this.onSafetyEscalationTap,
    this.onConfirmEntity,
    this.onSelectContext,
    this.onSelectCategory,
    this.onSelectIntentCta,
    this.onClarificationSelected,
    this.onRetakeRequested,
    this.onContinueWithoutMl,
    this.enabledHandlers,
    this.blockedHandlers,
    this.blockedIntentIds,
    this.publishedCategoryCodes,
  });

  final CareIntelligenceController controller;
  final VoidCallback? onSafetyEscalationTap;
  final ValueChanged<CandidateEntity>? onConfirmEntity;
  final ValueChanged<AuthorizedContextRecord>? onSelectContext;
  final ValueChanged<CategorySuggestion>? onSelectCategory;
  final ValueChanged<CandidateIntent>? onSelectIntentCta;
  final ValueChanged<String>? onClarificationSelected;
  final VoidCallback? onRetakeRequested;
  final VoidCallback? onContinueWithoutMl;
  final Set<String>? enabledHandlers;
  final Set<String>? blockedHandlers;
  final Set<String>? blockedIntentIds;
  final Set<String>? publishedCategoryCodes;

  @override
  Widget build(BuildContext context) {
    if (!controller.isMasterEnabled) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isMasterEnabled || controller.mlAssistDismissed) {
          return const SizedBox.shrink();
        }
        if (controller.isAnalyzing) {
          return const CareAnalysisLoadingCard();
        }
        final result = controller.latestResult;
        if (result == null) {
          return const SizedBox.shrink();
        }

        final children = <Widget>[];

        if (result.safetyHint.triggered) {
          children.add(
            CareSafetyEscalationBanner(
              safetyHint: result.safetyHint,
              onEscalate: onSafetyEscalationTap,
            ),
          );
        }

        if (result.status == AnalysisStatus.unsupportedInput ||
            result.degradedCapabilities.contains(
              'scanned_pdf_ocr_renderer_unavailable',
            )) {
          children.add(
            CareUnsupportedDocumentBanner(
              message:
                  result.errorMessage ??
                  'We could not automatically read this document, but you can still attach it and continue manually.',
            ),
          );
        }

        if (result.imageQuality != null &&
            result.imageQuality!.advisorySuggestions.isNotEmpty) {
          children.add(
            CareImageRetakeAdvisoryCard(
              assessment: result.imageQuality!,
              onRetake: onRetakeRequested,
            ),
          );
        }

        final contextVal = result.contextValidation;
        if (contextVal != null &&
            (contextVal.outcome == ContextValidationOutcome.multipleMatches ||
                contextVal.outcome ==
                    ContextValidationOutcome.conflictingContext) &&
            contextVal.matches.isNotEmpty) {
          children.add(
            CareMultipleOrderSelectorCard(
              matches: contextVal.matches,
              selectedRecord: controller.confirmedContextRecord,
              conflictMessage: contextVal.conflictDetails,
              onSelect: (record) {
                controller.selectContextRecord(record);
                onSelectContext?.call(record);
              },
            ),
          );
        }

        final entities = result.entityResult?.entities ?? const [];
        final referenceEntities = entities
            .where(
              (e) =>
                  e.entityType != CareEntityType.batchLotNumber &&
                  e.entityType != CareEntityType.expiryDate &&
                  e.entityType != CareEntityType.manufacturingDate &&
                  e.entityType != CareEntityType.bestBeforeInfo &&
                  e.entityType != CareEntityType.currency,
            )
            .toList(growable: false);

        if (referenceEntities.isNotEmpty) {
          children.add(
            CareDetectedReferenceCard(
              entities: referenceEntities,
              isConfirmed: controller.isEntityConfirmed,
              onConfirm: (entity) {
                controller.confirmEntity(entity);
                onConfirmEntity?.call(entity);
              },
            ),
          );
        }

        final batchExpiryEntities = entities
            .where(
              (e) =>
                  e.entityType == CareEntityType.batchLotNumber ||
                  e.entityType == CareEntityType.expiryDate ||
                  e.entityType == CareEntityType.manufacturingDate ||
                  e.entityType == CareEntityType.bestBeforeInfo,
            )
            .toList(growable: false);

        if (batchExpiryEntities.isNotEmpty) {
          children.add(
            CareBatchExpiryConfirmationCard(
              entities: batchExpiryEntities,
              hasMultipleExpiries:
                  result.entityResult?.hasMultipleExpiryCandidates ?? false,
              isConfirmed: controller.isEntityConfirmed,
              onConfirm: (entity) {
                controller.confirmEntity(entity);
                onConfirmEntity?.call(entity);
              },
            ),
          );
        }

        final rankedCtas =
            result.intentResult?.topRankedCtas(
              maxCount: 5,
              enabledHandlers: enabledHandlers,
              blockedHandlers: blockedHandlers,
              blockedIntentIds: blockedIntentIds,
              publishedCategoryCodes: publishedCategoryCodes,
            ) ??
            const <CandidateIntent>[];
        final categories = result.categoryResult?.suggestions ?? const [];
        if (rankedCtas.isNotEmpty && !result.safetyHint.triggered) {
          children.add(
            CareSuggestedIntentCtasCard(
              ctas: rankedCtas,
              selectedCategoryCode: controller.confirmedCategory?.categoryCode,
              onSelectCta: (intent) {
                final validated = controller.selectIntentCta(intent);
                if (validated == null) return;
                onSelectIntentCta?.call(validated);
                if (onSelectCategory != null) {
                  for (final cat in categories) {
                    if (cat.categoryCode == validated.suggestedCategoryCode) {
                      onSelectCategory!(cat);
                      break;
                    }
                  }
                }
              },
            ),
          );
        } else if (categories.isNotEmpty && !result.safetyHint.triggered) {
          children.add(
            CareSuggestedCategoriesCard(
              suggestions: categories,
              selected: controller.confirmedCategory,
              onSelect: (cat) {
                controller.selectCategory(cat);
                onSelectCategory?.call(cat);
              },
            ),
          );
        }

        final clarificationPrompt =
            result.languageResult?.clarificationPrompt ??
            ((result.intentResult?.isAmbiguous ?? false)
                ? 'Please clarify what you need help with:'
                : null);
        final clarificationOpts =
            result.intentResult?.clarificationOptions ?? const [];
        if (clarificationPrompt != null || clarificationOpts.isNotEmpty) {
          children.add(
            CareAmbiguityClarificationCard(
              prompt:
                  clarificationPrompt ?? 'Please choose the closest option:',
              options: clarificationOpts,
              onSelectOption: onClarificationSelected,
            ),
          );
        }

        if (children.isEmpty) {
          return const SizedBox.shrink();
        }

        children.add(
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                controller.continueWithoutMlAssistance();
                onContinueWithoutMl?.call();
              },
              child: const Text('Continue without smart suggestions'),
            ),
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children
              .map(
                (w) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: w,
                ),
              )
              .toList(growable: false),
        );
      },
    );
  }
}

class CareAnalysisLoadingCard extends StatelessWidget {
  const CareAnalysisLoadingCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareIntelligenceUiPalette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: CareIntelligenceUiPalette.primary.withValues(alpha: 0.3),
        ),
      ),
      child: const Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: CareIntelligenceUiPalette.primary,
            ),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'Checking details on-device to save you typing...',
              style: TextStyle(
                color: CareIntelligenceUiPalette.ink,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CareSafetyEscalationBanner extends StatelessWidget {
  const CareSafetyEscalationBanner({
    super.key,
    required this.safetyHint,
    this.onEscalate,
  });

  final SafetyEscalationHint safetyHint;
  final VoidCallback? onEscalate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareIntelligenceUiPalette.safetyBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CareIntelligenceUiPalette.safetyBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: CareIntelligenceUiPalette.safetyBorder,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Urgent Product Safety Support Recommended',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: CareIntelligenceUiPalette.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            safetyHint.medicalDisclaimer,
            style: const TextStyle(
              fontSize: 12.5,
              color: CareIntelligenceUiPalette.ink,
            ),
          ),
          if (onEscalate != null) ...[
            const SizedBox(height: 10),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: CareIntelligenceUiPalette.safetyBorder,
                foregroundColor: Colors.white,
              ),
              onPressed: onEscalate,
              child: const Text('Report Urgent Safety Issue (P0)'),
            ),
          ],
        ],
      ),
    );
  }
}

class CareDetectedReferenceCard extends StatelessWidget {
  const CareDetectedReferenceCard({
    super.key,
    required this.entities,
    required this.isConfirmed,
    required this.onConfirm,
  });

  final List<CandidateEntity> entities;
  final bool Function(CandidateEntity) isConfirmed;
  final ValueChanged<CandidateEntity> onConfirm;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Detected reference (unverified suggestion)',
      subtitle:
          'We found details in your message or image. Please confirm before using:',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: entities
            .map((e) {
              final confirmed = isConfirmed(e);
              final label = e.redactedDisplay ?? e.normalizedValue;
              return FilterChip(
                selected: confirmed,
                selectedColor: CareIntelligenceUiPalette.primary.withValues(
                  alpha: 0.18,
                ),
                label: Text('${e.entityType.wireValue}: $label'),
                onSelected: (_) => onConfirm(e),
              );
            })
            .toList(growable: false),
      ),
    );
  }
}

class CareMultipleOrderSelectorCard extends StatelessWidget {
  const CareMultipleOrderSelectorCard({
    super.key,
    required this.matches,
    this.selectedRecord,
    this.conflictMessage,
    required this.onSelect,
  });

  final List<ContextValidationMatch> matches;
  final AuthorizedContextRecord? selectedRecord;
  final String? conflictMessage;
  final ValueChanged<AuthorizedContextRecord> onSelect;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Select matching order or record',
      subtitle:
          conflictMessage ??
          'Multiple records matched. Choose the one you need help with:',
      child: Column(
        children: matches
            .map((m) {
              final isSelected = selectedRecord?.entityId == m.record.entityId;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  isSelected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: CareIntelligenceUiPalette.primary,
                ),
                title: Text(m.record.displayLabel),
                subtitle: m.record.statusLabel != null
                    ? Text(m.record.statusLabel!)
                    : null,
                onTap: () => onSelect(m.record),
              );
            })
            .toList(growable: false),
      ),
    );
  }
}

class CareSuggestedIntentCtasCard extends StatelessWidget {
  const CareSuggestedIntentCtasCard({
    super.key,
    required this.ctas,
    this.selectedCategoryCode,
    required this.onSelectCta,
  });

  final List<CandidateIntent> ctas;
  final String? selectedCategoryCode;
  final ValueChanged<CandidateIntent> onSelectCta;

  @override
  Widget build(BuildContext context) {
    final visibleCtas = ctas.take(5).toList(growable: false);
    if (visibleCtas.isEmpty) {
      return const SizedBox.shrink();
    }
    return _SectionCard(
      title: 'How can we help right now?',
      subtitle:
          'Choose a suggested option below, keep typing, or tap Something else:',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < visibleCtas.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _IntentCtaButton(
              intent: visibleCtas[i],
              selected:
                  selectedCategoryCode == visibleCtas[i].suggestedCategoryCode,
              onPressed: () => onSelectCta(visibleCtas[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _IntentCtaButton extends StatelessWidget {
  const _IntentCtaButton({
    required this.intent,
    required this.selected,
    required this.onPressed,
  });

  final CandidateIntent intent;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        backgroundColor: selected
            ? CareIntelligenceUiPalette.primary.withValues(alpha: 0.14)
            : Colors.white,
        side: BorderSide(
          color: selected
              ? CareIntelligenceUiPalette.primary
              : CareIntelligenceUiPalette.ink.withValues(alpha: 0.16),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  intent.effectiveCtaLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    color: CareIntelligenceUiPalette.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  intent.requiresConfirmation
                      ? 'Starts guided confirmation · review before submitting'
                      : 'Check details with your verified support context',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: CareIntelligenceUiPalette.mutedInk,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right,
            size: 18,
            color: CareIntelligenceUiPalette.mutedInk,
          ),
        ],
      ),
    );
  }
}

class CareSuggestedCategoriesCard extends StatelessWidget {
  const CareSuggestedCategoriesCard({
    super.key,
    required this.suggestions,
    this.selected,
    required this.onSelect,
  });

  final List<CategorySuggestion> suggestions;
  final CategorySuggestion? selected;
  final ValueChanged<CategorySuggestion> onSelect;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Suggested issue category',
      subtitle: 'Tap to pre-select a category, or choose manually:',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: suggestions
            .take(3)
            .map((cat) {
              final isSel = selected?.categoryCode == cat.categoryCode;
              return ChoiceChip(
                selected: isSel,
                selectedColor: CareIntelligenceUiPalette.primary.withValues(
                  alpha: 0.2,
                ),
                label: Text(cat.displayName),
                onSelected: (_) => onSelect(cat),
              );
            })
            .toList(growable: false),
      ),
    );
  }
}

class CareAmbiguityClarificationCard extends StatelessWidget {
  const CareAmbiguityClarificationCard({
    super.key,
    required this.prompt,
    required this.options,
    this.onSelectOption,
  });

  final String prompt;
  final List<String> options;
  final ValueChanged<String>? onSelectOption;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Need a quick clarification',
      subtitle: prompt,
      child: options.isEmpty
          ? const SizedBox.shrink()
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: options
                  .map(
                    (opt) => ActionChip(
                      label: Text(opt),
                      onPressed: onSelectOption == null
                          ? null
                          : () => onSelectOption!(opt),
                    ),
                  )
                  .toList(growable: false),
            ),
    );
  }
}

class CareBatchExpiryConfirmationCard extends StatelessWidget {
  const CareBatchExpiryConfirmationCard({
    super.key,
    required this.entities,
    required this.hasMultipleExpiries,
    required this.isConfirmed,
    required this.onConfirm,
  });

  final List<CandidateEntity> entities;
  final bool hasMultipleExpiries;
  final bool Function(CandidateEntity) isConfirmed;
  final ValueChanged<CandidateEntity> onConfirm;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: hasMultipleExpiries
          ? 'Multiple expiry dates found'
          : 'Confirm batch & expiry details',
      subtitle: hasMultipleExpiries
          ? 'We found more than one possible expiry date. Select the right one or enter it manually:'
          : 'Please confirm the extracted batch/expiry values:',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: entities
            .map((e) {
              return FilterChip(
                selected: isConfirmed(e),
                label: Text('${e.entityType.wireValue}: ${e.normalizedValue}'),
                onSelected: (_) => onConfirm(e),
              );
            })
            .toList(growable: false),
      ),
    );
  }
}

class CareImageRetakeAdvisoryCard extends StatelessWidget {
  const CareImageRetakeAdvisoryCard({
    super.key,
    required this.assessment,
    this.onRetake,
  });

  final ImageQualityAssessment assessment;
  final VoidCallback? onRetake;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareIntelligenceUiPalette.warningBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CareIntelligenceUiPalette.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Optional photo clarity tip',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: CareIntelligenceUiPalette.ink,
            ),
          ),
          const SizedBox(height: 4),
          ...assessment.advisorySuggestions.map(
            (s) => Text(
              '• $s',
              style: const TextStyle(
                fontSize: 12.5,
                color: CareIntelligenceUiPalette.ink,
              ),
            ),
          ),
          if (onRetake != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: onRetake,
              child: const Text('Retake photo (optional)'),
            ),
          ],
        ],
      ),
    );
  }
}

class CareUnsupportedDocumentBanner extends StatelessWidget {
  const CareUnsupportedDocumentBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Document could not be auto-read',
      subtitle: message,
      child: const SizedBox.shrink(),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareIntelligenceUiPalette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: CareIntelligenceUiPalette.ink.withValues(alpha: 0.12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: CareIntelligenceUiPalette.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 12.5,
              color: CareIntelligenceUiPalette.mutedInk,
            ),
          ),
          if (child is! SizedBox) ...[const SizedBox(height: 10), child],
        ],
      ),
    );
  }
}
