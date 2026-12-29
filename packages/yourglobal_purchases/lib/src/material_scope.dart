// Flutter 3.50 moved Material out of the framework into package:material_ui. The widgets of this
// package are made with package:flutter/material.dart, which also works on older Flutter versions,
// and they do not see the theme or the words of an app that is made with material_ui. What is here
// gives them both. In an app made with package:flutter/material.dart it changes nothing.
import 'package:flutter/foundation.dart' show SynchronousFuture;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

bool _hasTheme(BuildContext context) => context.findAncestorWidgetOfExactType<Theme>() != null;

bool _hasWords(BuildContext context) =>
    Localizations.of<MaterialLocalizations>(context, MaterialLocalizations) != null;

/// The app's look as far as it can be read without its theme: dark or light, its main colour and
/// its font. Both Material libraries hand these down through widgets that belong to neither. Null
/// when [context] has a theme of package:flutter/material.dart.
ThemeData? themeOutsideMaterial(BuildContext context) {
  if (_hasTheme(context)) return null;
  final icon = IconTheme.of(context).color;
  final dark = icon == null
      ? MediaQuery.platformBrightnessOf(context) == Brightness.dark
      : ThemeData.estimateBrightnessForColor(icon) == Brightness.light;
  final main = DefaultSelectionStyle.of(context).cursorColor;
  final brightness = dark ? Brightness.dark : Brightness.light;
  // Text outside a Material has Flutter's red style with a double underline, whose font is nobody's
  // choice.
  final text = DefaultTextStyle.of(context).style;
  final chosen = text.decorationStyle != TextDecorationStyle.double;
  return ThemeData(
    colorScheme: main == null
        ? (dark ? const ColorScheme.dark() : const ColorScheme.light())
        : ColorScheme.fromSeed(seedColor: main, primary: main, brightness: brightness),
    fontFamily: chosen ? text.fontFamily : null,
    fontFamilyFallback: chosen ? text.fontFamilyFallback : null,
  );
}

/// Draws [child] with the app's own Material theme, or with [themeOutsideMaterial] when there is
/// none.
class MaterialScope extends StatelessWidget {
  const MaterialScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = themeOutsideMaterial(context);
    return theme == null ? child : Theme(data: theme, child: child);
  }
}

/// [showDialog], in an app made with either Material library.
Future<T?> showDialogAnywhere<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool useRootNavigator = true,
}) {
  if (_hasWords(context)) {
    return showDialog<T>(context: context, useRootNavigator: useRootNavigator, builder: builder);
  }
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final theme = themeOutsideMaterial(context) ?? Theme.of(context);
  return navigator.push<T>(
    DialogRoute<T>(
      context: context,
      barrierLabel: const DefaultMaterialLocalizations().modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (context) => Localizations.override(
        context: context,
        delegates: const [_DefaultWords()],
        child: Theme(
          data: theme,
          child: Builder(builder: builder),
        ),
      ),
    ),
  );
}

/// Material's own words in English, whatever the language: this package brings the words that
/// people read, and a dialog only asks that some are there.
class _DefaultWords extends LocalizationsDelegate<MaterialLocalizations> {
  const _DefaultWords();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture<MaterialLocalizations>(const DefaultMaterialLocalizations());

  @override
  bool shouldReload(_DefaultWords old) => false;
}
