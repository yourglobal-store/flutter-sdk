// The account center: where each plan stands in words, and every way out and back: cancel (one tap
// to the store), update payment, resume, restore, a refund where the store has a page for it, a
// change of plan, and support with a number that is not the proof. Nothing here knows a store: the
// session does, and answers.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../material_scope.dart';
import '../model.dart';
import '../session/purchase_session.dart';
import 'plan_banner.dart';

/// What the app does when the user asks for support after a refused purchase: [reference] is the
/// attempt's number (never the proof).
typedef ContactSupport = void Function(String? reference);

class AccountCenter extends StatefulWidget {
  const AccountCenter({
    super.key,
    required this.session,
    this.onContactSupport,
    this.supportButton,
    this.onSubscribe,
    this.showRedeemCode = false,
    this.showBalances = false,
    this.actions = const [],
  });

  final PurchaseSession session;

  /// Opens the app's own support conversation with the reference. Without it no default Contact
  /// support button is drawn.
  final ContactSupport? onContactSupport;

  /// A button of the app's own, drawn under a refused purchase.
  final Widget? supportButton;

  /// What the app does when the user taps Subscribe on a platform trial that is ending (usually:
  /// open its paywall). Without it the words are drawn with no button.
  final void Function(String plan)? onSubscribe;

  /// Draws "Redeem a code", which opens the store's own place for it. Set it when you hand out offer
  /// codes in App Store Connect or promo codes in the Play Console.
  final bool showRedeemCode;

  /// Draws the user's coins and credits, for an app that has them.
  final bool showBalances;

  /// Buttons of the app's own, drawn after Restore purchases.
  final List<Widget> actions;

  @override
  State<AccountCenter> createState() => _AccountCenterState();
}

class _AccountCenterState extends State<AccountCenter> {
  bool _restoring = false;
  bool _codeFailed = false;

  PurchaseSession get s => widget.session;

  Future<void> _restore() async {
    setState(() => _restoring = true);
    await s.restore();
    if (mounted) setState(() => _restoring = false);
  }

  Future<void> _redeem() async {
    final ok = await s.redeemCode();
    if (mounted) setState(() => _codeFailed = !ok);
  }

  @override
  Widget build(BuildContext context) => MaterialScope(child: _content());

  Widget _content() {
    return ListenableBuilder(
      listenable: Listenable.merge([s, s.view]),
      builder: (context, _) {
        final t = accountStringsFor(context, s);
        final answer = s.view.value.answer;
        final plans = answer == null
            ? const <String>[]
            : [
                for (final e in answer.byName.values)
                  if (e.state != 'none' && e.state != 'expired') e.name,
              ];
        final change = s.pendingChange;
        final status = s.status;
        final refused = status is PurchaseRefused || s.hasRefused;
        final another =
            s.lastRestore == RestoreOutcome.anotherAccount ||
            (status is PurchaseRefused && status.belongsToAnotherAccount);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Semantics(
              header: true,
              child: Text(t.title, style: Theme.of(context).textTheme.titleLarge),
            ),
            const SizedBox(height: 8),
            PlanNoticeCard(s),
            // "No plan" is something the backend says. Without its answer nobody knows.
            if (plans.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  answer != null || !s.signedIn
                      ? t.noPlan
                      : s.checkingPlan
                      ? t.checkingPlan
                      : t.planNotRead,
                ),
              ),
            if (answer == null && s.signedIn && !s.checkingPlan)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(onPressed: s.refreshEntitlements, child: Text(t.tryAgain)),
              ),
            for (final p in plans) ...[
              PlanTile(s, p, showCancel: true, onSubscribe: widget.onSubscribe),
              PriceRiseTile(s, p),
            ],
            if (change != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  t.changesTo(t.periodWord(change.period), t.date(change.date, now: s.now())),
                ),
              ),
            if (status is PurchasePending)
              Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(t.pendingBody)),
            if (status is PurchaseDeferred || status is PurchaseVerifying)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(t.deferredBody),
              ),
            if (refused) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(another ? t.belongsToAnother : t.refusedBody),
              ),
              if (s.supportReference != null) Text(t.reference(s.supportReference!)),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (another) FilledButton(onPressed: s.signIn, child: Text(t.signInToIt)),
                    OutlinedButton(onPressed: s.retryRefused, child: Text(t.tryAgain)),
                    if (widget.onContactSupport != null)
                      OutlinedButton(
                        onPressed: () => widget.onContactSupport!(s.supportReference),
                        child: Text(t.contactSupport),
                      ),
                    ?widget.supportButton,
                  ],
                ),
              ),
            ],
            if (widget.showBalances) _Balances(s),
            const Divider(height: 32),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(onPressed: _restoring ? null : _restore, child: Text(t.restore)),
                if (widget.showRedeemCode && s.canRedeemCode)
                  OutlinedButton(onPressed: _redeem, child: Text(t.redeemCode)),
                if (s.canRequestRefund)
                  OutlinedButton(
                    onPressed: () => s.openLink(PurchaseSession.refundUri),
                    child: Text(t.refund),
                  ),
                ...widget.actions,
              ],
            ),
            if (_codeFailed)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(t.redeemFailed)),
              ),
            if (s.lastRestore != null && !refused)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(switch (s.lastRestore!) {
                    RestoreOutcome.found => t.restoreFound,
                    RestoreOutcome.nothing => t.restoreNothing,
                    RestoreOutcome.anotherAccount => t.belongsToAnother,
                  }),
                ),
              ),
            if (!s.signedIn) ...[
              const Divider(height: 32),
              Text(t.signedOutBody),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: s.signIn, child: Text(t.signIn)),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The user's coins and credits, asked for when it is drawn and again after each purchase. Nothing
/// while there is no answer, and nothing for a user who has none.
class _Balances extends StatefulWidget {
  const _Balances(this.session);

  final PurchaseSession session;

  @override
  State<_Balances> createState() => _BalancesState();
}

class _BalancesState extends State<_Balances> {
  List<({String key, String name, int balance})> _held = const [];
  late PurchaseStatus _last = widget.session.status;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    _ask();
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final now = widget.session.status;
    if (now is PurchaseEntitled && _last is! PurchaseEntitled) _ask();
    _last = now;
  }

  Future<void> _ask() async {
    final held = await widget.session.balances();
    if (mounted) setState(() => _held = held);
  }

  @override
  Widget build(BuildContext context) {
    if (_held.isEmpty) return const SizedBox.shrink();
    final t = accountStringsFor(context, widget.session);
    String amount(int n) {
      try {
        return NumberFormat.decimalPattern(t.language).format(n);
      } catch (_) {
        return '$n';
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Semantics(
            header: true,
            child: Text(t.balances, style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final c in _held) Text('${c.name.isEmpty ? c.key : c.name}: ${amount(c.balance)}'),
        ],
      ),
    );
  }
}
