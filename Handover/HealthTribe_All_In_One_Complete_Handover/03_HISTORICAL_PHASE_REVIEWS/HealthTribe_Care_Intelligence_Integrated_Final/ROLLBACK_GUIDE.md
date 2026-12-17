# Rollback Guide — Integrated Customer Care, Engagement & Shared ML

Every layer has a fast, isolated rollback path with zero impact on unrelated app features:

1. **Runtime / Compile-Time Kill Switches (Zero Unwiring Required):**
   - **Customer Care ML Intelligence:** Keep `careIntelligenceFeatureFlagsProvider` returning `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`) in `Health-Tribe-App-integration/lib/core/providers/app_providers.dart` (already default). Manual Customer Care flows remain unchanged and zero ML UI or background inference runs.
   - **Engagement Coordinator:** Keep `EngagementCoordinator.isMasterEnabled == false` in `Health-Tribe-App-integration/lib/core/services/engagement/engagement_coordinator.dart` (already default).
2. **Backend Safety Patch Isolation:**
   - Apply or revert cleanly via git in the canonical backend:
     `git apply -R healthtribe_care_intelligence/integration/proposed_backend_patches/01_backend_safety_taxonomy.patch`
3. **Full Integrated Host Restoration to Pre-ML Baseline:**
   - Restore the exact verified pre-integration Flutter worktree snapshot from:
     `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_final_ml_integration/Health-Tribe-App-integration_pre_ml_integration.tar.gz`
4. **Full Standalone Package Backups:**
   - Pre-V1.2+ Care Intelligence snapshot: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_final_ml_integration/healthtribe_care_intelligence_v1.2_backup.zip`
   - Upstream frozen backend/Shopify/Engagement handover: `Handover/HealthTribe_Commerce_Support_Engagement_Final/` (`shopify/` 270/270 SHA-256 verified, `customer_support/` 176/176 SHA-256 verified).
