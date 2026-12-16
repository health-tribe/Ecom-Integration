sealed class AuthState {
  const AuthState();
}
 
class AuthUnknown extends AuthState {
  const AuthUnknown();
}
 
class Unauthenticated extends AuthState {
  const Unauthenticated({this.reason});
  final String? reason;               // e.g. SESSION_EXPIRED, USER_LOGOUT
}
 
class LockedBiometric extends AuthState {
  const LockedBiometric(this.userId);
  final String userId;
}
 
class Authenticated extends AuthState {
  const Authenticated({required this.userId, required this.expiresAt});
  final String userId;
  final DateTime expiresAt;
}

class Refreshing extends AuthState {
  const Refreshing({required this.userId, required this.expiresAt});
  final String userId;
  final DateTime expiresAt;
}
