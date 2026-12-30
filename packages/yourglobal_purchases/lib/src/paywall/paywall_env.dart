// What every component of one drawing of a paywall reads: the document, the host, the language, the
// colours of the current brightness, the width, and the state the view itself keeps (the step,
// whether prices are slow, whether the phone is offline).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/paywall_strings.dart';
import '../model.dart';
import 'paywall_document.dart';
import 'paywall_vars.dart';

/// Where the wait for the store's prices is.
enum PaywallPrices {
  /// The store has not answered yet, and it has not been long: draw skeletons.
  loading,

  /// The store has not answered in [PaywallEnv.loadTimeout]: say so, with Retry.
  slow,

  /// The store answered (with products, or with none).
  loaded,
}

/// The colours of a document for the brightness being drawn.
class PaywallColours {
  const PaywallColours(this.doc, this.dark);

  final PaywallDocument doc;
  final bool dark;

  Color get background => doc.colour('background', dark);
  Color get surface => doc.colour('surface', dark);
  Color get text => doc.colour('text', dark);
  Color get muted => doc.colour('muted', dark);
  Color get accent => doc.colour('accent', dark);
  Color get onAccent => doc.colour('on_accent', dark);

  /// A theme colour by the name a property gives; [fallback] for a name there is not.
  Color named(String? name, Color fallback) => switch (name) {
    'background' => background,
    'surface' => surface,
    'text' => text,
    'muted' => muted,
    'accent' => accent,
    'on_accent' => onAccent,
    _ => fallback,
  };
}

/// One drawing's shared state. Rebuilt with every change of the host, the brightness or the size,
/// and handed down by [PaywallScope].
class PaywallEnv {
  const PaywallEnv({
    required this.doc,
    required this.host,
    required this.locale,
    required this.strings,
    required this.dark,
    required this.colours,
    required this.width,
    required this.facts,
    required this.vars,
    required this.prices,
    required this.offline,
    required this.onRetry,
    required this.onClose,
    required this.goNext,
    required this.goBack,
    required this.hasNext,
    required this.hasBack,
    required this.step,
    this.assetImage,
    this.assetUrl,
    this.onPlayVideo,
    this.videoPlayer,
    this.appParts = const {},
    this.onPick,
    this.highlight,
  });

  final PaywallDocument doc;
  final PaywallHost host;
  final Locale locale;
  final PaywallStrings strings;
  final bool dark;
  final PaywallColours colours;

  /// The width the content is drawn at: the view's, up to the tablet limit. What a component's
  /// `when` calls `width`.
  final double width;

  /// What the host knows plus `selected_package`, `intro_offer`, `width` and `dark`.
  final Map<String, Object?> facts;
  final PaywallVars vars;
  final PaywallPrices prices;
  final bool offline;
  final VoidCallback onRetry;
  final VoidCallback onClose;
  final VoidCallback goNext;
  final VoidCallback goBack;
  final bool hasNext;
  final bool hasBack;
  final int step;

  final ImageProvider Function(String asset, {required bool dark})? assetImage;
  final Uri? Function(String asset)? assetUrl;
  final void Function(Uri url)? onPlayVideo;

  /// The app's own player, drawn in the place of a film's picture after a tap on it.
  final Widget Function(BuildContext context, Uri url)? videoPlayer;

  /// The widgets the app draws itself inside the paywall, by the name a component gives.
  final Map<String, WidgetBuilder> appParts;

  /// Pick mode (the editor's preview): a tap on a component says its path and does nothing else.
  final void Function(String path)? onPick;

  /// The path of the component the editor outlines.
  final String? highlight;

  List<PaywallPackage> get packages => host.packages;
  PaywallPackage? get selected => selectedPackage(host.packages, host.selectedId);
  bool get hasIntro => selected?.product?.intro != null;
  bool get picking => onPick != null;

  /// Whether the phone has no price for any package although the store has answered.
  bool get noPrices => host.productsLoaded && host.packages.every((p) => p.product == null);

  /// The text of [key] in the current language with its variables worked out; empty when the
  /// document has no text for it anywhere, and with [whole] when one of its variables has nothing to
  /// say.
  String words(String? key, {PaywallPackage? package, bool whole = false}) {
    if (key == null) return '';
    final raw = doc.word(key, locale);
    return raw == null ? '' : vars.resolve(raw, package: package, whole: whole);
  }
}

/// Hands [PaywallEnv] down.
class PaywallScope extends InheritedWidget {
  const PaywallScope({super.key, required this.env, required super.child});

  final PaywallEnv env;

  static PaywallEnv of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaywallScope>()!.env;

  @override
  bool updateShouldNotify(PaywallScope oldWidget) => true;
}
