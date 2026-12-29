// The account center: where each plan stands in words, and every way out and back: cancel (one tap
// to the store), update payment, resume, restore, a refund where the store has a page for it, a
// change of plan, and support with a number that is not the proof. Nothing here knows a store: the
// session does, and answers.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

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

  @override
  State<AccountCenter> createState() => _AccountCenterState();
}

class _AccountCenterState extends State<AccountCenter> {
  bool _restoring = false;

  PurchaseSession get s => widget.session;

  Future<void> _restore() async {
    setState(() => _restoring = true);
    await s.restore();
    if (mounted) setState(() => _restoring = false);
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
            const Divider(height: 32),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(onPressed: _restoring ? null : _restore, child: Text(t.restore)),
                if (s.canRequestRefund)
                  OutlinedButton(
                    onPressed: () => s.openLink(PurchaseSession.refundUri),
                    child: Text(t.refund),
                  ),
              ],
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
