// The components that hold no state of their own: stack, text, image, video, icon, features,
// timeline, quote, button, divider, space.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';
import 'paywall_icons.dart';

/// A stack of components in a column, or in a row that wraps (a row of three buttons must not
/// overflow at 200 percent text).
Widget? buildStack(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  final kids = buildNodes(context, env, node.children, '$path.children');
  if (kids.isEmpty) return null;
  final row = node.text('axis') == 'row';
  final gap = (node.number('gap') ?? 8).clamp(0, 64).toDouble();
  final pad = (node.number('padding') ?? 0).clamp(0, 64).toDouble();
  final align = node.text('align');
  Widget body;
  if (row) {
    body = SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: gap,
        runSpacing: gap,
        alignment: switch (align) {
          'center' => WrapAlignment.center,
          'end' => WrapAlignment.end,
          _ => WrapAlignment.start,
        },
        crossAxisAlignment: WrapCrossAlignment.center,
        children: kids,
      ),
    );
  } else {
    body = Column(
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      crossAxisAlignment: switch (align) {
        'start' => CrossAxisAlignment.start,
        'center' => CrossAxisAlignment.center,
        'end' => CrossAxisAlignment.end,
        _ => CrossAxisAlignment.stretch,
      },
      children: kids,
    );
  }
  final surface = node.text('surface');
  final radius = (node.number('radius') ?? 0).clamp(0, 48).toDouble();
  if (pad == 0 && surface == null) return body;
  return Container(
    padding: EdgeInsets.all(pad),
    decoration: surface == null
        ? null
        : BoxDecoration(
            color: env.colours.named(surface, env.colours.surface),
            borderRadius: BorderRadius.circular(radius),
          ),
    child: body,
  );
}

/// Words in a role. Nothing when the document has no text for the key in any language, and nothing
/// when a figure in it has nothing to say: "Free until {{first_charge}}" is not true without one.
Widget? buildText(BuildContext context, PaywallEnv env, PaywallNode node) {
  final text = env.words(node.text('words'), whole: true);
  if (text.isEmpty) return null;
  final role = node.text('role') ?? 'body';
  final colour = env.colours.named(node.text('colour'), env.colours.text);
  final w = Text(
    text,
    style: paywallTextStyle(context, role, colour),
    textAlign: switch (node.text('align')) {
      'center' => TextAlign.center,
      'end' => TextAlign.end,
      _ => TextAlign.start,
    },
  );
  return role == 'title' || role == 'heading' ? Semantics(header: true, child: w) : w;
}

/// What stands in for a picture the view cannot fetch: a box with its description.
Widget _placeholder(PaywallEnv env, String alt) => Container(
  color: env.colours.surface,
  alignment: Alignment.center,
  padding: const EdgeInsets.all(8),
  child: FittedBox(
    fit: BoxFit.scaleDown,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.image_outlined, color: env.colours.muted, size: 28),
        if (alt.isNotEmpty)
          Text(
            alt,
            textAlign: TextAlign.center,
            style: TextStyle(color: env.colours.muted, fontSize: 13),
          ),
      ],
    ),
  ),
);

Widget _picture(PaywallEnv env, String? asset, String alt, BoxFit fit) {
  final resolve = env.assetImage;
  if (asset == null || resolve == null) return _placeholder(env, alt);
  return Image(
    image: resolve(asset, dark: env.dark),
    fit: fit,
    width: double.infinity,
    height: double.infinity,
    semanticLabel: alt.isEmpty ? null : alt,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => _placeholder(env, alt),
  );
}

Widget? buildImage(BuildContext context, PaywallEnv env, PaywallNode node) {
  final alt = env.words(node.text('alt'));
  final asset = env.dark ? (node.text('asset_dark') ?? node.text('asset')) : node.text('asset');
  final ratio = (node.number('ratio') ?? 16 / 9).clamp(0.25, 4).toDouble();
  final radius = (node.number('radius') ?? 0).clamp(0, 48).toDouble();
  final fit = node.text('fit') == 'contain' ? BoxFit.contain : BoxFit.cover;
  final picture = ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: AspectRatio(aspectRatio: ratio, child: _picture(env, asset, alt, fit)),
  );
  // A picture with no description is decoration for a screen reader; one with a description says
  // it.
  return alt.isEmpty
      ? ExcludeSemantics(child: picture)
      : Semantics(
          image: true,
          label: alt,
          child: ExcludeSemantics(child: picture),
        );
}

/// The poster of a film with a play mark. Playing needs a video plugin this package does not depend
/// on, so a tap puts the app's own [PaywallEnv.videoPlayer] in its place, or hands the film's address
/// to [PaywallEnv.onPlayVideo]. With neither, a
/// film of the store opens in the browser through the host, which is the one place a user leaves
/// the app by a paywall's own picture; with no way to make an address, there is no play mark and no
/// tap.
Widget? buildVideo(BuildContext context, PaywallEnv env, PaywallNode node) {
  final alt = env.words(node.text('alt'));
  final asset = node.text('asset');
  final ratio = (node.number('ratio') ?? 16 / 9).clamp(0.25, 4).toDouble();
  final url = asset == null ? null : env.assetUrl?.call(asset);
  final https = url != null && url.scheme == 'https' && url.host.isNotEmpty;
  final playable = asset != null && (env.onPlayVideo != null || https);
  final poster = Stack(
    fit: StackFit.passthrough,
    children: [
      AspectRatio(aspectRatio: ratio, child: _picture(env, node.text('poster'), alt, BoxFit.cover)),
      if (playable)
        Positioned.fill(
          child: Center(
            child: Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(color: Color(0xB3000000), shape: BoxShape.circle),
              child: const Icon(Icons.play_arrow, color: Colors.white, size: 36),
            ),
          ),
        ),
    ],
  );
  final label = alt.isEmpty ? env.strings.playVideo : '${env.strings.playVideo}: $alt';
  Widget round(Widget child) => ClipRRect(borderRadius: BorderRadius.circular(12), child: child);
  final clipped = round(poster);
  if (!playable) {
    return Semantics(
      image: true,
      label: alt.isEmpty ? null : alt,
      child: ExcludeSemantics(child: clipped),
    );
  }
  Widget still(VoidCallback onTap) => Semantics(
    button: true,
    label: label,
    onTap: onTap,
    child: ExcludeSemantics(
      child: GestureDetector(onTap: onTap, child: clipped),
    ),
  );
  final player = env.videoPlayer;
  if (player != null && https && !env.picking) {
    return _Film(
      key: ValueKey('paywall-film-$asset'),
      still: still,
      playing: (context) => round(AspectRatio(aspectRatio: ratio, child: player(context, url))),
    );
  }
  return still(() => _playVideo(env, asset, url));
}

/// A film the app plays in the paywall: its picture until it is tapped, then the app's player.
class _Film extends StatefulWidget {
  const _Film({super.key, required this.still, required this.playing});

  final Widget Function(VoidCallback onTap) still;
  final WidgetBuilder playing;

  @override
  State<_Film> createState() => _FilmState();
}

class _FilmState extends State<_Film> {
  bool _playing = false;

  @override
  Widget build(BuildContext context) =>
      _playing ? widget.playing(context) : widget.still(() => setState(() => _playing = true));
}

void _playVideo(PaywallEnv env, String asset, Uri? url) {
  final play = env.onPlayVideo;
  if (play != null) {
    play(url ?? Uri.parse(asset));
  } else if (url != null) {
    env.host.openLink(url);
  }
}

Widget? buildIcon(BuildContext context, PaywallEnv env, PaywallNode node) {
  final size = (node.number('size') ?? 28).clamp(12, 96).toDouble();
  return Center(
    child: paywallIcon(
      node.text('icon'),
      size: size,
      colour: env.colours.named(node.text('colour'), env.colours.accent),
    ),
  );
}

/// A list of an icon and a line each, with an optional note under it.
Widget? buildFeatures(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  final rows = <Widget>[];
  for (var i = 0; i < node.items.length; i++) {
    final item = node.items[i];
    final words = env.words(item.text('words'), whole: true);
    if (words.isEmpty) continue;
    final note = env.words(item.text('note'), whole: true);
    final row = MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 1, end: 12),
            child: paywallIcon(item.text('icon'), size: 22, colour: env.colours.accent),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(words, style: paywallTextStyle(context, 'body', env.colours.text)),
                if (note.isNotEmpty)
                  Text(note, style: paywallTextStyle(context, 'caption', env.colours.muted)),
              ],
            ),
          ),
        ],
      ),
    );
    rows.add(outlined(env, '$path.items[$i]', pickable(env, '$path.items[$i]', row)));
  }
  if (rows.isEmpty) return null;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: rows,
  );
}

/// Steps joined by a line: an icon in a circle, then the words.
Widget? buildTimeline(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  final shown = <int>[
    for (var i = 0; i < node.items.length; i++)
      if (env.words(node.items[i].text('words'), whole: true).isNotEmpty) i,
  ];
  if (shown.isEmpty) return null;
  final rows = <Widget>[];
  for (final i in shown) {
    final item = node.items[i];
    final last = i == shown.last;
    final words = env.words(item.text('words'), whole: true);
    final note = env.words(item.text('note'), whole: true);
    final row = MergeSemantics(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 36,
              child: Column(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: env.colours.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: env.colours.accent, width: 1.5),
                    ),
                    child: paywallIcon(item.text('icon'), size: 18, colour: env.colours.accent),
                  ),
                  if (!last)
                    Expanded(
                      child: Container(width: 2, color: env.colours.muted.withValues(alpha: 0.4)),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: 12, top: 5, bottom: last ? 0 : 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(words, style: paywallTextStyle(context, 'body', env.colours.text)),
                    if (note.isNotEmpty)
                      Text(note, style: paywallTextStyle(context, 'caption', env.colours.muted)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    rows.add(outlined(env, '$path.items[$i]', pickable(env, '$path.items[$i]', row)));
  }
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: rows,
  );
}

Widget? buildQuote(BuildContext context, PaywallEnv env, PaywallNode node) {
  final words = env.words(node.text('words'), whole: true);
  if (words.isEmpty) return null;
  final author = env.words(node.text('author'), whole: true);
  final stars = (node.number('stars') ?? 0).round().clamp(0, 5);
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: env.colours.surface, borderRadius: BorderRadius.circular(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        if (stars > 0)
          Semantics(
            label: env.strings.stars(stars),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 5; i++)
                    Icon(
                      i < stars ? Icons.star : Icons.star_border,
                      size: 18,
                      color: env.colours.accent,
                    ),
                ],
              ),
            ),
          ),
        Text(
          words,
          style: paywallTextStyle(
            context,
            'body',
            env.colours.text,
          ).copyWith(fontStyle: FontStyle.italic),
        ),
        if (author.isNotEmpty)
          Text(author, style: paywallTextStyle(context, 'caption', env.colours.muted)),
      ],
    ),
  );
}

Widget buildDivider(BuildContext context, PaywallEnv env) =>
    Container(height: 1, color: env.colours.muted.withValues(alpha: 0.35));

Widget? buildSpace(PaywallNode node) =>
    SizedBox(height: (node.number('size') ?? 8).clamp(0, 96).toDouble());

/// Whether [url] is an address a button may open: https, with a host, and no name or password in
/// it.
Uri? httpsUrl(String? url) {
  if (url == null) return null;
  final u = Uri.tryParse(url);
  if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  return u;
}

Widget? buildButton(BuildContext context, PaywallEnv env, PaywallNode node) {
  final action = node.text('action');
  final label = env.words(node.text('words'));
  if (action == null || label.isEmpty) return null;
  Future<void> Function()? run;
  switch (action) {
    case 'restore':
      run = env.host.restore;
    case 'close':
      run = () async => env.onClose();
    case 'sign_in':
      if (env.host.signedIn) return null;
      run = env.host.signIn;
    case 'next':
      if (!env.hasNext) return null;
      run = () async => env.goNext();
    case 'back':
      if (!env.hasBack) return null;
      run = () async => env.goBack();
    case 'terms' || 'privacy' || 'link':
      final url = httpsUrl(node.text('url'));
      if (url == null) return null;
      run = () => env.host.openLink(url);
    case 'web_checkout':
      // The only place a web checkout is drawn, and only where the store's own rules allow it.
      if (!env.host.webCheckoutAllowed) return null;
      run = env.host.webCheckout;
    default:
      return null;
  }
  // Restore, Terms and Privacy are the small print of the foot: small text that shares a line
  // (wrapping only when it must), each still a 48 high target.
  final look = node.text('look') ?? 'filled';
  final small =
      look == 'plain' &&
      (action == 'restore' || action == 'terms' || action == 'privacy' || action == 'link');
  return _PaywallButton(label: label, look: look, run: run, colours: env.colours, small: small);
}

class _PaywallButton extends StatefulWidget {
  const _PaywallButton({
    required this.label,
    required this.look,
    required this.run,
    required this.colours,
    this.small = false,
  });

  final String label;
  final String look;
  final Future<void> Function() run;
  final PaywallColours colours;

  /// The small print: caption-size text, narrow padding, the target still 48 high.
  final bool small;

  @override
  State<_PaywallButton> createState() => _PaywallButtonState();
}

class _PaywallButtonState extends State<_PaywallButton> {
  bool _busy = false;

  Future<void> _tap() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.run();
    } catch (_) {
      // The session reports its own failures through its status; a button never throws into the
      // framework.
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colours;
    final text = Text(widget.label, textAlign: TextAlign.center);
    final onPressed = _busy ? null : _tap;
    const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)));
    const padding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 0);
    return switch (widget.look) {
      'outline' => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: c.accent,
          disabledForegroundColor: c.muted,
          side: BorderSide(color: _busy ? c.muted : c.accent, width: 1.5),
          minimumSize: const Size(48, 48),
          padding: padding,
          shape: shape,
          textStyle: labelStyle,
        ),
        child: text,
      ),
      'plain' => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: c.accent,
          disabledForegroundColor: c.muted,
          minimumSize: widget.small ? const Size(48, 48) : const Size(32, 32),
          padding: EdgeInsets.symmetric(horizontal: widget.small ? 4 : 12, vertical: 8),
          shape: shape,
          textStyle: labelStyle?.copyWith(
            fontSize: widget.small ? 13 : 16,
            fontWeight: FontWeight.w500,
          ),
        ),
        child: text,
      ),
      _ => FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.onAccent,
          disabledBackgroundColor: c.muted.withValues(alpha: 0.35),
          disabledForegroundColor: c.muted,
          minimumSize: const Size(48, 48),
          padding: padding,
          shape: shape,
          textStyle: labelStyle,
        ),
        child: text,
      ),
    };
  }
}
