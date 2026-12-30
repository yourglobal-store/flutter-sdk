// Opening a paywall from the app: `presentPaywall` and `presentPaywallIfNeeded`.
//
// The session fetched the offerings and each paywall document at its start and keeps them, so a
// paywall opens from the phone's own copy with no request. What is drawn is, in this order: the
// document the placement names, the last good one kept for the placement, the one built into the
// app. A document that cannot be drawn (a newer schema than this build knows, or nothing in it) is
// replaced by the built-in one rather than a blank page.
import 'package:flutter/widgets.dart';

import 'paywall/paywall_document.dart';
import 'paywall/show_paywall.dart';
import 'paywall_outcome.dart';
import 'session/purchase_session.dart';

/// Shows the paywall of [placement] over [context], and answers how it ended: bought, restored,
/// waiting for the store, closed, or not shown and why. Counts as one view for an experiment.
///
/// **What it says.** [values] fill the paywall's `{{values.<name>}}`: with `{'plants': 14}` the text
/// "Keep all {{values.plants}} plants" names what this user has. They stay on the phone: no view and
/// no event carries them. [appParts] are widgets of your app that the paywall holds, by the name it
/// gives them.
///
/// **When it opens.** Leave [askedFor] true when the user did something the plan is needed for.
/// Set it false when your app opens the paywall by itself (after a launch, after the third save):
/// then the placement's limit counts, and nothing opens within a day of a paywall that was closed.
///
/// **How it opens.** [style] is the whole screen on a phone unless you ask for a sheet.
///
/// When the user closes it without buying, and the placement has a second offer that this phone never
/// showed, that one opens once. The answer is then about the last of the two that did something.
///
/// [subject] is the job of your app a purchase is for, when it is bought for one result.
///
/// [termsUrl] and [privacyUrl] go into the built-in paywall, which has no addresses of its own. An
/// app that wants its own look and words for the paywall built into it (what is drawn with no
/// network, or when the placement names no paywall) gives [builtIn]; it is drawn as given, and
/// [termsUrl] and [privacyUrl] are then the app's to put in it.
///
/// A picture of the paywall is fetched from the store ([AppBackend.assetUrl]). An app that caches
/// pictures, or carries them, gives [assetImage]. A film opens in the browser; an app that has a
/// video player gives [videoPlayer] and the film plays in the paywall, or [onPlayVideo] to play it
/// somewhere else.
Future<PaywallOutcome> presentPaywall(
  BuildContext context, {
  required PurchaseSession session,
  required String placement,
  Map<String, Object?> values = const {},
  Map<String, WidgetBuilder> appParts = const {},
  bool askedFor = true,
  PaywallStyle style = PaywallStyle.automatic,
  String? subject,
  PaywallDocument? builtIn,
  Uri? termsUrl,
  Uri? privacyUrl,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
  Widget Function(BuildContext context, Uri url)? videoPlayer,
}) => _present(
  context,
  session: session,
  placement: placement,
  values: values,
  appParts: appParts,
  askedFor: askedFor,
  style: style,
  subject: subject,
  builtIn: builtIn,
  termsUrl: termsUrl,
  privacyUrl: privacyUrl,
  locale: locale,
  assetImage: assetImage,
  assetUrl: assetUrl,
  onPlayVideo: onPlayVideo,
  videoPlayer: videoPlayer,
);

/// [presentPaywall], but only when the user does not hold [plan] yet (by the signed entitlements,
/// judged against the clock) and no purchase of theirs is open or waiting. For the place in your app
/// that needs the plan:
///
/// ```dart
/// final outcome = await presentPaywallIfNeeded(context, session: session, placement: 'export', plan: 'plus');
/// if (outcome.unlocked) export();
/// ```
Future<PaywallOutcome> presentPaywallIfNeeded(
  BuildContext context, {
  required PurchaseSession session,
  required String placement,
  required String plan,
  Map<String, Object?> values = const {},
  Map<String, WidgetBuilder> appParts = const {},
  bool askedFor = true,
  PaywallStyle style = PaywallStyle.automatic,
  String? subject,
  PaywallDocument? builtIn,
  Uri? termsUrl,
  Uri? privacyUrl,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
  Widget Function(BuildContext context, Uri url)? videoPlayer,
}) => _present(
  context,
  session: session,
  placement: placement,
  plan: plan,
  values: values,
  appParts: appParts,
  askedFor: askedFor,
  style: style,
  subject: subject,
  builtIn: builtIn,
  termsUrl: termsUrl,
  privacyUrl: privacyUrl,
  locale: locale,
  assetImage: assetImage,
  assetUrl: assetUrl,
  onPlayVideo: onPlayVideo,
  videoPlayer: videoPlayer,
);

Future<PaywallOutcome> _present(
  BuildContext context, {
  required PurchaseSession session,
  required String placement,
  String? plan,
  required Map<String, Object?> values,
  required Map<String, WidgetBuilder> appParts,
  required bool askedFor,
  required PaywallStyle style,
  required String? subject,
  required PaywallDocument? builtIn,
  required Uri? termsUrl,
  required Uri? privacyUrl,
  required Locale? locale,
  required ImageProvider Function(String asset, {required bool dark})? assetImage,
  required Uri? Function(String asset)? assetUrl,
  required void Function(Uri url)? onPlayVideo,
  required Widget Function(BuildContext context, Uri url)? videoPlayer,
}) async {
  await session.start();
  final not = session.whyNotShown(placement, plan: plan, askedFor: askedFor);
  if (not != null) return PaywallNotShown(not);
  session.use(placement);

  // One opening: its own view, package and values. Null when the screen it was to open over is gone.
  Future<OpenPaywall?> show({required bool secondOffer}) async {
    final (document, drawn) = await loadPaywall(
      session,
      placement,
      secondOffer: secondOffer,
      builtIn: builtIn,
      termsUrl: termsUrl,
      privacyUrl: privacyUrl,
    );
    if (!context.mounted) return null;
    final open = OpenPaywall(
      session,
      placement,
      secondOffer: secondOffer,
      values: values,
      subject: subject,
    );
    open.opened(drawn: drawn);
    try {
      await showPaywall(
        context,
        document: document,
        host: open,
        locale: locale ?? session.locale,
        assetImage:
            assetImage ??
            (asset, {required dark}) => NetworkImage('${session.backend.assetUrl(asset)}'),
        assetUrl: assetUrl ?? session.backend.assetUrl,
        onPlayVideo: onPlayVideo,
        videoPlayer: videoPlayer,
        appParts: appParts,
        isOffline: () => session.offline,
        style: style,
        closeWhen: () => open.gained && !session.status.isOpen,
      );
    } finally {
      open.closed();
    }
    return open;
  }

  final first = await show(secondOffer: false);
  if (first == null) return const PaywallNotShown(PaywallNotShownReason.screenGone);
  if (!askedFor) await session.noteShown(placement);
  final outcome = first.outcome;
  // Somebody who opened the store's sheet and came back has answered a price: they are left alone.
  final second =
      outcome is PaywallClosed && !first.purchaseBegun && session.hasSecondOffer(placement);
  first.dispose();
  if (!second || !context.mounted) return outcome;
  await session.noteSecondOffer(placement);
  final last = await show(secondOffer: true);
  if (last == null) return outcome;
  final ended = last.outcome;
  last.dispose();
  return ended;
}

/// The document of [placement] to draw, and whether it is the one published for it rather than the
/// one built into the app.
Future<(PaywallDocument, bool)> loadPaywall(
  PurchaseSession session,
  String placement, {
  bool secondOffer = false,
  PaywallDocument? builtIn,
  Uri? termsUrl,
  Uri? privacyUrl,
}) async {
  final raw = await session.paywallDocument(placement, secondOffer: secondOffer);
  final document = raw == null ? null : PaywallDocument.parse(raw);
  if (document != null && document.drawable) return (document, true);
  return (builtIn ?? PaywallDocument.builtIn(termsUrl: termsUrl, privacyUrl: privacyUrl), false);
}
