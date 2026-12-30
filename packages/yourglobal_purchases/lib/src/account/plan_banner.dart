// What state a plan is in, in words, and the one button that puts it right. Shared by the banner an
// app places on its own screens and by the account center. The meaning is in the words, never in a
// colour alone; every button has a label; nothing is a fixed-width row, so the text can scale to
// 200 percent.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:yourglobal_app/yourglobal_app.dart' show Entitlement;

import '../l10n/account_strings.dart';
import '../material_scope.dart';
import '../paywall/paywall_vars.dart' show formatMoney;
import '../session/purchase_session.dart';

/// The words for the session: its own locale, else the app's.
AccountStrings accountStringsFor(BuildContext context, PurchaseSession session) =>
    AccountStrings.of(session.locale ?? Localizations.maybeLocaleOf(context));

const Set<String> _attention = {'grace', 'on_hold', 'paused'};

/// How near the end of a trial the words about it start.
const Duration _trialNotice = Duration(days: 2);

/// Whether the plan is on a trial that ends within two days, by the session's clock: a platform
/// trial (the plan ends, subscribing keeps it) or a store trial that renews (the first charge is
/// near). A plan that does not renew has its ordinary "ends on" words, and nothing is said once the
/// end has passed.
bool _trialEnding(PurchaseSession session, Entitlement e) {
  if (!e.active || !e.isTrial || e.state == 'none' || e.state == 'expired') return false;
  if (e.isStoreTrial && (!e.renews || e.state == 'canceled')) return false;
  final until = e.untilTime;
  if (until == null) return false;
  final left = until.difference(session.now());
  return left > Duration.zero && left <= _trialNotice;
}

/// A banner for the plans that need the user (payment failed, stopped, paused, a trial or a pass that
/// is about to end) and for the one message that a plan ended. Draws nothing when there is nothing to say. An app places it on its
/// own screens.
class PlanBanner extends StatelessWidget {
  const PlanBanner(this.session, {super.key, this.onSubscribe});

  final PurchaseSession session;

  /// What the app does when the user taps Subscribe on the words about a platform trial that is
  /// ending (usually: open its paywall). Without it the words are drawn with no button.
  final void Function(String plan)? onSubscribe;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.view]),
      builder: (context, _) {
        final answer = session.view.value.answer;
        final plans = answer == null
            ? const <String>[]
            : [
                for (final e in answer.byName.values)
                  if (_attention.contains(e.state) ||
                      _trialEnding(session, e) ||
                      session.passEnding(e.name) != null)
                    e.name,
              ];
        final rises = answer == null
            ? const <String>[]
            : [
                for (final e in answer.byName.values)
                  if (e.priceChange != null && !plans.contains(e.name)) e.name,
              ];
        final notice = session.pendingNotice;
        if (plans.isEmpty && rises.isEmpty && notice == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notice != null) PlanNoticeCard(session),
            for (final p in plans) PlanTile(session, p, onSubscribe: onSubscribe),
            for (final p in rises) PriceRiseTile(session, p),
          ],
        );
      },
    );
  }
}

/// The one message that a plan is not running any more. Shown until the user says they read it.
class PlanNoticeCard extends StatelessWidget {
  const PlanNoticeCard(this.session, {super.key});

  final PurchaseSession session;

  @override
  Widget build(BuildContext context) {
    final n = session.pendingNotice;
    if (n == null) return const SizedBox.shrink();
    final t = accountStringsFor(context, session);
    final plan = session.planLabel(n.plan);
    final date = t.date(n.at ?? session.now(), now: session.now());
    final text = n.reason == PlanEndReason.ended
        ? t.noticeEnded(plan, date)
        : t.noticeStopped(plan, date);
    return _Panel(
      icon: Icons.info_outline,
      text: text,
      actions: [TextButton(onPressed: session.acknowledgeNotice, child: Text(t.gotIt))],
    );
  }
}

/// One plan in words: what state it is in, when it ends or renews, and the one button that fixes
/// it. [showCancel] adds the way out. In the last two days of a trial it says so instead: "Your
/// trial ends on 3 February. Subscribe to keep Plus." for a trial that needs no card, "Plus starts
/// on 3 February: €4.99 a month." for a store's. Near the end of a pass it offers the same one again:
/// "Plus ends on 14 April. Add 120 days for €11.99."
class PlanTile extends StatefulWidget {
  const PlanTile(this.session, this.plan, {super.key, this.showCancel = false, this.onSubscribe});

  final PurchaseSession session;
  final String plan;
  final bool showCancel;

  /// What the app does when the user taps Subscribe on a platform trial that is ending; without it
  /// no such button is drawn.
  final void Function(String plan)? onSubscribe;

  @override
  State<PlanTile> createState() => _PlanTileState();
}

class _PlanTileState extends State<PlanTile> {
  bool _failed = false;

  Future<void> _manage() async {
    final ok = await widget.session.openManage(widget.plan);
    if (mounted) setState(() => _failed = !ok);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final t = accountStringsFor(context, s);
    final e = s.view.value[widget.plan];
    if (e == null || e.state == 'none' || e.state == 'expired') return const SizedBox.shrink();
    final label = s.planLabel(widget.plan);
    final until = e.untilTime;
    final date = until == null ? '' : t.date(until, now: s.now());
    final byStore = const {'google', 'apple', 'test'}.contains(e.store);
    String text;
    var icon = Icons.check_circle_outline;
    String? action;
    switch (e.state) {
      case 'grace':
        text = t.graceBanner(label);
        icon = Icons.warning_amber_outlined;
        action = t.updatePayment;
      case 'on_hold':
        text = t.onHold(label);
        icon = Icons.error_outline;
        action = t.updatePayment;
      case 'paused':
        text = t.paused(label, date);
        icon = Icons.pause_circle_outline;
        action = t.resume;
      default:
        if (e.store == 'grant') {
          text = t.givenToYou(label);
        } else if (e.store == 'web') {
          text = t.boughtOnWeb(label);
        } else if (until == null) {
          text = t.running(label);
        } else if (e.state == 'canceled' || !e.renews) {
          text = t.endsOn(label, date);
        } else {
          text = t.renewsOn(label, date);
        }
    }
    var subscribe = false;
    if (!_attention.contains(e.state) && _trialEnding(s, e)) {
      icon = Icons.schedule;
      if (e.isPlatformTrial) {
        text = t.trialEnds(label, date);
        subscribe = widget.onSubscribe != null;
      } else {
        final price = s.priceOfPlan(widget.plan);
        text = t.trialStarts(
          label,
          date,
          price: price ?? '',
          period: price == null ? '' : t.periodPhrase(s.periodOfPlan(widget.plan)),
        );
      }
    }
    // A new pass counts from the end of the one that runs, so buying early loses no day.
    final again = s.passEnding(widget.plan) == null ? null : s.passAgain(widget.plan);
    if (again != null) {
      icon = Icons.schedule;
      text = '${t.endsOn(label, date)} ${t.addTime(t.days(again.days), again.product!.price)}';
    }
    final canCancel = widget.showCancel && byStore && e.renews && e.state == 'active';
    return _Panel(
      icon: icon,
      text: text,
      actions: [
        if (subscribe)
          FilledButton(onPressed: () => widget.onSubscribe!(widget.plan), child: Text(t.subscribe)),
        if (again != null)
          FilledButton(
            onPressed: s.status.isOpen ? null : () => s.buyPassAgain(widget.plan),
            child: Text(t.buyAgain),
          ),
        if (action != null && byStore) FilledButton(onPressed: _manage, child: Text(action)),
        if (canCancel) OutlinedButton(onPressed: _manage, child: Text(t.cancel(label))),
      ],
      extra: _failed
          ? [
              Text(t.manageFailed),
              if (s.manageFallback(widget.plan) != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => s.openLink(s.manageFallback(widget.plan)!),
                    child: Text(t.openInBrowser),
                  ),
                ),
            ]
          : const [],
    );
  }
}

/// A rise of the price the store will make at the next renewal, from the signed answer: "From 3
/// March: €5.99 a month." and the store's own page behind it. Where the store holds the plan to the
/// user's answer it says that, without it, the plan ends then. Draws nothing when the plan has no
/// rise ahead.
class PriceRiseTile extends StatefulWidget {
  const PriceRiseTile(this.session, this.plan, {super.key});

  final PurchaseSession session;
  final String plan;

  @override
  State<PriceRiseTile> createState() => _PriceRiseTileState();
}

class _PriceRiseTileState extends State<PriceRiseTile> {
  bool _failed = false;

  Future<void> _open() async {
    final ok = await widget.session.openManage(widget.plan);
    if (mounted) setState(() => _failed = !ok);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final change = s.view.value[widget.plan]?.priceChange;
    if (change == null) return const SizedBox.shrink();
    final t = accountStringsFor(context, s);
    final locale = s.locale ?? Localizations.maybeLocaleOf(context) ?? const Locale('en');
    final at = change.atTime;
    final date = at == null ? '' : t.date(at, now: s.now());
    final label = s.planLabel(widget.plan);
    final words = StringBuffer(
      t.priceRises(
        plan: label,
        date: date,
        price: formatMoney(change.price, change.currency, locale),
        period: t.periodPhrase(s.periodOfPlan(widget.plan)),
      ),
    );
    if (change.needsConsent) words.write(' ${t.priceRisesNeedsConsent(plan: label, date: date)}');
    return _Panel(
      icon: change.needsConsent ? Icons.warning_amber_outlined : Icons.info_outline,
      text: words.toString(),
      actions: [
        if (const {'google', 'apple', 'test'}.contains(s.view.value[widget.plan]?.store))
          change.needsConsent
              ? FilledButton(onPressed: _open, child: Text(t.agreeInStore))
              : OutlinedButton(onPressed: _open, child: Text(t.seePriceInStore)),
      ],
      extra: _failed
          ? [
              Text(t.manageFailed),
              if (s.manageFallback(widget.plan) != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => s.openLink(s.manageFallback(widget.plan)!),
                    child: Text(t.openInBrowser),
                  ),
                ),
            ]
          : const [],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.icon,
    required this.text,
    this.actions = const [],
    this.extra = const [],
  });

  final IconData icon;
  final String text;
  final List<Widget> actions;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    return MaterialScope(
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(child: Icon(icon)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(text)),
                  ],
                ),
                ...extra,
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
