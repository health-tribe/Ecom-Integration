# Wallet, Rewards, XP & Ranks

- **Wallet (`WalletService`, `lib/features/rewards/services/wallet_service.dart`):**
  - `GET /api/wallet/balance` -> `WalletBalance` (`silver`, `gold`, `silverPerGold`, `lifetimeEarnedValueInr`).
  - `GET /api/wallet/transactions` -> `WalletActivityPage`.
  - `GET /api/wallet/silver-club/progress` -> `SilverClubMilestones`.
  - `POST /api/wallet/silver-club/sync` -> syncs badge & tasks.
  - `GET /api/wallet/conversion/options`, `POST /api/wallet/conversion/preview`, `POST /api/wallet/conversion/execute` (`WalletConversionService`, crash-safe via `SharedPreferences` `wallet_conversion_pending_v1_<account>`).
- **Currency Policy Discrepancy:**
  - Commerce (`commerce_repository.dart:494, 499, 502`) enforces **1 Gold = 1,000 Silver** (`1 Gold = 100 paise`).
  - **Bug/Conflict found:** `official_challenge_models.dart:431, 588-599` hardcodes `100 Silver = 1 Gold` in UCGE display formatting!
- **XP & Ranks:**
  - UCGE `totalEarnedXp` is non-spendable; no UCGE XP-to-rank table in Flutter.
  - Legacy `TribeLevel` (`tribe_rewards_model.dart:4-61`): `beginner` (0-199), `consistent` (200-599), `achiever` (600-1499), `tribeChampion` (1500+).
  - `ProfileMembershipTier` (`membership_state.dart:4-8`, `membership_provider.dart:11`): `standard` -> `silver` -> `gold` (`>= 500` lifetime points).
