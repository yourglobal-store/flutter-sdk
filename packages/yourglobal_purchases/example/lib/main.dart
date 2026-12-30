// Three plants are free. The fourth needs Plus, so "Add a plant" opens the paywall.
import 'package:material_ui/material_ui.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

import 'simulated.dart';

Future<void> main() async {
  // In your own app, make the session as the README shows. This one needs no account and no app store.
  final session = await simulatedSession();
  runApp(WindowsillApp(session: session));
}

class WindowsillApp extends StatelessWidget {
  const WindowsillApp({super.key, required this.session});

  final PurchaseSession session;

  static ThemeData _theme(Brightness brightness) =>
      ThemeData(colorSchemeSeed: const Color(0xFF2E5A3C), brightness: brightness);

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Windowsill',
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: Windowsill(session: session),
  );
}

class Windowsill extends StatefulWidget {
  const Windowsill({super.key, required this.session});

  final PurchaseSession session;

  @override
  State<Windowsill> createState() => _WindowsillState();
}

class _WindowsillState extends State<Windowsill> {
  static const _free = 3;
  static const _names = ['Fern', 'Monstera', 'Olive tree', 'Snake plant', 'Basil', 'Aloe'];
  int _count = _free;

  Future<void> _addPlant() async {
    final session = widget.session;
    if (_count >= _free) {
      // Opens the paywall of this placement, unless the user has Plus already.
      final outcome = await presentPaywallIfNeeded(
        context,
        session: session,
        placement: 'add_plant',
        plan: 'plus',
      );
      if (!mounted || !outcome.unlocked) return;
    }
    setState(() => _count++);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<EntitlementView>(
    // What the user may use now. It changes when a purchase comes through and when a plan ends.
    valueListenable: widget.session.view,
    builder: (context, view, _) {
      final plus = view.isActive('plus');
      return Scaffold(
        appBar: AppBar(title: const Text('Your windowsill')),
        body: ListView(
          children: [
            // Says it when a payment failed or a plan has ended. Otherwise it draws nothing.
            PlanBanner(widget.session),
            for (var i = 0; i < _count; i++)
              ListTile(
                leading: const Icon(Icons.local_florist),
                title: Text(_names[i % _names.length]),
              ),
            ListTile(
              leading: Icon(plus ? Icons.add : Icons.lock_outline),
              title: const Text('Add a plant'),
              subtitle: Text(plus ? 'Plus is on' : '$_free of $_free free plants'),
              onTap: _addPlant,
            ),
          ],
        ),
      );
    },
  );
}
