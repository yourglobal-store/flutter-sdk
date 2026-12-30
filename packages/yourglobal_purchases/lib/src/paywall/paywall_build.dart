// From a node of the document to a widget: the one place that decides whether a component is drawn
// (known, its `when` true), and that wraps it for the editor's preview (a tap says the component's
// path; one component is outlined).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:yourglobal_app/yourglobal_app.dart' show conditionHolds;

import 'paywall_app_part.dart';
import 'paywall_basic.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';
import 'paywall_interactive.dart';
import 'paywall_packages.dart';
import 'paywall_purchase.dart';

/// The text of a role, in [colour]: Material's own text theme (so the app's font and the test font
/// apply), sized by the role.
TextStyle paywallTextStyle(BuildContext context, String role, Color colour) {
  final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
  return switch (role) {
    'title' => base.copyWith(
      color: colour,
      fontSize: 28,
      fontWeight: FontWeight.w700,
      height: 1.2,
      letterSpacing: 0,
    ),
    'heading' => base.copyWith(
      color: colour,
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 1.25,
      letterSpacing: 0,
    ),
    'caption' => base.copyWith(
      color: colour,
      fontSize: 13,
      fontWeight: FontWeight.w400,
      height: 1.3,
      letterSpacing: 0,
    ),
    _ => base.copyWith(
      color: colour,
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 1.4,
      letterSpacing: 0,
    ),
  };
}

/// The widgets of [nodes] that are drawn, each at the path `[prefix][index]`; one that is not
/// (unknown, `when` false, nothing to say) leaves no gap. [prefix] is like `steps[0].body` or
/// `steps[0].body[2].children`.
List<Widget> buildNodes(
  BuildContext context,
  PaywallEnv env,
  List<PaywallNode> nodes,
  String prefix,
) => [for (final (_, w) in buildIndexed(context, env, nodes, prefix)) w];

/// The same with each widget's index in the document, for a container that must map a path back to
/// what it drew (a page, a tab).
List<(int, Widget)> buildIndexed(
  BuildContext context,
  PaywallEnv env,
  List<PaywallNode> nodes,
  String prefix,
) {
  final out = <(int, Widget)>[];
  for (var i = 0; i < nodes.length; i++) {
    final w = buildNode(context, env, nodes[i], '$prefix[$i]');
    if (w != null) out.add((i, w));
  }
  return out;
}

const _containers = {'stack', 'carousel', 'tabs', 'features', 'timeline'};

/// One component, or null when it is not drawn: a type this build does not know, a `when` that is
/// not true here, or a component with nothing to show.
Widget? buildNode(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  if (!node.known) return null;
  if (node.when != null && !conditionHolds(node.when, env.facts)) return null;
  final Widget? w = switch (node.type) {
    'stack' => buildStack(context, env, node, path),
    'text' => buildText(context, env, node),
    'image' => buildImage(context, env, node),
    'video' => buildVideo(context, env, node),
    'app_part' => buildAppPart(context, env, node),
    'icon' => buildIcon(context, env, node),
    'features' => buildFeatures(context, env, node, path),
    'timeline' => buildTimeline(context, env, node, path),
    'quote' => buildQuote(context, env, node),
    'carousel' => buildCarousel(context, env, node, path),
    'tabs' => buildTabs(context, env, node, path),
    'switch' => buildSwitch(context, env, node),
    'countdown' => buildCountdown(context, env, node),
    'packages' => buildPackages(context, env, node),
    'purchase' => buildPurchase(context, env, node),
    'button' => buildButton(context, env, node),
    'divider' => buildDivider(context, env),
    'space' => buildSpace(node),
    _ => null,
  };
  if (w == null) return null;
  return outlined(env, path, pickable(env, path, w, container: _containers.contains(node.type)));
}

/// In the editor's preview a tap on a component says its path and nothing else happens. A container
/// only reports a tap that no component inside it took: the deepest one wins.
Widget pickable(PaywallEnv env, String path, Widget child, {bool container = false}) {
  if (!env.picking) return child;
  return GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => env.onPick!(path),
    child: container ? child : AbsorbPointer(child: child),
  );
}

/// The outline of the component the editor points at: a 2 px line and a square at each corner, so
/// it does not rest on colour alone.
Widget outlined(PaywallEnv env, String path, Widget child) {
  if (env.highlight != path) return child;
  return CustomPaint(
    foregroundPainter: _OutlinePainter(line: env.colours.accent, ground: env.colours.background),
    child: child,
  );
}

class _OutlinePainter extends CustomPainter {
  const _OutlinePainter({required this.line, required this.ground});

  final Color line;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // A light line under the accent one keeps it visible on any ground.
    canvas.drawRect(
      rect.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = ground.withValues(alpha: 0.9),
    );
    canvas.drawRect(
      rect.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = line,
    );
    const s = 8.0;
    final fill = Paint()..color = line;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ground;
    for (final c in [
      rect.topLeft,
      rect.topRight - const Offset(s, 0),
      rect.bottomLeft - const Offset(0, s),
      rect.bottomRight - const Offset(s, s),
    ]) {
      final r = c & const Size(s, s);
      canvas.drawRect(r, fill);
      canvas.drawRect(r, edge);
    }
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => old.line != line || old.ground != ground;
}
