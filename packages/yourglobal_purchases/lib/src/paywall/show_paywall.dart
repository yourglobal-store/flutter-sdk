// Opens a paywall over the app: a full-screen page on a phone, a sheet-like dialog on a tablet or
// the Mac.
//
// It records nothing and fetches nothing: the document and the host are handed in (`presentPaywall`
// loads the document). It closes when the close button is pressed or when the purchase turns into
// the plan (after a moment, so the words "You have Plus" are seen).
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../material_scope.dart';
import '../model.dart';
import 'paywall_document.dart';
import 'paywall_view.dart';

/// Shows [document] over [context] and completes when it has been closed.
Future<void> showPaywall(
  BuildContext context, {
  required PaywallDocument document,
  required PaywallHost host,
  Locale? locale,
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri url)? onPlayVideo,
  bool Function()? isOffline,
  Duration closeDelay = const Duration(milliseconds: 1500),
  bool useRootNavigator = true,
}) {
  final size = MediaQuery.sizeOf(context);
  final sheet = size.shortestSide >= 600;
  Widget page(BuildContext _) => _PaywallPage(
    document: document,
    host: host,
    locale: locale,
    assetImage: assetImage,
    assetUrl: assetUrl,
    onPlayVideo: onPlayVideo,
    isOffline: isOffline,
    closeDelay: closeDelay,
  );
  if (sheet) {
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
  return Navigator.of(context, rootNavigator: useRootNavigator).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) =>
          theme == null ? page(context) : Theme(data: theme, child: page(context)),
    ),
  );
}

class _PaywallPage extends StatefulWidget {
  const _PaywallPage({
    required this.document,
    required this.host,
    required this.locale,
    required this.assetImage,
    required this.assetUrl,
    required this.onPlayVideo,
    required this.isOffline,
    required this.closeDelay,
  });

  final PaywallDocument document;
  final PaywallHost host;
  final Locale? locale;
  final ImageProvider Function(String asset, {required bool dark})? assetImage;
  final Uri? Function(String asset)? assetUrl;
  final void Function(Uri url)? onPlayVideo;
  final bool Function()? isOffline;
  final Duration closeDelay;

  @override
  State<_PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<_PaywallPage> {
  Timer? _closing;
  bool _closed = false;
  late bool _wasEntitled = widget.host.status is PurchaseEntitled;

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
    final entitled = widget.host.status is PurchaseEntitled;
    // Only the moment the plan arrives closes it; somebody who opens a paywall while already
    // holding the plan is not thrown out.
    if (entitled && !_wasEntitled && _closing == null) {
      _closing = Timer(widget.closeDelay, _close);
    }
    _wasEntitled = entitled;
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
    isOffline: widget.isOffline,
    onClose: _close,
  );
}
