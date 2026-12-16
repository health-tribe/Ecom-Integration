# Social Media, Sharing & Referral Readiness

- **Implemented (`ShareLinkService`, `lib/core/services/share_link_service.dart`):**
  - Native share sheet (`share_plus`), direct WhatsApp (`whatsapp://send` / `wa.me`), Facebook (`facebook.com/sharer`), and clipboard copy for stories, challenges, profiles, and invites (`https://healthtribe.app/invite`).
  - `FriendsSharePage` (`lib/features/community/presentation/screens/mybuddy/friends_share_page.dart`) exposes invite sharing.
  - `DeepLinkService` (`lib/core/services/deep_link_service.dart:130-134`) captures incoming `/invite?ref=<code>` into `SharedPreferences` (`pending_referral_code`).
- **Observability Boundary:** Flutter can only observe **share initiation** (`SHARE_INITIATED` / `REFERRAL_INITIATED`). Actual external post completion on Instagram/WhatsApp/LinkedIn **cannot** be verified by Flutter.
