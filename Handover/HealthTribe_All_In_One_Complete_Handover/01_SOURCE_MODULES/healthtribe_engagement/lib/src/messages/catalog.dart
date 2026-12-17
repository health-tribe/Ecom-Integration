const messages = <String, String>{
  'cart_first': 'Continue where you left off. Review your selected products.',
  'cart_followup': 'Ready to revisit your cart? Review your selections.',
  'cart_final': 'Your cart is available to review when you are ready.',
  'checkout_recovery': 'Continue checkout when you are ready.',
  'payment_failed': 'Review your payment status before trying again.',
  'payment_pending': 'Check the status of your payment.',
  'app_comeback': 'Pick up where you left off in Health Tribe.',
  'welcome_back':
      'Welcome back to Health Tribe. Pick up with one simple step today.',
  'comeback_gentle': 'A small activity is a good way to start again.',
  'comeback_return': 'Return to a routine that works for you.',
  'comeback_fresh': 'Start fresh, at your own pace.',
  'comeback_consistency_2':
      'Keep your momentum going with a quick activity today.',
  'comeback_consistency_3':
      'One more day to complete your three-day return streak.',
  'comeback_reinforced':
      'Great three-day consistency since returning. Keep moving at your pace.',
  'first_activity_after_inactivity':
      'Great job completing your first activity back.',
  'onboarding': 'Continue setting up your experience.',
  'device_connection': 'Review your activity connection.',
  'first_activity': 'Try your first health activity.',
  'meal_due': 'Take a moment to record your next meal.',
  'step_proximity': 'You are making progress. View your activity.',
  'challenge_start': 'Ready to begin? View your challenge.',
  'challenge_deadline': 'Review your challenge before it ends.',
  'streak_risk': 'There is still time to review today’s challenge.',
  'streak_repair': 'Review your challenge streak status.',
  'reward_available': 'Check your Health Tribe rewards and wallet status.',
  'milestone': 'View your latest achievement.',
  'weekly_recap': 'Review your week of activity.'
};
String messageFor(String id) =>
    messages[id] ?? 'Explore your Health Tribe progress.';
