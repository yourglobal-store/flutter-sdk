// The paywall, drawn from its document: one step at a time, a body that scrolls above a foot that
// stays in reach.
//
// The view talks to a PaywallHost and to nothing else: no store, no network, no request of its own.
// Every component a document may hold is drawn here, in the colours of the document's theme for the
// current brightness, right to left when the language reads that way, no wider than a tablet's
// comfortable column, and at any text size.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show Bidi;

import '../l10n/paywall_strings.dart';
import '../material_scope.dart';
import '../model.dart';
import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';
import 'paywall_vars.dart';

/// The widest the content is drawn: a column of a phone's width, centred on a tablet or the Mac.
const double paywallMaxContentWidth = 560;

/// How long the store gets to answer for the prices before the view says it cannot load them.
const Duration paywallLoadTimeout = Duration(seconds: 5);

class PaywallView extends StatefulWidget {
  const PaywallView({
    super.key,
    required this.document,
    required this.host,
    this.locale,
    this.assetImage,
    this.assetUrl,
    this.onPlayVideo,
    this.videoPlayer,
    this.appParts = const {},
    this.isOffline,
    this.onClose,
    this.loadTimeout = paywallLoadTimeout,
    this.onPick,
    this.highlight,
    this.step,
    this.onStep,
  });

  /// What to draw. One that cannot be drawn (a newer schema than [supportedSchema], or no screen)
  /// is replaced by the built-in paywall rather than a blank page.
  final PaywallDocument document;
  final PaywallHost host;

  /// The language of the words; by default the app's own.
  final Locale? locale;

  /// A picture of the store by its address (`/assets/<64 hex>/<width>`). With none, a picture draws
  /// as a labelled box.
  final ImageProvider Function(String asset, {required bool dark})? assetImage;

  /// The full https address of an asset, for a film that the app does not play itself.
  final Uri? Function(String asset)? assetUrl;

  /// Plays a film over the paywall. The package carries no video plugin; the app does, and gets the
  /// address here.
  final void Function(Uri url)? onPlayVideo;

  /// Plays a film inside the paywall, in the place of its picture, after a tap on it. Used before
  /// [onPlayVideo].
  final Widget Function(BuildContext context, Uri url)? videoPlayer;

  /// Widgets of the app that the paywall holds, by the name its document gives them: the user's own
  /// result beside the price. One the app does not hand in draws the document's words for it.
  final Map<String, WidgetBuilder> appParts;

  /// Whether the phone is offline. The host cannot say, so the app does; with none, a host fact
  /// `offline: true` counts.
  final bool Function()? isOffline;

  /// Called after the close button has told the host. [showPaywall] pops its route here.
  final VoidCallback? onClose;

  /// How long to wait for prices; tests make it short.
  final Duration loadTimeout;

  /// The editor's preview: when set, a tap on a component calls this with its path in the document
  /// (`steps[0].body[2]`, `steps[0].body[2].children[1]`, `steps[0].body[3].items[1].children[0]`)
  /// and nothing else happens: no purchase, no link, no step.
  final void Function(String path)? onPick;

  /// The path of the component to outline (2 px line and a square at each corner); a tab or a
  /// carousel page that holds it is shown.
  final String? highlight;

  /// The step to show, when the caller chooses it (the editor's outline). Overrides the view's own.
  final int? step;

  /// Called when the view moves to another step by its own buttons.
  final ValueChanged<int>? onStep;

  @override
  State<PaywallView> createState() => _PaywallViewState();
}

class _PaywallViewState extends State<PaywallView> {
  int _step = 0;
  Timer? _timer;
  bool _timedOut = false;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    widget.host.addListener(_onHost);
    _syncPrices();
  }

  @override
  void didUpdateWidget(PaywallView old) {
    super.didUpdateWidget(old);
    if (old.host != widget.host) {
      old.host.removeListener(_onHost);
      widget.host.addListener(_onHost);
      _timedOut = false;
      _timer?.cancel();
      _timer = null;
    }
    _syncPrices();
  }

  @override
  void dispose() {
    widget.host.removeListener(_onHost);
    _timer?.cancel();
    super.dispose();
  }

  void _onHost() {
    if (!mounted) return;
    _syncPrices();
    setState(() {});
  }

  /// Starts the wait while the store has not answered; ends it when it has.
  void _syncPrices() {
    if (widget.host.productsLoaded) {
      _timer?.cancel();
      _timer = null;
      _timedOut = false;
    } else if (_timer == null && !_timedOut) {
      _timer = Timer(widget.loadTimeout, () {
        _timer = null;
        if (mounted) setState(() => _timedOut = true);
      });
    }
  }

  Future<void> _retry() async {
    setState(() {
      _timedOut = false;
      _retrying = true;
    });
    _timer?.cancel();
    _timer = null;
    _syncPrices();
    try {
      await widget.host.retry();
    } catch (_) {
      // The session keeps its own account of a failure; the view only stops waiting.
    }
    if (!mounted) return;
    setState(() => _retrying = false);
    _syncPrices();
  }

  PaywallDocument get _doc => widget.document.drawable ? widget.document : _builtIn;
  static final PaywallDocument _builtIn = PaywallDocument.builtIn();

  int get _index {
    final last = _doc.steps.length - 1;
    return (widget.step ?? _step).clamp(0, last < 0 ? 0 : last);
  }

  void _go(int i) {
    final to = i.clamp(0, _doc.steps.length - 1);
    setState(() => _step = to);
    widget.onStep?.call(to);
  }

  Locale _locale(BuildContext context) =>
      widget.locale ?? Localizations.maybeLocaleOf(context) ?? PlatformDispatcher.instance.locale;

  @override
  Widget build(BuildContext context) => MaterialScope(child: Builder(builder: _content));

  Widget _content(BuildContext context) {
    final host = widget.host;
    final locale = _locale(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final doc = _doc;
    final colours = PaywallColours(doc, dark);
    final rtl = Bidi.isRtlLanguage(locale.languageCode);
    final index = _index;
    final step = doc.steps[index];
    final strings = PaywallStrings.of(locale);

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: colours.background,
        child: LayoutBuilder(
          builder: (context, box) {
            final viewWidth = box.maxWidth.isFinite
                ? box.maxWidth
                : MediaQuery.sizeOf(context).width;
            final viewHeight = box.maxHeight.isFinite
                ? box.maxHeight
                : MediaQuery.sizeOf(context).height;
            // What a component's `when` calls `width` is the width the content is drawn at, so a
            // tablet draws the phone's layout in its column.
            final width = math.min(viewWidth, paywallMaxContentWidth);
            final selected = selectedPackage(host.packages, host.selectedId);
            final facts = <String, Object?>{
              ...host.facts,
              'selected_package': host.selectedId,
              'intro_offer': selected?.product?.intro != null,
              'width': width,
              'dark': dark,
            };
            final prices = host.productsLoaded
                ? (_retrying ? PaywallPrices.loading : PaywallPrices.loaded)
                : (_timedOut ? PaywallPrices.slow : PaywallPrices.loading);
            final env = PaywallEnv(
              doc: doc,
              host: host,
              locale: locale,
              strings: strings,
              dark: dark,
              colours: colours,
              width: width,
              facts: facts,
              vars: PaywallVars(
                locale: locale,
                strings: strings,
                packages: host.packages,
                selectedId: host.selectedId,
                appName: host.appName,
                planName: host.planName,
                values: host.values,
                now: host.now(),
                store: host.storeKind,
                planEnds: host.planEnds,
              ),
              prices: prices,
              offline: widget.isOffline?.call() ?? host.facts['offline'] == true,
              onRetry: _retry,
              onClose: () {
                host.close();
                widget.onClose?.call();
              },
              goNext: () => _go(index + 1),
              goBack: () => _go(index - 1),
              hasNext: index < doc.steps.length - 1,
              hasBack: index > 0,
              step: index,
              assetImage: widget.assetImage,
              assetUrl: widget.assetUrl,
              onPlayVideo: widget.onPlayVideo,
              videoPlayer: widget.videoPlayer,
              appParts: widget.appParts,
              onPick: widget.onPick,
              highlight: widget.highlight,
            );
            return PaywallScope(
              env: env,
              child: PopScope(
                // The system's back goes to the step before, and leaves the paywall only from the
                // first.
                canPop: index == 0,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop && index > 0) _go(index - 1);
                },
                child: SafeArea(
                  child: Builder(
                    builder: (context) => _screen(context, env, step, index, viewHeight),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _screen(BuildContext context, PaywallEnv env, PaywallStep step, int index, double height) {
    final body = buildNodes(context, env, step.body, 'steps[$index].body');
    final foot = buildNodes(context, env, step.foot, 'steps[$index].foot');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey('paywall-body-${step.id}'),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: paywallMaxContentWidth),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: body,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (foot.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: env.colours.muted.withValues(alpha: 0.2))),
            ),
            // The foot may be tall at a large text size: it scrolls inside half a screen and more,
            // so the body always has room.
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height * 0.55),
              child: SingleChildScrollView(
                key: ValueKey('paywall-foot-${step.id}'),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: paywallMaxContentWidth),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: foot,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
