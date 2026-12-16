/// Host-owned authenticated transport; no credentials, polling or mutation here.
abstract interface class ReadTransport {
  Future<Object?> get(String accountId, String path,
      {Map<String, String> query = const {}});
}

class HealthTribeReadApi {
  final ReadTransport transport;
  HealthTribeReadApi(this.transport);
  Future<Object?> cart(String account) =>
      transport.get(account, '/api/commerce/cart');
  Future<Object?> activeCheckout(String account) =>
      transport.get(account, '/api/commerce/checkouts/active');
  Future<Object?> checkout(String account, String id) => transport.get(
      account, '/api/commerce/checkouts/${Uri.encodeComponent(id)}');
  Future<Object?> stepsToday(String account) =>
      transport.get(account, '/api/v1/activity/steps/today');
  Future<Object?> wallet(String account) =>
      transport.get(account, '/api/wallet/balance');
  Future<Object?> onboarding(String account) =>
      transport.get(account, '/api/v1/me/onboarding');
  Future<Object?> progress(String account, String id) => transport.get(account,
      '/api/challenges-v2/official/${Uri.encodeComponent(id)}/progress');
  Future<Object?> rewards(String account, String id) => transport.get(account,
      '/api/challenges-v2/official/${Uri.encodeComponent(id)}/rewards');
}
