// Shared by the paywall tests: a document builder, a pump that sets the size, the text scale, the
// brightness and the language, a real font for the tests that measure text, and the starting
// layouts of the dashboard.
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';

/// Flutter's own copy of Roboto; `flutter test` says where Flutter is.
final _fontDir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/';

/// Loads Roboto and the Material icons so that a picture is readable. Missing files are skipped
/// (the test font draws boxes then).
Future<void> loadTestFonts() async {
  Future<void> load(String family, List<String> files) async {
    final found = [
      for (final f in files) File('$_fontDir$f'),
    ].where((f) => f.existsSync()).toList();
    if (found.isEmpty) return;
    final loader = FontLoader(family);
    for (final f in found) {
      loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

/// A small document: [body] and [foot] on one step, words in English (and any other language of
/// [words]).
PaywallDocument miniDoc({
  List<Map<String, Object?>> body = const [],
  List<Map<String, Object?>> foot = const [],
  Map<String, Map<String, String>>? words,
  String defaultLocale = 'en',
  List<Map<String, Object?>>? steps,
  Map<String, Object?>? theme,
}) => PaywallDocument.parse({
  'schema': 1,
  'default_locale': defaultLocale,
  'words':
      words ??
      {
        'en': {
          'title': 'Get {{plan}}',
          'buy': 'Continue',
          'trial': 'Start the free trial',
          'restore': 'Restore purchases',
          'close': 'Not now',
          'terms': 'Terms',
          'privacy': 'Privacy',
          'signin': 'Already bought? Sign in',
          'best': 'Save {{saving}}',
        },
      },
  'theme': ?theme,
  'steps':
      steps ??
      [
        {'id': 'main', 'body': body, 'foot': foot},
      ],
});

Map<String, Object?> node(String type, [Map<String, Object?> props = const {}]) => {
  'type': type,
  ...props,
};

const _contract = 'test/fixtures/app-paywall.layouts.json';

/// One of the dashboard's starting layouts: its document and the ids of its packages.
({PaywallDocument document, List<String> packages}) layout(String name) {
  final all = jsonDecode(File(_contract).readAsStringSync()) as Map<String, Object?>;
  final one = (all['layouts']! as Map<String, Object?>)[name]! as Map<String, Object?>;
  return (
    document: PaywallDocument.parse((one['document']! as Map).cast<String, Object?>()),
    packages: (one['packages']! as List).cast<String>(),
  );
}

/// The standard packages named [ids], in that order.
List<PaywallPackage> packagesOf(List<String> ids, {bool trial = false}) {
  final all = {for (final p in standardPackages(trial: trial)) p.id: p};
  return [for (final id in ids) all[id]!];
}

final boundary = GlobalKey();

/// Draws [document] on [host] in a window of [size] logical pixels.
Future<void> pumpPaywall(
  WidgetTester tester,
  PaywallDocument document,
  PaywallHost host, {
  Size size = const Size(390, 844),
  double dpr = 1,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  ImageProvider Function(String asset, {required bool dark})? assetImage,
  Uri? Function(String asset)? assetUrl,
  void Function(Uri)? onPlayVideo,
  bool Function()? isOffline,
  Duration loadTimeout = const Duration(seconds: 5),
  void Function(String)? onPick,
  String? highlight,
  int? step,
  ValueChanged<int>? onStep,
  VoidCallback? onClose,
}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      // A new tree for each call: a theme change would otherwise animate over 200 ms.
      key: ValueKey('$brightness$locale$textScale'),
      debugShowCheckedModeBanner: false,
      locale: locale,
      theme: ThemeData(brightness: brightness, fontFamily: 'Roboto'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: boundary,
        child: PaywallView(
          document: document,
          host: host,
          locale: locale,
          assetImage: assetImage,
          assetUrl: assetUrl,
          onPlayVideo: onPlayVideo,
          isOffline: isOffline,
          loadTimeout: loadTimeout,
          onPick: onPick,
          highlight: highlight,
          step: step,
          onStep: onStep,
          onClose: onClose,
        ),
      ),
    ),
  );
}

/// The text of every Text and RichText on screen, for "is this word drawn anywhere".
List<String> allText(WidgetTester tester) => [
  for (final w in tester.widgetList<RichText>(find.byType(RichText))) w.text.toPlainText(),
];

/// The size and weight a paragraph is really drawn at (after the text style merges), for the text
/// [finder] finds.
({double size, int weight}) drawn(WidgetTester tester, Finder finder) {
  final p = tester.renderObject<RenderParagraph>(finder.first);
  final style = p.text.style!;
  return (size: style.fontSize!, weight: style.fontWeight?.value ?? 400);
}
