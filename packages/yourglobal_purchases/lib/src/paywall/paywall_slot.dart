// A paywall inside a page of the app: a settings screen, the last page of an introduction, the place
// of a locked list. The app puts it there like any widget; it loads its placement and draws it.
//
// A paywall in a page was not opened by the user and is not closed by them, so it shows no second
// offer, and leaving the page is not a "no".
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../paywall_outcome.dart';
import '../present.dart' show loadPaywall;
import '../session/purchase_session.dart';
import 'paywall_document.dart';
import 'paywall_view.dart';

class PaywallSlot extends StatefulWidget {
  const PaywallSlot({
    super.key,
    required this.session,
    required this.placement,
    this.plan,
    this.child,
    this.onOutcome,
    this.values = const {},
    this.appParts = const {},
    this.subject,
    this.builtIn,
    this.termsUrl,
    this.privacyUrl,
    this.locale,
    this.assetImage,
    this.assetUrl,
    this.onPlayVideo,
    this.videoPlayer,
  });

  final PurchaseSession session;
  final String placement;

  /// The plan that opens what is behind it: [child] is drawn in its place while the user has it.
  final String? plan;
  final Widget? child;

  /// Told once per drawing when the user got the plan, or pressed the paywall's close button.
  final ValueChanged<PaywallOutcome>? onOutcome;

  /// The rest is as in `presentPaywall`.
  final Map<String, Object?> values;
  final Map<String, WidgetBuilder> appParts;
  final String? subject;
  final PaywallDocument? builtIn;
  final Uri? termsUrl;
  final Uri? privacyUrl;
  final Locale? locale;
  final ImageProvider Function(String asset, {required bool dark})? assetImage;
  final Uri? Function(String asset)? assetUrl;
  final void Function(Uri url)? onPlayVideo;
  final Widget Function(BuildContext context, Uri url)? videoPlayer;

  @override
  State<PaywallSlot> createState() => _PaywallSlotState();
}

class _PaywallSlotState extends State<PaywallSlot> {
  OpenPaywall? _open;
  PaywallDocument? _document;
  bool _loading = false;
  bool _hidden = false;
  bool _told = false;

  /// Counts the paywalls asked for: an answer for one that was replaced meanwhile is dropped.
  int _turn = 0;

  PurchaseSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _listen(_session);
    _load();
  }

  @override
  void didUpdateWidget(PaywallSlot old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      _unlisten(old.session);
      _listen(_session);
    }
    if (old.session != widget.session ||
        old.placement != widget.placement ||
        old.subject != widget.subject ||
        !_same(old.values, widget.values)) {
      _drop();
      _load();
    }
  }

  @override
  void dispose() {
    _unlisten(_session);
    _drop();
    super.dispose();
  }

  void _listen(PurchaseSession s) {
    s.addListener(_changed);
    s.view.addListener(_changed);
  }

  void _unlisten(PurchaseSession s) {
    s.removeListener(_changed);
    s.view.removeListener(_changed);
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);

  void _drop() {
    _turn++;
    _loading = false;
    _hidden = false;
    _told = false;
    _document = null;
    // Out of sight with its page: not a no.
    _open?.closed(byUser: false);
    _open?.dispose();
    _open = null;
  }

  bool get _has => widget.plan != null && _session.view.value.isActive(widget.plan!);

  Future<void> _load() async {
    if (_loading || _open != null || _hidden) return;
    _loading = true;
    final turn = ++_turn;
    await _session.start();
    if (!mounted || turn != _turn) return;
    if (_has || _session.whyNotShown(widget.placement) != null) {
      setState(() => _loading = false);
      return;
    }
    final (document, drawn) = await loadPaywall(
      _session,
      widget.placement,
      builtIn: widget.builtIn,
      termsUrl: widget.termsUrl,
      privacyUrl: widget.privacyUrl,
    );
    if (!mounted || turn != _turn) return;
    final open = OpenPaywall(
      _session,
      widget.placement,
      values: widget.values,
      subject: widget.subject,
    )..opened(drawn: drawn);
    setState(() {
      _loading = false;
      _document = document;
      _open = open;
    });
  }

  void _changed() {
    if (!mounted) return;
    final open = _open;
    if (open == null) {
      _load();
    } else if (open.gained && !_session.status.isOpen) {
      _tell(open.outcome);
      if (_has) _drop();
    }
    setState(() {});
  }

  void _tell(PaywallOutcome outcome) {
    if (_told) return;
    _told = true;
    widget.onOutcome?.call(outcome);
  }

  void _close() {
    final open = _open;
    if (open == null) return;
    final outcome = open.outcome;
    open.closed();
    setState(() => _hidden = true);
    _tell(outcome);
  }

  @override
  Widget build(BuildContext context) {
    if (_has) return widget.child ?? const SizedBox.shrink();
    final open = _open, document = _document;
    if (open == null || document == null || _hidden) return const SizedBox.shrink();
    final view = PaywallView(
      document: document,
      host: open,
      locale: widget.locale ?? _session.locale,
      assetImage:
          widget.assetImage ??
          (asset, {required dark}) => NetworkImage('${_session.backend.assetUrl(asset)}'),
      assetUrl: widget.assetUrl ?? _session.backend.assetUrl,
      onPlayVideo: widget.onPlayVideo,
      videoPlayer: widget.videoPlayer,
      appParts: widget.appParts,
      isOffline: () => _session.offline,
      onClose: _close,
    );
    // A paywall scrolls above a foot that stays in reach, so it needs a height; in a list there is
    // none.
    return LayoutBuilder(
      builder: (context, box) => box.hasBoundedHeight
          ? view
          : SizedBox(height: math.min(560, MediaQuery.sizeOf(context).height * 0.8), child: view),
    );
  }
}
