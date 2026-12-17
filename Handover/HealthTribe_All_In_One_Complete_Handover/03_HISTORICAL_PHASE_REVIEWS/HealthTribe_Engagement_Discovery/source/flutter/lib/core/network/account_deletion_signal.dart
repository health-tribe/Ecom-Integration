import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Incremented when the backend denies access for pending deletion.
/// This signals revalidation; it does not replace authoritative status.
final accountDeletionSignalProvider = StateProvider<int>((ref) => 0);
