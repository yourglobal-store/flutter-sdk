// How a paywall ended, as `presentPaywall` answers it.
import 'package:flutter/foundation.dart';

import 'model.dart';

/// How a paywall ended. A sealed class, so a `switch` covers every case; [unlocked] is the short
/// question most apps have.
@immutable
sealed class PaywallOutcome {
  const PaywallOutcome();

  /// Whether the user has what the paywall sells now: they bought it, they had bought it before, or
  /// they had the plan already and nothing was shown.
  bool get unlocked => switch (this) {
    PaywallBought() || PaywallRestored() => true,
    PaywallNotShown(:final reason) => reason == PaywallNotShownReason.alreadyHasPlan,
    PaywallWaiting() || PaywallClosed() => false,
  };

  /// Whether a paywall was drawn at all.
  bool get shown => this is! PaywallNotShown;
}

/// The user bought [package], and the backend confirmed it.
final class PaywallBought extends PaywallOutcome {
  const PaywallBought(this.package);
  final PaywallPackage package;

  @override
  String toString() => 'PaywallBought(${package.id})';
}

/// The user had bought it before: a restore or a sign-in on the paywall brought it back.
final class PaywallRestored extends PaywallOutcome {
  const PaywallRestored();

  @override
  String toString() => 'PaywallRestored()';
}

/// The user paid, or is paying, and it is not confirmed yet: the payment is slow, the backend could
/// not be reached, or it did not accept the proof. `PurchaseSession.status` says which. The session
/// keeps the purchase and goes on by itself.
final class PaywallWaiting extends PaywallOutcome {
  const PaywallWaiting();

  @override
  String toString() => 'PaywallWaiting()';
}

/// The user closed it and bought nothing.
final class PaywallClosed extends PaywallOutcome {
  const PaywallClosed();

  @override
  String toString() => 'PaywallClosed()';
}

/// Nothing was drawn, and [reason] says why.
final class PaywallNotShown extends PaywallOutcome {
  const PaywallNotShown(this.reason);
  final PaywallNotShownReason reason;

  @override
  String toString() => 'PaywallNotShown(${reason.name})';
}

/// Why no paywall was drawn.
enum PaywallNotShownReason {
  /// The user has the plan.
  alreadyHasPlan,

  /// A purchase of theirs is still open.
  purchaseOpen,

  /// The placement shows this user nothing: your rules say so, or the manifest does not have it.
  nothingOffered,

  /// There is no answer from the backend yet, and none was kept.
  notLoaded,

  /// The app wanted to open it by itself, and it did so often enough, or the user closed a paywall
  /// less than a day ago. Never the answer for a paywall that the user asked for.
  limitReached,

  /// The screen it was to open over was gone.
  screenGone,
}
