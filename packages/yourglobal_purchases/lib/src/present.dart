// Opening a paywall from the app: `presentPaywall` and `presentPaywallIfNeeded`.
//
// The session already holds the offerings it loaded at start and keeps each paywall document by its
// hash, so a paywall opens from the phone's own copy with no request. What is drawn is, in this
// order: the document the placement names, the last good one kept for the placement, the one built
// into the app. A document that cannot be drawn (a newer schema than this build knows, or nothing
// in it) is replaced by the built-in one rather than a blank page.
import 'package:flutter/widgets.dart';

import 'model.dart';
import 'paywall/paywall_document.dart';
import 'paywall/show_paywall.dart';
import 'session/purchase_session.dart';

/// Shows the paywall of [placement] over [context], and completes when it is closed. Does nothing
/// when the placement shows nothing to this user (the offering is none, or the offerings are not
/// known). Counts as one view for an experiment.
///
/// [termsUrl] and [privacyUrl] go into the built-in paywall, which has no addresses of its own. An
/// app that wants its own look and words for the paywall built into it (what is drawn with no
/// network, or when the placement names no paywall) gives [builtIn]; it is drawn as given, and
/// [termsUrl] and [privacyUrl] are then the app's to put in it.
///
/// A picture of the paywall is fetched from the store ([AppBackend.assetUrl]). An app that caches
/// pictures, or carries them, gives [assetImage]. A film opens in the browser; an app that plays it
/// itself gives [onPlayVideo].
Future<void> presentPaywall(
  BuildContext context, {
  required PurchaseSession session,
  required String placement,
  PaywallDocument? builtIn,
  Uri? termsUrl,
  Uri? privacyUrl,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
}) async {
  await session.start();
  session.use(placement);
  if (session.packages.isEmpty) return;
  final raw = await session.paywallDocument(placement);
  var document = raw == null ? null : PaywallDocument.parse(raw);
  final drawn = document != null && document.drawable;
  if (!drawn) {
    document = builtIn ?? PaywallDocument.builtIn(termsUrl: termsUrl, privacyUrl: privacyUrl);
  }
  if (!context.mounted) return;
  // A view, not a fetch, counts as shown: one opening has one id, told with each thing that happens
  // to it (shown, a purchase begun, closed). The paywall built into the app is a view too, with no
  // paywall and no hash. A lost view is not worth a failed screen.
  final viewId = session.backend.newViewId();
  void tell(String event) =>
      session.recordPaywallView(placement, viewId: viewId, event: event, drawn: drawn).ignore();
  var started = false;
  void watch() {
    if (!started && session.status is PurchaseBuying) {
      started = true;
      tell('purchase_started');
    }
  }

  tell('shown');
  session.paywallView = viewId;
  session.addListener(watch);
  try {
    await showPaywall(
      context,
      document: document,
      host: session,
      locale: locale ?? session.locale,
      assetImage:
          assetImage ??
          (asset, {required dark}) => NetworkImage('${session.backend.assetUrl(asset)}'),
      assetUrl: assetUrl ?? session.backend.assetUrl,
      onPlayVideo: onPlayVideo,
      isOffline: () => session.offline,
    );
  } finally {
    session.removeListener(watch);
    session.paywallView = null;
    tell('closed');
  }
}

/// [presentPaywall], but only when the user does not hold [plan] yet (by the signed entitlements,
/// judged against the clock) and no purchase of theirs is open or waiting. True when it was shown.
/// Never at launch and never forced: the app calls it where the user asked for something the plan
/// gives.
Future<bool> presentPaywallIfNeeded(
  BuildContext context, {
  required PurchaseSession session,
  required String placement,
  required String plan,
  PaywallDocument? builtIn,
  Uri? termsUrl,
  Uri? privacyUrl,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
}) async {
  await session.start();
  if (session.view.value.isActive(plan) || session.status.isOpen) return false;
  session.use(placement);
  if (session.packages.isEmpty) return false;
  if (!context.mounted) return false;
  await presentPaywall(
    context,
    session: session,
    placement: placement,
    builtIn: builtIn,
    termsUrl: termsUrl,
    privacyUrl: privacyUrl,
    locale: locale,
    assetImage: assetImage,
    assetUrl: assetUrl,
    onPlayVideo: onPlayVideo,
  );
  return true;
}
