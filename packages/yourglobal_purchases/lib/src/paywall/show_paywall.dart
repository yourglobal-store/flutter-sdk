// Opens a paywall over the app: a full-screen page on a phone, a sheet-like dialog on a tablet or
// the Mac, or what the app asks for.
//
// It records nothing and fetches nothing: the document and the host are handed in (`presentPaywall`
// loads the document). It closes when the close button is pressed or when the purchase turns into
// the plan (after a moment, so the words "You have Plus" are seen).
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/paywall_strings.dart';
import '../material_scope.dart';
import '../model.dart';
import 'paywall_document.dart';
import 'paywall_view.dart';

/// How a paywall is opened.
enum PaywallStyle {
  /// The whole screen on a phone, a dialog on a tablet or the Mac.
  automatic,

  /// A sheet from the bottom that leaves a strip of the app in sight, and closes on a tap there. A
  /// dialog on a tablet or the Mac.
  sheet,

  /// The whole screen everywhere.
  fullScreen,
}

/// Shows [document] over [context] and completes when it has been closed. [closeWhen] says when it
/// closes by itself; by default when the purchase gives the plan.
Future<void> showPaywall(
  BuildContext context, {
  required PaywallDocument document,
  required PaywallHost host,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
  Widget Function(BuildContext context, Uri url)? videoPlayer,
  Map<String, WidgetBuilder> appParts = const {},
  bool Function()? isOffline,
  Duration closeDelay = const Duration(milliseconds: 1500),
  bool useRootNavigator = true,
  PaywallStyle style = PaywallStyle.automatic,
  bool Function()? closeWhen,
}) {
  final size = MediaQuery.sizeOf(context);
  final wide = size.shortestSide >= 600;
  Widget page(BuildContext _) => _PaywallPage(
    document: document,
    host: host,
    locale: locale,
    assetImage: assetImage,
    assetUrl: assetUrl,
    onPlayVideo: onPlayVideo,
    videoPlayer: videoPlayer,
    appParts: appParts,
    isOffline: isOffline,
    closeDelay: closeDelay,
    closeWhen: closeWhen ?? () => host.status is PurchaseEntitled,
  );
  if (wide && style != PaywallStyle.fullScreen) {
    return showDialogAnywhere<void>(
      context,
      useRootNavigator: useRootNavigator,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: paywallMaxContentWidth,
            maxHeight: size.height * 0.9,
          ),
          child: page(context),
        ),
      ),
    );
  }
  // The look is read here, where the paywall is opened from: the page itself lies above the app's
  // own screens.
  final theme = themeOutsideMaterial(context);
  Widget themed(BuildContext context) =>
      theme == null ? page(context) : Theme(data: theme, child: page(context));
  if (style == PaywallStyle.sheet) {
    final words = PaywallStrings.of(
      locale ?? Localizations.maybeLocaleOf(context) ?? const Locale('en'),
    );
    return showGeneralDialog<void>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: true,
      barrierLabel: words.closeWord,
      barrierColor: Colors.black54,
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          heightFactor: 0.9,
          widthFactor: 1,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            // The strip above it holds the status bar; what is under it stays the paywall's to keep
            // clear of.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: Builder(builder: themed),
            ),
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        ),
        child: child,
      ),
    );
  }
  return Navigator.of(
    context,
    rootNavigator: useRootNavigator,
  ).push<void>(MaterialPageRoute<void>(fullscreenDialog: true, builder: themed));
}

class _PaywallPage extends StatefulWidget {
  const _PaywallPage({
    required this.document,
    required this.host,
    required this.locale,
    required this.assetImage,
    required this.assetUrl,
    required this.onPlayVideo,
    required this.videoPlayer,
    required this.appParts,
    required this.isOffline,
    required this.closeDelay,
    required this.closeWhen,
  });

  final PaywallDocument document;
  final PaywallHost host;
  final Locale? locale;
  final ImageProvider Function(String asset, {required bool dark})? assetImage;
  final Uri? Function(String asset)? assetUrl;
  final void Function(Uri url)? onPlayVideo;
  final Widget Function(BuildContext context, Uri url)? videoPlayer;
  final Map<String, WidgetBuilder> appParts;
  final bool Function()? isOffline;
  final Duration closeDelay;
  final bool Function() closeWhen;

  @override
  State<_PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<_PaywallPage> {
  Timer? _closing;
  bool _closed = false;
  late bool _wasDone = widget.closeWhen();

  @override
  void initState() {
    super.initState();
    widget.host.addListener(_onHost);
  }

  @override
  void dispose() {
    widget.host.removeListener(_onHost);
    _closing?.cancel();
    super.dispose();
  }

  void _onHost() {
    final done = widget.closeWhen();
    // Only the moment the plan arrives closes it; somebody who opens a paywall while already
    // holding the plan is not thrown out.
    if (done && !_wasDone && _closing == null) {
      _closing = Timer(widget.closeDelay, _close);
    }
    _wasDone = done;
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => PaywallView(
    document: widget.document,
    host: widget.host,
    locale: widget.locale,
    assetImage: widget.assetImage,
    assetUrl: widget.assetUrl,
    onPlayVideo: widget.onPlayVideo,
    videoPlayer: widget.videoPlayer,
    appParts: widget.appParts,
    isOffline: widget.isOffline,
    onClose: _close,
  );
}
