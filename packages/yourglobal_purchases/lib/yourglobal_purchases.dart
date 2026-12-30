/// Subscriptions and in-app purchases with a yourglobal.store backend: the store gateways, one
/// purchase state that survives restarts, the paywall you design in the dashboard, and the account
/// center.
///
/// It exports `package:yourglobal_app/yourglobal_app.dart` too: the backend, the user's sign-in and
/// what the user may use.
library;

export 'package:yourglobal_app/yourglobal_app.dart';

export 'gateways.dart';
export 'paywall.dart';
export 'model.dart';
export 'session.dart';
export 'src/gateway.dart';
export 'src/paywall/paywall_slot.dart' show PaywallSlot;
export 'src/present.dart' show presentPaywall, presentPaywallIfNeeded;
