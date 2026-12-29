// Before an account is deleted: the store keeps charging after it, so say so, link to the store's
// cancel page, then let the user continue or go back.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../material_scope.dart';
import '../session/purchase_session.dart';
import 'plan_banner.dart';

/// Shows the dialog and answers true when the user chose Continue. Says the store keeps charging
/// unless the session knows nothing is being charged. An app that knows better than the session
/// (its own account record says a store subscription runs, and the signed answer is not here yet)
/// gives [charging]. An app that has its own words for the dialog gives [title], [body] (said
/// first, and the store's notice follows it when a store is charging) and [confirmLabel] (its
/// Continue), and [confirmStyle] when the button should look as the app's deleting buttons do.
Future<bool> confirmDeleteAccount(
  BuildContext context,
  PurchaseSession session, {
  bool? charging,
  String? title,
  String? body,
  String? confirmLabel,
  ButtonStyle? confirmStyle,
}) async {
  final t = accountStringsFor(context, session);
  final isCharging = charging ?? session.storeMayBeCharging;
  final plan = session.currentPlan ?? '';
  final answer = await showDialogAnywhere<bool>(
    context,
    builder: (context) {
      var failed = false;
      return StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title ?? t.deleteTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (body != null) Text(body),
                if (body != null && isCharging) const SizedBox(height: 12),
                if (body == null || isCharging) Text(isCharging ? t.deleteBody : t.deleteBodyPlain),
                if (isCharging)
                  TextButton(
                    onPressed: () async {
                      final ok = await session.openManage(plan);
                      setState(() => failed = !ok);
                    },
                    child: Text(t.openCancelPage),
                  ),
                if (failed) Text(t.manageFailed),
                if (failed && session.manageFallback(plan) != null)
                  TextButton(
                    onPressed: () => session.openLink(session.manageFallback(plan)!),
                    child: Text(t.openInBrowser),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(t.back)),
            FilledButton(
              style: confirmStyle,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel ?? t.cont),
            ),
          ],
        ),
      );
    },
  );
  return answer ?? false;
}

/// The same notice as a block of a screen, for an app whose delete screen says it before anybody
/// presses a button: that the store keeps charging, and a button to the store's cancel page. Draws
/// nothing when nothing is charged ([charging] false, or the session knows nothing is, as in
/// [confirmDeleteAccount]).
class StoreKeepsChargingNotice extends StatefulWidget {
  const StoreKeepsChargingNotice({super.key, required this.session, this.charging});

  final PurchaseSession session;
  final bool? charging;

  @override
  State<StoreKeepsChargingNotice> createState() => _StoreKeepsChargingNoticeState();
}

class _StoreKeepsChargingNoticeState extends State<StoreKeepsChargingNotice> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.session, widget.session.view]),
      builder: (context, _) {
        final session = widget.session;
        if (!(widget.charging ?? session.storeMayBeCharging)) return const SizedBox.shrink();
        final t = accountStringsFor(context, session);
        final plan = session.currentPlan ?? '';
        return MaterialScope(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.deleteBody),
              TextButton(
                onPressed: () async {
                  final ok = await session.openManage(plan);
                  if (mounted) setState(() => _failed = !ok);
                },
                child: Text(t.openCancelPage),
              ),
              if (_failed) Text(t.manageFailed),
              if (_failed && session.manageFallback(plan) != null)
                TextButton(
                  onPressed: () => session.openLink(session.manageFallback(plan)!),
                  child: Text(t.openInBrowser),
                ),
            ],
          ),
        );
      },
    );
  }
}
