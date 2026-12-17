# Known Limitations & Outstanding Integration Blockers (`KNOWN_LIMITATIONS.md`)

1. **Local Backend Runtime Verification Pending (`http://192.168.1.15:8000`):**
   - Re-verified unreachable during final corrections (`BACKEND_REACHABLE=false`). Live runtime verification of the 8 endpoints remains a pending release gate; `liveBackendVerified` stays `false`.
2. **Native Mobile Device Testing Pending (I7):**
   - Connected targets remain `macOS` and `Chrome` only (`Swaroopa's iPhone` wireless unavailable; zero Android emulators/devices). Physical Android/iOS notification delivery remains a pending release gate.
3. **UCGE Currency Formatting Discrepancy (`INT-06` — Pre-existing Host Defect):**
   - `lib/features/challenges/domain/models/official_challenge_models.dart` (`lines 445, 451-452, 601-619`) formats UCGE coin totals using **`100 Silver = 1 Gold`**, whereas `lib/features/commerce/data/repositories/commerce_repository.dart` (`lines 494-502`), `WalletConversionService`, and backend `services/wallet_service.py` enforce **`1 Gold = 1,000 Silver`** (`silver_per_gold = 1000`).
   - Preserved untouched per strict financial/business-logic preservation rules; engagement performs zero currency conversion or coin arithmetic and must have no independent coin calculation.
4. **Pre-existing Baseline Analyzer & Test Defects (`148e1ac`):**
   - `test/api_environment_test.dart:187-188` (`const ApiUserBlockService()`), `lib/features/challenges/presentation/widgets/run_route_preview.dart:215` info lint, and 39 baseline test failures in headless runs remain unchanged from `148e1ac`.
5. **Customer Support Coexistence:**
   - Commerce revalidation defaults to `SupportStatus.unavailable` with neutral cart recovery (`allowNeutralCartRecoveryWhenSupportUnavailable: true`) until an order-linked Customer Support API is wired.
6. **App-Terminated Notification Cancellation & OS Schedule Introspection:**
   - Unchanged local OS notification constraints mitigated by mandatory interaction-time fail-closed revalidation (`INT-01`–`INT-03`) and read-only schedule inference in `HostExternalNotificationInventory`.
