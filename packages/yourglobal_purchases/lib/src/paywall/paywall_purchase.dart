// The `purchase` component: the buy button, and under it what is charged and that it renews. The
// document supplies only the button's words; the line under it is the view's own and cannot be left
// out.
//
// The button's trial words are used only when the store said THIS user may take an introductory
// offer (the product carries one). While a purchase is open there is no buy button at all, only its
// state in words.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/paywall_strings.dart';
import '../model.dart';
import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';
import 'paywall_vars.dart';

/// What is charged, in the store's own figures: "Free for 7 days, then €29.99 a year. Renews every
/// year until you cancel."
///
/// After a free trial it says until when and where it is stopped without paying: "Cancel before 13
/// May and you pay nothing. You cancel in Google Play, under Subscriptions." The date is there for a
/// trial counted in days or weeks. A pass of [days] says when it ends by itself.
String chargeLine(
  PaywallStrings s,
  StoreProduct product, {
  int days = 0,
  DateTime? now,
  StoreKind? store,
  DateTime? runsUntil,
}) {
  if (product.period == null) {
    final ends = now == null ? null : passEnds(days, now, runsUntil);
    return ends == null
        ? s.oneTime(product.price)
        : s.oneTimePass(product.price, s.date(ends, now: now));
  }
  final charged = _charged(s, product);
  if (product.intro?.kind != IntroKind.free || now == null) return charged;
  final before = cancelBefore(product, now, store);
  return [
    charged,
    before != null
        ? s.cancelBy(s.date(before, now: now))
        : (wantsADayEarly(store) ? s.cancelDayEarly : s.cancelInTime),
    ?switch (store) {
      StoreKind.play => s.wherePlay,
      StoreKind.appStore => s.whereIos,
      StoreKind.macAppStore => s.whereMac,
      _ => null,
    },
    // Chinese and Japanese put no space after a full stop.
  ].join(charged.endsWith('。') ? '' : ' ');
}

String _charged(PaywallStrings s, StoreProduct product) {
  final period = product.period;
  if (IsoPeriod.parse(period) == null) return s.chargeUnknown(product.price);
  final per = s.period(period), every = s.every(period);
  final intro = product.intro;
  if (intro == null) return s.chargePlain(price: product.price, period: per, every: every);
  final offer = s.duration(intro.period, intro.cycles);
  switch (intro.kind) {
    case IntroKind.free:
      return s.chargeAfterFree(offer: offer, price: product.price, period: per, every: every);
    case IntroKind.payUpFront:
      if (intro.price.isEmpty) break;
      return s.chargeAfterPaid(
        offerPrice: intro.price,
        offer: offer,
        price: product.price,
        period: per,
        every: every,
      );
    case IntroKind.payAsYouGo:
      if (intro.price.isEmpty) break;
      return s.chargeAfterEachCycle(
        offerPrice: intro.price,
        offerPeriod: s.period(intro.period),
        offer: offer,
        price: product.price,
        period: per,
        every: every,
      );
  }
  return s.chargePlain(price: product.price, period: per, every: every);
}

Widget? buildPurchase(BuildContext context, PaywallEnv env, PaywallNode node) {
  final status = env.host.status;
  final s = env.strings;
  final c = env.colours;
  final product = env.selected?.product;

  TextStyle caption([Color? colour]) => paywallTextStyle(context, 'caption', colour ?? c.muted);
  Widget say(String text, {bool live = false, TextStyle? style}) => Semantics(
    liveRegion: live,
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: style ?? paywallTextStyle(context, 'body', c.text),
    ),
  );

  switch (status) {
    case PurchaseNoStore():
      return _Column(children: [say(s.noStore, live: true)]);
    case PurchaseEntitled(:final plan, :final provisional, :final isPack):
      final name = plan.isNotEmpty ? env.host.planLabel(plan) : env.host.planName;
      return _Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ExcludeSemantics(child: Icon(Icons.check_circle, color: c.accent, size: 22)),
              const SizedBox(width: 8),
              Flexible(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    isPack ? s.entitledPack : s.entitled(name),
                    style: paywallTextStyle(context, 'heading', c.text),
                  ),
                ),
              ),
            ],
          ),
          if (provisional) say(s.entitledProvisional, style: caption()),
        ],
      );
    case PurchaseRefused(:final belongsToAnotherAccount, :final attemptId):
      return _Column(
        children: [
          say(belongsToAnotherAccount ? s.refusedOther : s.refused, live: true),
          if (attemptId != null && attemptId.isNotEmpty)
            say(s.reference(attemptId), style: caption()),
          _ActionButton(
            // A refused proof is kept by the session and tried again through it; another account's
            // purchase is claimed by signing in there.
            label: belongsToAnotherAccount ? s.signInOther : s.tryAgain,
            run: belongsToAnotherAccount ? env.host.signIn : env.host.restore,
            colours: c,
          ),
        ],
      );
    default:
      break;
  }

  final package = env.selected;
  final charge = product == null || package == null
      ? null
      : chargeLine(
          s,
          product,
          days: package.days,
          now: env.host.now(),
          store: env.host.storeKind,
          runsUntil: env.host.planEnds(package.plan),
        );
  final chargeText = charge == null ? const <Widget>[] : [say(charge, style: caption())];

  if (status.isOpen) {
    final label = switch (status) {
      PurchasePending() => s.pending,
      PurchaseDeferred() => s.deferred,
      _ => s.checking,
    };
    return _Column(
      children: [
        Semantics(
          liveRegion: true,
          child: FilledButton(
            onPressed: null,
            style: FilledButton.styleFrom(
              disabledBackgroundColor: c.muted.withValues(alpha: 0.2),
              disabledForegroundColor: c.text,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: c.accent),
                ),
                const SizedBox(width: 12),
                Flexible(child: Text(label, textAlign: TextAlign.center)),
              ],
            ),
          ),
        ),
        ...chargeText,
      ],
    );
  }

  // Idle, or the last try did not go through: the buy button, for a product the store sells here.
  final words = env.words(node.text('words'));
  final trial = env.words(node.text('words_trial'));
  final label = product?.intro != null && trial.isNotEmpty
      ? trial
      : (words.isNotEmpty ? words : s.continueWord);
  final failed = status is PurchaseFailed && !status.cancelled;
  // Restore was pressed here and there was nothing to restore: without a word the button looks dead.
  final restored = switch (env.host.lastRestore) {
    RestoreOutcome.nothing => s.restoreNothing,
    RestoreOutcome.anotherAccount => s.refusedOther,
    _ => null,
  };
  return _Column(
    children: [
      if (failed) say(s.failed, live: true),
      if (restored != null && !failed) say(restored, live: true),
      _ActionButton(
        label: label,
        run: product == null || !env.host.productsLoaded ? null : env.host.buy,
        colours: c,
        filled: true,
      ),
      ...chargeText,
    ],
  );
}

class _Column extends StatelessWidget {
  const _Column({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: children,
  );
}

/// A button that runs [run] and waits for it, ignoring a second tap meanwhile. With no [run] it is
/// there but grey.
class _ActionButton extends StatefulWidget {
  const _ActionButton({
    required this.label,
    required this.run,
    required this.colours,
    this.filled = false,
  });

  final String label;
  final Future<void> Function()? run;
  final PaywallColours colours;
  final bool filled;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _busy = false;

  Future<void> _tap() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.run!();
    } catch (_) {
      // The session reports its own failures through its status.
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colours;
    final onPressed = widget.run == null || _busy ? null : _tap;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    final text = Text(widget.label, textAlign: TextAlign.center);
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 0);
    if (widget.filled) {
      return FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.onAccent,
          disabledBackgroundColor: c.muted.withValues(alpha: 0.3),
          disabledForegroundColor: c.muted,
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: shape,
          textStyle: labelStyle,
        ),
        child: text,
      );
    }
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: c.accent,
        side: BorderSide(color: c.accent, width: 1.5),
        minimumSize: const Size(48, 48),
        shape: shape,
        textStyle: labelStyle,
      ),
      child: text,
    );
  }
}
