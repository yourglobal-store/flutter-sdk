// The `app_part` component: a widget of the app inside the paywall, by name. It shows what no
// document can: the user's own plants, their own score, the picture they just made.
//
// The paywall must be drawn whatever the app does: a name the app does not know, or a widget that
// throws while it is built, draws the document's words for it, or nothing.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';

/// The tallest an app's part may be: the price and the button stay in reach.
const double _maxHeight = 420;

Widget? buildAppPart(BuildContext context, PaywallEnv env, PaywallNode node) {
  final name = node.text('name') ?? '';
  final words = env.words(node.text('words'), whole: true);
  final builder = env.appParts[name];
  if (builder == null && env.picking) return _Stand(env: env, name: name, words: words);
  final instead = words.isEmpty
      ? null
      : Text(words, style: paywallTextStyle(context, 'body', env.colours.text));
  if (builder == null) return instead;
  return ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: _maxHeight),
    child: _Part(name: name, builder: builder, instead: instead ?? const SizedBox.shrink()),
  );
}

class _Part extends StatelessWidget {
  const _Part({required this.name, required this.builder, required this.instead});

  final String name;
  final WidgetBuilder builder;
  final Widget instead;

  @override
  Widget build(BuildContext context) {
    try {
      return builder(context);
    } catch (e, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: e,
          stack: stack,
          library: 'yourglobal_purchases',
          context: ErrorDescription('while building the part "$name" of a paywall'),
        ),
      );
      return instead;
    }
  }
}

/// What the dashboard's editor draws in its place: the app is not there.
class _Stand extends StatelessWidget {
  const _Stand({required this.env, required this.name, required this.words});

  final PaywallEnv env;
  final String name;
  final String words;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    decoration: BoxDecoration(
      color: env.colours.surface,
      border: Border.all(color: env.colours.muted.withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      spacing: 6,
      children: [
        Icon(Icons.widgets_outlined, color: env.colours.muted, size: 28),
        Text(
          name,
          textAlign: TextAlign.center,
          style: paywallTextStyle(context, 'body', env.colours.text),
        ),
        if (words.isNotEmpty)
          Text(
            words,
            textAlign: TextAlign.center,
            style: paywallTextStyle(context, 'caption', env.colours.muted),
          ),
      ],
    ),
  );
}
