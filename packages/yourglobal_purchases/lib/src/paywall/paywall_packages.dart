// The `packages` component: every package of the offering, with the STORE's own price and period.
//
// What this file guarantees whatever the document says:
//  * the price drawn is `product.price` as the store gave it, and with no product there is no price
//    text at all;
//  * the amount charged for the period is always drawn larger and heavier than a worked-out
//    per-month figure, which is caption size, says "about" and is never the headline of a package
//    (Apple rejects the other way round);
//  * the chosen package is marked by shape and border as well as colour; one the store does not
//    sell here is grey and cannot be chosen.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/paywall_strings.dart';
import '../model.dart';
import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';
import 'paywall_vars.dart';

/// The size and weight of the amount charged, and of a worked-out amount. The first is always the
/// larger and the heavier.
const double chargedSize = 20;
const FontWeight chargedWeight = FontWeight.w700;
const double workedOutSize = 12;
const FontWeight workedOutWeight = FontWeight.w400;

Widget? buildPackages(BuildContext context, PaywallEnv env, PaywallNode node) {
  // With no store on the phone the purchase button says so; two messages would only repeat each
  // other.
  if (env.host.status is PurchaseNoStore) return null;
  if (env.prices == PaywallPrices.loading) return _skeleton(env, node.text('layout') == 'row');
  if (env.prices == PaywallPrices.slow || env.noPrices) return _Problem(env: env);

  final layout = node.text('layout') ?? 'list';
  final badges = <String, String>{
    for (final b in PaywallItem.parseList(node.props['badges'], 0))
      if (b.text('package') != null && b.text('words') != null)
        b.text('package')!: b.text('words')!,
  };
  final perMonthFlag = node.flag('per_month');
  final cards = [
    for (final p in env.packages)
      _Info.of(
        env,
        p,
        badge: env.words(badges[p.id], package: p, whole: true),
        wantsPerMonth: layout == 'compare' ? perMonthFlag != false : perMonthFlag == true,
      ),
  ];
  final locked = env.host.status.isOpen;
  void choose(_Info i) {
    if (i.enabled && !locked) env.host.select(i.package.id);
  }

  // One package alone is nothing to choose: a plain line with its name and price, in every layout.
  final Widget list = cards.length == 1
      ? _OnlyPackage(env: env, info: cards.first)
      : switch (layout) {
          'row' => _RowLayout(env: env, cards: cards, onChoose: choose),
          'compare' => _Compare(env: env, cards: cards, onChoose: choose),
          _ => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [for (final i in cards) _ListCard(env: env, info: i, onTap: () => choose(i))],
          ),
        };
  // One group of choices for a screen reader.
  return Semantics(container: true, child: list);
}

/// What one package draws, worked out once.
class _Info {
  const _Info({
    required this.package,
    required this.name,
    required this.price,
    required this.period,
    required this.perMonthLine,
    required this.perMonthFigure,
    required this.badge,
    required this.selected,
    required this.enabled,
    required this.unavailable,
  });

  final PaywallPackage package;
  final String name;

  /// The store's price text; empty with no product.
  final String price;
  final String period;

  /// "about €2.50 a month", or empty.
  final String perMonthLine;

  /// "about €2.50" for a table cell, or empty.
  final String perMonthFigure;
  final String badge;
  final bool selected;
  final bool enabled;
  final String unavailable;

  static _Info of(
    PaywallEnv env,
    PaywallPackage p, {
    required String badge,
    required bool wantsPerMonth,
  }) {
    final product = p.product;
    final s = env.strings;
    var perMonthText = '', figure = '';
    if (product != null && wantsPerMonth) {
      final v = perMonth(product);
      if (v != null) {
        final money = formatMoney(v, product.currencyCode, env.locale);
        figure = s.aboutPrice(money);
        if (showsPerMonth(product)) perMonthText = s.aboutPerMonth(money);
      }
    }
    return _Info(
      package: p,
      name: _name(s, p),
      price: product?.price ?? '',
      period: product == null ? '' : s.period(product.period),
      perMonthLine: perMonthText,
      perMonthFigure: figure,
      badge: badge,
      selected: p.id == env.host.selectedId,
      enabled: product != null,
      unavailable: s.unavailable,
    );
  }

  /// "Monthly" for a subscription, "30 days" for a pass, the store's own name for a pack, "One-time"
  /// for what is bought once and kept.
  static String _name(PaywallStrings s, PaywallPackage p) {
    final product = p.product;
    if (product == null) return _title(p.id);
    if (product.period == null) {
      if (p.days > 0) return s.days(p.days);
      if (p.uses > 0) return product.title.isEmpty ? _title(p.id) : product.title;
    }
    return s.planName(product.period);
  }

  static String _title(String id) => id.isEmpty ? id : id[0].toUpperCase() + id.substring(1);

  /// What a screen reader says of the whole card.
  String get spoken => [
    name,
    if (badge.isNotEmpty) badge,
    if (price.isNotEmpty) '$price $period'.trim() else unavailable,
    if (perMonthLine.isNotEmpty) perMonthLine,
  ].join(', ');
}

Widget _semantic(PaywallEnv env, _Info i, VoidCallback onTap, Widget child) => Semantics(
  button: true,
  enabled: i.enabled,
  selected: i.selected,
  inMutuallyExclusiveGroup: true,
  label: i.spoken,
  onTap: i.enabled ? onTap : null,
  child: ExcludeSemantics(child: child),
);

TextStyle _priceStyle(BuildContext context, PaywallEnv env, _Info i) => paywallTextStyle(
  context,
  'body',
  i.enabled ? env.colours.text : env.colours.muted,
).copyWith(fontSize: chargedSize, fontWeight: chargedWeight, height: 1.2);

TextStyle _perMonthStyle(BuildContext context, PaywallEnv env) => paywallTextStyle(
  context,
  'caption',
  env.colours.muted,
).copyWith(fontSize: workedOutSize, fontWeight: workedOutWeight);

Widget _marker(PaywallEnv env, _Info i) => Icon(
  i.selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
  size: 24,
  color: !i.enabled
      ? env.colours.muted.withValues(alpha: 0.5)
      : (i.selected ? env.colours.accent : env.colours.muted),
);

Widget _badge(BuildContext context, PaywallEnv env, String words) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
  decoration: BoxDecoration(color: env.colours.accent, borderRadius: BorderRadius.circular(6)),
  child: Text(
    words,
    textAlign: TextAlign.center,
    style: paywallTextStyle(
      context,
      'caption',
      env.colours.onAccent,
    ).copyWith(fontWeight: FontWeight.w700),
  ),
);

BoxDecoration _cardDecoration(PaywallEnv env, _Info i) => BoxDecoration(
  color: env.colours.surface,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(
    color: i.selected ? env.colours.accent : env.colours.muted.withValues(alpha: 0.35),
    width: i.selected ? 3 : 1,
  ),
);

Widget _tap(VoidCallback onTap, bool enabled, Widget child) => Material(
  type: MaterialType.transparency,
  child: InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: enabled ? onTap : null,
    child: child,
  ),
);

/// The price column: the charge, its period, and a worked-out figure under both. A text that breaks
/// keeps the column's own side on every line: "ongeveer € 2,50 per maand" is too long for a card of
/// two, and its second line stood at the left of a centred card.
Widget _priceColumn(BuildContext context, PaywallEnv env, _Info i, CrossAxisAlignment align) {
  if (i.price.isEmpty) return const SizedBox.shrink();
  final side = align == CrossAxisAlignment.center ? TextAlign.center : TextAlign.end;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: align,
    children: [
      Text(i.price, textAlign: side, style: _priceStyle(context, env, i)),
      if (i.period.isNotEmpty)
        Text(
          i.period,
          textAlign: side,
          style: paywallTextStyle(context, 'caption', env.colours.muted),
        ),
      if (i.perMonthLine.isNotEmpty)
        Text(i.perMonthLine, textAlign: side, style: _perMonthStyle(context, env)),
    ],
  );
}

/// The price at the end of a line: as wide as it needs (so an amount never breaks across lines) up
/// to under half the line, and flush with the end.
Widget _priceEnd(BuildContext context, PaywallEnv env, _Info i, double lineWidth) => ConstrainedBox(
  constraints: BoxConstraints(maxWidth: lineWidth * 0.45),
  child: _priceColumn(context, env, i, CrossAxisAlignment.end),
);

class _ListCard extends StatelessWidget {
  const _ListCard({required this.env, required this.info, required this.onTap});

  final PaywallEnv env;
  final _Info info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final card = Opacity(
      opacity: i.enabled ? 1 : 0.55,
      child: DecoratedBox(
        decoration: _cardDecoration(env, i),
        child: _tap(
          onTap,
          i.enabled,
          Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  _marker(env, i),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          i.name,
                          style: paywallTextStyle(
                            context,
                            'body',
                            i.enabled ? env.colours.text : env.colours.muted,
                          ).copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (i.badge.isNotEmpty) _badge(context, env, i.badge),
                        if (!i.enabled)
                          Text(
                            env.strings.notAvailable,
                            style: paywallTextStyle(context, 'caption', env.colours.muted),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  _priceEnd(context, env, i, box.maxWidth),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return _semantic(env, i, onTap, card);
  }
}

/// The only package: its name and its price on one line, with no radio button, no card and no
/// chosen border (there is nothing to choose).
class _OnlyPackage extends StatelessWidget {
  const _OnlyPackage({required this.env, required this.info});

  final PaywallEnv env;
  final _Info info;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final line = Opacity(
      opacity: i.enabled ? 1 : 0.55,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      i.name,
                      style: paywallTextStyle(
                        context,
                        'body',
                        i.enabled ? env.colours.text : env.colours.muted,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (i.badge.isNotEmpty) _badge(context, env, i.badge),
                    if (!i.enabled)
                      Text(
                        env.strings.notAvailable,
                        style: paywallTextStyle(context, 'caption', env.colours.muted),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _priceEnd(context, env, i, box.maxWidth),
            ],
          ),
        ),
      ),
    );
    // Not a button and not selected: it is read out as one line.
    return Semantics(
      container: true,
      label: i.spoken,
      child: ExcludeSemantics(child: line),
    );
  }
}

/// The cards side by side; below the width each needs (which grows with the text size) they stack,
/// so nothing overflows at 200 percent.
class _RowLayout extends StatelessWidget {
  const _RowLayout({required this.env, required this.cards, required this.onChoose});

  final PaywallEnv env;
  final List<_Info> cards;
  final void Function(_Info) onChoose;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 3);
    return LayoutBuilder(
      builder: (context, box) {
        final needed = cards.length * 128.0 * scale + (cards.length - 1) * 10;
        if (cards.length < 2 || box.maxWidth < needed) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              for (final i in cards) _ListCard(env: env, info: i, onTap: () => onChoose(i)),
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              for (final i in cards)
                Expanded(
                  child: _semantic(
                    env,
                    i,
                    () => onChoose(i),
                    _TallCard(env: env, info: i, onTap: () => onChoose(i)),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _TallCard extends StatelessWidget {
  const _TallCard({required this.env, required this.info, required this.onTap});

  final PaywallEnv env;
  final _Info info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final i = info;
    return Opacity(
      opacity: i.enabled ? 1 : 0.55,
      child: DecoratedBox(
        decoration: _cardDecoration(env, i),
        child: _tap(
          onTap,
          i.enabled,
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                _marker(env, i),
                Text(
                  i.name,
                  textAlign: TextAlign.center,
                  style: paywallTextStyle(
                    context,
                    'body',
                    i.enabled ? env.colours.text : env.colours.muted,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
                if (i.badge.isNotEmpty) _badge(context, env, i.badge),
                if (!i.enabled)
                  Text(
                    env.strings.notAvailable,
                    textAlign: TextAlign.center,
                    style: paywallTextStyle(context, 'caption', env.colours.muted),
                  ),
                _priceColumn(context, env, i, CrossAxisAlignment.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small table: what each package costs, for the period, and a month.
class _Compare extends StatelessWidget {
  const _Compare({required this.env, required this.cards, required this.onChoose});

  final PaywallEnv env;
  final List<_Info> cards;
  final void Function(_Info) onChoose;

  @override
  Widget build(BuildContext context) {
    final c = env.colours;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 3);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 340 * scale.clamp(1, 1.4);
        final showMonth = cards.any((i) => i.perMonthFigure.isNotEmpty);
        final head = paywallTextStyle(
          context,
          'caption',
          c.muted,
        ).copyWith(fontWeight: FontWeight.w600);
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.muted.withValues(alpha: 0.35)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Container(
                  color: c.surface,
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      const SizedBox(width: 36),
                      Expanded(flex: 4, child: Text(env.strings.compareName, style: head)),
                      Expanded(
                        flex: 3,
                        child: Text(
                          env.strings.comparePrice,
                          style: head,
                          textAlign: TextAlign.end,
                        ),
                      ),
                      if (showMonth)
                        Expanded(
                          flex: 3,
                          child: Text(
                            env.strings.comparePerMonth,
                            style: head,
                            textAlign: TextAlign.end,
                          ),
                        ),
                    ],
                  ),
                ),
              for (final i in cards)
                _semantic(
                  env,
                  i,
                  () => onChoose(i),
                  Opacity(
                    opacity: i.enabled ? 1 : 0.55,
                    child: Container(
                      decoration: BoxDecoration(
                        color: i.selected ? c.accent.withValues(alpha: 0.14) : c.surface,
                        border: Border(
                          top: BorderSide(color: c.muted.withValues(alpha: 0.25)),
                          left: BorderSide(
                            color: i.selected ? c.accent : Colors.transparent,
                            width: 4,
                          ),
                        ),
                      ),
                      child: _tap(
                        () => onChoose(i),
                        i.enabled,
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: wide ? _wideRow(context, i, showMonth) : _narrowRow(context, i),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _name(BuildContext context, _Info i) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(
        i.name,
        style: paywallTextStyle(
          context,
          'body',
          i.enabled ? env.colours.text : env.colours.muted,
        ).copyWith(fontWeight: FontWeight.w600),
      ),
      if (i.badge.isNotEmpty) _badge(context, env, i.badge),
      if (!i.enabled)
        Text(
          env.strings.notAvailable,
          style: paywallTextStyle(context, 'caption', env.colours.muted),
        ),
    ],
  );

  Widget _wideRow(BuildContext context, _Info i, bool showMonth) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      SizedBox(width: 36, child: _marker(env, i)),
      Expanded(flex: 4, child: _name(context, i)),
      Expanded(
        flex: 3,
        child: i.price.isEmpty
            ? const SizedBox.shrink()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(i.price, textAlign: TextAlign.end, style: _priceStyle(context, env, i)),
                  if (i.period.isNotEmpty)
                    Text(
                      i.period,
                      textAlign: TextAlign.end,
                      style: paywallTextStyle(context, 'caption', env.colours.muted),
                    ),
                ],
              ),
      ),
      if (showMonth)
        Expanded(
          flex: 3,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(
              i.perMonthFigure,
              textAlign: TextAlign.end,
              style: _perMonthStyle(context, env),
            ),
          ),
        ),
    ],
  );

  Widget _narrowRow(BuildContext context, _Info i) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        _marker(env, i),
        const SizedBox(width: 12),
        Expanded(child: _name(context, i)),
        const SizedBox(width: 12),
        _priceEnd(context, env, i, box.maxWidth),
      ],
    ),
  );
}

Widget _skeleton(PaywallEnv env, bool row) {
  final n = env.packages.isEmpty ? 2 : env.packages.length;
  Widget box() => Container(
    height: 76,
    decoration: BoxDecoration(color: env.colours.surface, borderRadius: BorderRadius.circular(14)),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 8,
      children: [
        Container(
          height: 12,
          width: 110,
          decoration: BoxDecoration(
            color: env.colours.muted.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        Container(
          height: 10,
          width: 70,
          decoration: BoxDecoration(
            color: env.colours.muted.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ],
    ),
  );
  return Semantics(
    label: env.strings.loadingPrices,
    container: true,
    child: ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [for (var i = 0; i < n; i++) box()],
      ),
    ),
  );
}

/// The prices are not there: offline, or the store did not answer. Plain words and Retry; the rest
/// of the paywall stays.
class _Problem extends StatelessWidget {
  const _Problem({required this.env});

  final PaywallEnv env;

  @override
  Widget build(BuildContext context) {
    final c = env.colours;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.muted.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              env.offline ? env.strings.offline : env.strings.loadFailed,
              textAlign: TextAlign.center,
              style: paywallTextStyle(
                context,
                'body',
                c.text,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          OutlinedButton(
            onPressed: env.onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: c.accent,
              side: BorderSide(color: c.accent, width: 1.5),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(env.strings.retry, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}
