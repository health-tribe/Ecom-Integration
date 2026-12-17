# Rollback Guide — Customer Care ML & Integration Handover

1. **Zero-Code Runtime / Build Switches (Immediate Disable):**
   - Customer Care ML Intelligence: keep `careIntelligenceFeatureFlagsProvider` returning `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled = false`) in `Health-Tribe-App-integration/lib/core/providers/app_providers.dart` (already default). Zero ML UI, debounced text inference, or document OCR executes for Customer Care while manual flows continue untouched.
   - Engagement Coordinator: keep `EngagementCoordinator.isMasterEnabled == false` in `Health-Tribe-App-integration/lib/core/services/engagement/engagement_coordinator.dart` (already default).
2. **Backend Patch Rollback:**
   - If [BACKEND_ML_CORRECTIONS.patch](./BACKEND_ML_CORRECTIONS.patch) has been applied in the canonical backend:
     ```bash
     git apply -R BACKEND_ML_CORRECTIONS.patch
     ```
3. **Callback Slot Proposal Rollback:**
   - [04_callback_slots_contract_proposal.patch](./packages/04_callback_slots_contract_proposal.patch) is **not applied** in the host worktree (`09-12 / 12-16 / 16-20` legacy host contract remains untouched). If applied later during cutover, revert with `git apply -R`.
4. **Full Worktree Restoration Snapshots:**
   - Pre-CTA Enhancement Host + ML snapshot:
     - `backups/pre_final_cta_enhancement/Health-Tribe-App-integration_pre_cta.tar.gz`
     - `backups/pre_final_cta_enhancement/healthtribe_care_intelligence_pre_cta.zip`
   - Pre-ML Integration Host snapshot:
     - `backups/pre_final_ml_integration/Health-Tribe-App-integration_pre_ml_integration.tar.gz`
   - Preserved upstream bundles: `Handover/HealthTribe_Commerce_Support_Engagement_Final/` (`shopify/` 270/270 SHA-256 verified, `customer_support/` 176/176 SHA-256 verified).
