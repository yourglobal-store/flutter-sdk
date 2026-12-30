// A paywall as the phone reads it: the document that the dashboard's editor writes and the backend
// serves.
//
// The reader is tolerant on purpose. A newer editor may write a component or a property this build
// does not know; the phone draws what it knows and skips the rest. Nothing here throws on a
// document's content and no document makes a blank screen: a document with nothing readable in it
// is `drawable == false`, and the app shows its built-in one.
import 'dart:ui' show Color, Locale;

/// The newest schema this build draws. A document of a newer one is `drawable == false`. Version 2
/// added `app_part` and the figures `pass_ends`, `first_charge`, `cancel_by` and `saving_amount`.
const int supportedSchema = 2;

/// The components this build draws, with the properties each knows (besides `id`, `when` and
/// `type`, which all know).
const Map<String, Set<String>> knownComponents = {
  'stack': {'children', 'axis', 'gap', 'padding', 'align', 'surface', 'radius'},
  'text': {'words', 'role', 'align', 'colour'},
  'image': {'asset', 'asset_dark', 'alt', 'ratio', 'fit', 'radius'},
  'video': {'asset', 'poster', 'alt', 'ratio'},
  'icon': {'icon', 'size', 'colour'},
  'features': {'items'},
  'timeline': {'items'},
  'quote': {'words', 'author', 'stars'},
  'carousel': {'children', 'seconds'},
  'tabs': {'items'},
  'switch': {'words', 'on', 'off'},
  'countdown': {'words', 'ends_at'},
  'packages': {'layout', 'per_month', 'badges'},
  'purchase': {'words', 'words_trial'},
  'button': {'words', 'action', 'url', 'look'},
  'app_part': {'name', 'words'},
  'divider': <String>{},
  'space': {'size'},
};

const _commonProps = {'id', 'when', 'type'};
const _maxDepth = 10;

/// One component of a document with its properties as the document gave them.
class PaywallNode {
  const PaywallNode({
    required this.type,
    required this.props,
    required this.known,
    this.children = const [],
    this.items = const [],
    this.unknownProps = const [],
  });

  /// The `type` as written; empty when the entry was not an object.
  final String type;
  final Map<String, Object?> props;

  /// False for a component this build does not know: it is kept (so paths stay the document's own)
  /// and not drawn.
  final bool known;

  /// The `children` property: nodes, in the document's own order and index.
  final List<PaywallNode> children;

  /// The `items` property as objects (features, timeline, tabs, badges).
  final List<PaywallItem> items;

  /// Property names this build does not know for [type]; kept, never read.
  final List<String> unknownProps;

  Object? get when => props['when'];

  String? text(String name) {
    final v = props[name];
    return v is String && v.isNotEmpty ? v : null;
  }

  double? number(String name) {
    final v = props[name];
    return v is num && v.isFinite ? v.toDouble() : null;
  }

  bool? flag(String name) {
    final v = props[name];
    return v is bool ? v : null;
  }

  static PaywallNode parse(Object? raw, [int depth = 0]) {
    if (raw is! Map) return const PaywallNode(type: '', props: {}, known: false);
    final props = <String, Object?>{for (final e in raw.entries) '${e.key}': e.value};
    final type = props['type'] is String ? props['type']! as String : '';
    final allowed = knownComponents[type];
    final known = allowed != null;
    return PaywallNode(
      type: type,
      props: props,
      known: known,
      children: depth < _maxDepth ? parseList(props['children'], depth + 1) : const [],
      items: depth < _maxDepth ? PaywallItem.parseList(props['items'], depth + 1) : const [],
      unknownProps: known
          ? [
              for (final k in props.keys)
                if (!_commonProps.contains(k) && !allowed.contains(k)) k,
            ]
          : const [],
    );
  }

  static List<PaywallNode> parseList(Object? raw, [int depth = 0]) =>
      raw is List ? [for (final n in raw) PaywallNode.parse(n, depth)] : const [];
}

/// One small object of an `items` list: a feature, a step of a timeline, a tab, a badge.
class PaywallItem {
  const PaywallItem({required this.props, this.children = const []});

  final Map<String, Object?> props;

  /// A tab's components.
  final List<PaywallNode> children;

  String? text(String name) {
    final v = props[name];
    return v is String && v.isNotEmpty ? v : null;
  }

  static List<PaywallItem> parseList(Object? raw, int depth) => raw is List
      ? [
          for (final i in raw)
            PaywallItem(
              props: i is Map
                  ? <String, Object?>{for (final e in i.entries) '${e.key}': e.value}
                  : const {},
              children: i is Map ? PaywallNode.parseList(i['children'], depth + 1) : const [],
            ),
        ]
      : const [];
}

/// One screen: a body that scrolls and a foot that stays in reach.
class PaywallStep {
  const PaywallStep({required this.id, required this.body, required this.foot});

  final String id;
  final List<PaywallNode> body;
  final List<PaywallNode> foot;
}

/// A colour in light and in dark.
class PaywallColourPair {
  const PaywallColourPair(this.light, this.dark);

  final Color light;
  final Color dark;

  Color of(bool dark) => dark ? this.dark : light;
}

/// The colours a document names, with those of the starting layouts for any it leaves out or writes
/// badly.
const Map<String, PaywallColourPair> _defaultTheme = {
  'background': PaywallColourPair(Color(0xFFFFFFFF), Color(0xFF111315)),
  'surface': PaywallColourPair(Color(0xFFF4F5F7), Color(0xFF1C1F23)),
  'text': PaywallColourPair(Color(0xFF16181B), Color(0xFFF3F4F6)),
  'muted': PaywallColourPair(Color(0xFF5B616A), Color(0xFFA9B0BA)),
  'accent': PaywallColourPair(Color(0xFF1F5EFF), Color(0xFF8FB0FF)),
  'on_accent': PaywallColourPair(Color(0xFFFFFFFF), Color(0xFF0B1220)),
};

Color? _hex(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v);
  return m == null ? null : Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
}

/// A whole paywall.
class PaywallDocument {
  const PaywallDocument({
    required this.schema,
    required this.defaultLocale,
    required this.words,
    required this.theme,
    required this.steps,
  });

  /// Reads [json] (the document as `jsonDecode` gives it). Never throws: what cannot be read is
  /// left out.
  factory PaywallDocument.parse(Map<String, Object?> json) {
    final rawWords = json['words'];
    final words = <String, Map<String, String>>{};
    if (rawWords is Map) {
      rawWords.forEach((locale, table) {
        if (table is! Map) return;
        words['$locale'] = {
          for (final e in table.entries)
            if (e.value is String) '${e.key}': e.value as String,
        };
      });
    }
    final rawTheme = json['theme'];
    final theme = <String, PaywallColourPair>{};
    for (final name in _defaultTheme.keys) {
      final given = rawTheme is Map ? rawTheme[name] : null;
      final base = _defaultTheme[name]!;
      theme[name] = given is Map
          ? PaywallColourPair(_hex(given['light']) ?? base.light, _hex(given['dark']) ?? base.dark)
          : base;
    }
    final rawSteps = json['steps'];
    final steps = <PaywallStep>[];
    if (rawSteps is List) {
      for (var i = 0; i < rawSteps.length; i++) {
        final s = rawSteps[i];
        if (s is! Map) {
          // Kept as an empty step so that a path `steps[2]` still means the document's third.
          steps.add(PaywallStep(id: 'step_$i', body: const [], foot: const []));
          continue;
        }
        steps.add(
          PaywallStep(
            id: s['id'] is String ? s['id']! as String : 'step_$i',
            body: PaywallNode.parseList(s['body']),
            foot: PaywallNode.parseList(s['foot']),
          ),
        );
      }
    }
    final schema = json['schema'];
    final locale = json['default_locale'];
    return PaywallDocument(
      schema: schema is int ? schema : 1,
      defaultLocale: locale is String && locale.isNotEmpty
          ? locale
          : (words.containsKey('en') ? 'en' : (words.keys.isEmpty ? 'en' : words.keys.first)),
      words: words,
      theme: theme,
      steps: steps,
    );
  }

  /// The paywall an app shows when no published one exists: the starting layout "one price", in
  /// English and Dutch.
  ///
  /// It has a terms and a privacy button only when the app gives their addresses ([termsUrl],
  /// [privacyUrl], https): the layout file's own addresses are examples and are never carried over.
  factory PaywallDocument.builtIn({Uri? termsUrl, Uri? privacyUrl}) {
    bool ok(Uri? u) => u != null && u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty;
    return PaywallDocument.parse({
      'schema': 1,
      'default_locale': 'en',
      'theme': {
        for (final e in _defaultTheme.entries)
          e.key: {'light': _toHex(e.value.light), 'dark': _toHex(e.value.dark)},
      },
      'words': {
        'en': {
          'title': 'Get {{plan}}',
          'lead': 'Everything {{app}} can do, without limits.',
          'f1': 'Every feature, unlocked',
          'f2': 'No ads',
          'f3': 'Cancel whenever you like',
          'buy': 'Continue',
          'trial': 'Start the free trial',
          'restore': 'Restore purchases',
          'close': 'Not now',
          'terms': 'Terms',
          'privacy': 'Privacy',
          'signin': 'Already bought? Sign in',
        },
        'nl': {
          'title': 'Neem {{plan}}',
          'lead': 'Alles wat {{app}} kan, zonder limiet.',
          'f1': 'Alle functies open',
          'f2': 'Geen advertenties',
          'f3': 'Opzeggen wanneer je wilt',
          'buy': 'Doorgaan',
          'trial': 'Start de gratis proefperiode',
          'restore': 'Aankopen herstellen',
          'close': 'Niet nu',
          'terms': 'Voorwaarden',
          'privacy': 'Privacy',
          'signin': 'Al gekocht? Log in',
        },
      },
      'steps': [
        {
          'id': 'main',
          'body': [
            {'type': 'text', 'role': 'title', 'words': 'title'},
            {'type': 'text', 'role': 'body', 'colour': 'muted', 'words': 'lead'},
            {
              'type': 'features',
              'items': [
                {'icon': 'check-circle', 'words': 'f1'},
                {'icon': 'check-circle', 'words': 'f2'},
                {'icon': 'check-circle', 'words': 'f3'},
              ],
            },
            {'type': 'packages', 'layout': 'list'},
          ],
          'foot': [
            {'type': 'purchase', 'words': 'buy', 'words_trial': 'trial'},
            // Hidden by the view once somebody is signed in.
            {'type': 'button', 'action': 'sign_in', 'look': 'plain', 'words': 'signin'},
            {'type': 'button', 'action': 'close', 'look': 'plain', 'words': 'close'},
            {
              'type': 'stack',
              'axis': 'row',
              'gap': 12,
              'align': 'center',
              'children': [
                {'type': 'button', 'action': 'restore', 'look': 'plain', 'words': 'restore'},
                if (ok(termsUrl))
                  {
                    'type': 'button',
                    'action': 'terms',
                    'look': 'plain',
                    'words': 'terms',
                    'url': '$termsUrl',
                  },
                if (ok(privacyUrl))
                  {
                    'type': 'button',
                    'action': 'privacy',
                    'look': 'plain',
                    'words': 'privacy',
                    'url': '$privacyUrl',
                  },
              ],
            },
          ],
        },
      ],
    });
  }

  final int schema;
  final String defaultLocale;

  /// Words by language, then by key.
  final Map<String, Map<String, String>> words;
  final Map<String, PaywallColourPair> theme;
  final List<PaywallStep> steps;

  /// Whether this build can draw it: not of a newer schema, and with a screen to draw.
  bool get drawable => schema <= supportedSchema && steps.isNotEmpty;

  /// The pictures of the first screen, in the order they are drawn: what a phone fetches before the
  /// paywall is opened.
  List<String> firstPictures({required bool dark}) {
    final out = <String>{};
    void walk(List<PaywallNode> nodes) {
      for (final n in nodes) {
        final asset = switch (n.type) {
          'image' => dark ? (n.text('asset_dark') ?? n.text('asset')) : n.text('asset'),
          'video' => n.text('poster'),
          _ => null,
        };
        if (asset != null) out.add(asset);
        walk(n.children);
        for (final i in n.items) {
          walk(i.children);
        }
      }
    }

    if (steps.isNotEmpty) {
      walk(steps.first.body);
      walk(steps.first.foot);
    }
    return out.toList();
  }

  Color colour(String name, bool dark) =>
      (theme[name] ?? _defaultTheme[name] ?? _defaultTheme['text']!).of(dark);

  /// The text of [key] in [locale], else in its language, else in the document's default language;
  /// null when it is nowhere.
  String? word(String key, Locale locale) {
    final candidates = <String>[
      locale.toLanguageTag(),
      locale.toString(),
      locale.languageCode,
      defaultLocale,
      if (defaultLocale.contains(RegExp('[-_]'))) defaultLocale.split(RegExp('[-_]')).first,
    ];
    for (final l in candidates) {
      final v = words[l]?[key];
      if (v != null && v.trim().isNotEmpty) return v;
    }
    return null;
  }
}

String _toHex(Color c) {
  String two(double v) => (v * 255).round().toRadixString(16).padLeft(2, '0');
  return '#${two(c.r)}${two(c.g)}${two(c.b)}';
}
