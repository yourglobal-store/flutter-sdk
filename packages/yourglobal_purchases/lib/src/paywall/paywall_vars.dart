// The variables of a paywall's words (`{{price}}`, `{{saving}}`, …) and the arithmetic under them.
//
// Every figure comes from the store's own StoreProduct on this phone. The only numbers worked out
// here are the per-month and per-week amounts, and those are drawn small, labelled "about", and
// never as the headline of a package (see paywall_packages.dart).
import 'dart:ui' show Locale;

import 'package:intl/intl.dart';

import '../l10n/paywall_strings.dart';
import '../model.dart';

/// The package that is selected, or null.
PaywallPackage? selectedPackage(List<PaywallPackage> packages, String? selectedId) {
  for (final p in packages) {
    if (p.id == selectedId) return p;
  }
  return null;
}

/// Money in [code] for [locale]: "€2.50". Falls back to English number formats for a language intl
/// has no data for.
String formatMoney(double amount, String code, Locale locale) {
  NumberFormat make(String tag) => NumberFormat.simpleCurrency(locale: tag, name: code);
  try {
    return make(locale.toString()).format(amount);
  } catch (_) {
    try {
      return make('en').format(amount);
    } catch (_) {
      return '${amount.toStringAsFixed(2)} $code';
    }
  }
}

/// What a subscription costs a month, worked out from the store's price; null for a one-off
/// purchase or a period that does not read.
double? perMonth(StoreProduct p) {
  final period = IsoPeriod.parse(p.period);
  if (period == null || p.rawPrice <= 0) return null;
  return p.rawPrice / period.months;
}

/// What a subscription costs a week.
double? perWeek(StoreProduct p) {
  final period = IsoPeriod.parse(p.period);
  if (period == null || p.rawPrice <= 0) return null;
  return p.rawPrice / period.weeks;
}

/// Whether the per-month figure says anything the price does not: not for a month, and not for a
/// one-off.
bool showsPerMonth(StoreProduct p) {
  final period = IsoPeriod.parse(p.period);
  return period != null && perMonth(p) != null && (period.months - 1).abs() > 0.01;
}

/// How much cheaper [target] is a month than the dearest per-month figure among [packages], as a
/// whole percent; null when there is only one subscription or the saving is under 5 percent.
int? savingPercent(List<PaywallPackage> packages, PaywallPackage? target) {
  final product = target?.product;
  if (product == null) return null;
  final mine = perMonth(product);
  if (mine == null) return null;
  final all = <double>[
    for (final p in packages)
      if (p.product != null && perMonth(p.product!) != null) perMonth(p.product!)!,
  ];
  if (all.length < 2) return null;
  final dearest = all.reduce((a, b) => a > b ? a : b);
  final saved = ((1 - mine / dearest) * 100).round();
  return saved >= 5 ? saved : null;
}

/// Resolves `{{name}}` in a paywall's words.
class PaywallVars {
  const PaywallVars({
    required this.locale,
    required this.strings,
    required this.packages,
    required this.selectedId,
    required this.appName,
    required this.planName,
    required this.values,
  });

  final Locale locale;
  final PaywallStrings strings;
  final List<PaywallPackage> packages;
  final String? selectedId;
  final String appName;
  final String planName;
  final Map<String, Object?> values;

  static final _re = RegExp(r'\{\{\s*([^{}]*?)\s*\}\}');

  /// [text] with each variable of it replaced. [package] is the package the words are about (a
  /// badge on a package is about that one); by default the selected one. A name nobody knows is
  /// replaced by nothing. With [whole] the text is empty when one of its variables is: "Save
  /// {{saving}}" says something false when nothing is saved.
  String resolve(String text, {PaywallPackage? package, bool whole = false}) {
    final pkg = package ?? selectedPackage(packages, selectedId);
    var missing = false;
    final out = text.replaceAllMapped(_re, (m) {
      final value = _value(m.group(1)!, pkg);
      if (value.isEmpty) missing = true;
      return value;
    });
    return whole && missing ? '' : out.trim();
  }

  String _value(String name, PaywallPackage? pkg) {
    final product = pkg?.product;
    switch (name) {
      case 'price':
        return product?.price ?? '';
      case 'period':
        return product == null ? '' : strings.period(product.period);
      case 'price_per_month':
        final v = product == null ? null : perMonth(product);
        return v == null ? '' : formatMoney(v, product!.currencyCode, locale);
      case 'price_per_week':
        final v = product == null ? null : perWeek(product);
        return v == null ? '' : formatMoney(v, product!.currencyCode, locale);
      case 'offer_price':
        return product?.intro?.price ?? '';
      case 'offer_period':
        final intro = product?.intro;
        return intro == null ? '' : strings.duration(intro.period, intro.cycles);
      case 'offer_ends':
        final ends = product?.intro?.endsAt;
        return ends == null ? '' : strings.date(ends.toLocal());
      case 'saving':
        final s = savingPercent(packages, pkg);
        return s == null ? '' : '$s%';
      case 'plan':
        return planName;
      case 'app':
        return appName;
    }
    if (name.startsWith('values.')) {
      final v = values[name.substring(7)];
      return v == null ? '' : '$v';
    }
    return '';
  }
}
