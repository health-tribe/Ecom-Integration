# Navigation & Deep-Link Registry

Total documented destinations: **19** (`contracts/NAVIGATION_REGISTRY.json`).

| Category | Route / Action | Widget | Source | Deep Link |
|---|---|---|---|---|
| Onboarding | `OnboardingStage.goals` | `GoalsOnboardingPage` | `lib/features/health_vitals/presentation/screens/goals_onboarding_page.dart` | `None` |
| Onboarding | `OnboardingStage.tribeSelection` | `TribeSelectionScreen` | `lib/features/auth/presentation/auth_switch_gate.dart` | `None` |
| Profile | `Tab 4 / /user/{username}` | `ProfilePage / UserProfilePage` | `lib/features/profile/presentation/screens/profile_page.dart` | `https://healthtribe.app/user/{username}` |
| Health Device | `Health sync from Klik/Hub` | `HealthDashboardScreen / KlikHealthPage` | `lib/features/health_vitals/presentation/screens/health_dashboard_screen.dart` | `None` |
| Meal Tracking | `Tab 0 / snap_meal / voice_log / open_meal_logger` | `FullCameraScreen / NutritionPage / SearchMealsPage / VoiceLoggingSheet` | `lib/features/nutrition/presentation/screens/nutritionpage.dart` | `healthtribe://camera | voice | log_meal` |
| Steps | `step-challenge / ChallengeHubPage` | `ChallengeHubPage` | `lib/features/challenges/presentation/screens/challenge_hub_page.dart` | `healthtribe://step-challenge?id={id}` |
| Running | `RunChallengePage / RunTrackingPage` | `RunChallengePage` | `lib/features/challenges/presentation/screens/run_challenge_page.dart` | `None` |
| Challenges | `Tab 1 (Discover) / /challenges/{id}` | `DiscoverPage / ChallengeHubPage / OngoingChallengePage` | `lib/features/challenges/presentation/screens/challenge_hub_page.dart` | `https://healthtribe.app/challenges/{id}` |
| Streak Recovery | `Unavailable (no dedicated screen)` | `N/A` | `N/A` | `None` |
| Wallet | `WalletActivityScreen / SilverConversionScreen` | `WalletActivityScreen` | `lib/features/rewards/screens/wallet_activity_screen.dart` | `None` |
| Rewards | `TribeRewardsScreen / DynamicClubProfileScreen` | `TribeRewardsScreen` | `lib/features/rewards/screens/tribe_rewards_screen.dart` | `None` |
| Product Details | `openCommerceProduct` | `ProductScreen` | `lib/features/commerce/presentation/screens/product_screen.dart` | `None` |
| Cart | `openCommerceCart` | `HealthTribeCart` | `lib/features/commerce/presentation/screens/cart_screen.dart` | `None` |
| Checkout | `CheckoutScreen` | `CheckoutScreen` | `lib/features/commerce/presentation/screens/order_screens.dart` | `None` |
| Payment Status | `RazorpayCheckoutPage` | `RazorpayCheckoutPage` | `lib/features/commerce/presentation/widgets/razorpay_checkout_page.dart` | `None` |
| Order Details | `openCommerceOrders / OrderDetailScreen` | `OrderHistoryScreen / OrderDetailScreen` | `lib/features/commerce/presentation/screens/order_screens.dart` | `None` |
| Customer Support | `ContactSupportPage / IssueReportingPage` | `ContactSupportPage` | `lib/features/settings/presentation/screens/contact_support_page.dart` | `None` |
| Notification Preferences | `MealReminderSettingsPage / TaskReminder` | `MealReminderSettingsPage` | `lib/features/nutrition/presentation/screens/meal_reminder_settings_page.dart` | `None` |
| Social Sharing | `/invite?ref={code}` | `FriendsSharePage` | `lib/features/community/presentation/screens/mybuddy/friends_share_page.dart` | `https://healthtribe.app/invite?ref={code}` |
