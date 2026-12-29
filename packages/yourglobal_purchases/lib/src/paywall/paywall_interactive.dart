// The components with a state of their own: carousel, tabs, switch and countdown.
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'paywall_build.dart';
import 'paywall_document.dart';
import 'paywall_env.dart';

/// Whether [highlight] is [prefix] itself or something inside it.
bool _within(String? highlight, String prefix) =>
    highlight != null &&
    (highlight == prefix || highlight.startsWith('$prefix.') || highlight.startsWith('$prefix['));

// ---- carousel ----

Widget? buildCarousel(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  final kids = buildIndexed(context, env, node.children, '$path.children');
  if (kids.isEmpty) return null;
  final seconds = (node.number('seconds') ?? 5).clamp(3, 30).round();
  return _Carousel(
    env: env,
    path: path,
    pages: kids,
    seconds: seconds,
    sizer: buildIndexed(context, env, node.children, '$path.children'),
  );
}

class _Carousel extends StatefulWidget {
  const _Carousel({
    required this.env,
    required this.path,
    required this.pages,
    required this.seconds,
    required this.sizer,
  });

  final PaywallEnv env;
  final String path;
  final List<(int, Widget)> pages;
  final List<(int, Widget)> sizer;
  final int seconds;

  @override
  State<_Carousel> createState() => _CarouselState();
}

class _CarouselState extends State<_Carousel> {
  final _controller = PageController();
  Timer? _timer;
  int _page = 0;
  bool _touched = false;
  String? _seenHighlight;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTimer();
  }

  @override
  void didUpdateWidget(_Carousel old) {
    super.didUpdateWidget(old);
    if (old.seconds != widget.seconds) _syncTimer(restart: true);
    // The editor pointing at a page shows that page.
    final h = widget.env.highlight;
    if (h != _seenHighlight) {
      _seenHighlight = h;
      for (var p = 0; p < widget.pages.length; p++) {
        if (_within(h, '${widget.path}.children[${widget.pages[p].$1}]') &&
            p != _page &&
            _controller.hasClients) {
          _controller.jumpToPage(p);
          break;
        }
      }
    }
  }

  void _syncTimer({bool restart = false}) {
    // Moving by itself stops under reduced motion, in the editor's picking mode, and for good once
    // a finger has touched it.
    final still =
        _touched ||
        widget.env.picking ||
        MediaQuery.disableAnimationsOf(context) ||
        widget.pages.length < 2;
    if (still) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null && !restart) return;
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: widget.seconds), (_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateToPage(
        (_page + 1) % widget.pages.length,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final env = widget.env;
    final n = widget.pages.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Listener(
          onPointerDown: (_) {
            _touched = true;
            _syncTimer();
          },
          child: Stack(
            children: [
              // Every page laid out, none shown: the carousel is as tall as its tallest page, which
              // a PageView cannot work out itself.
              Visibility(
                visible: false,
                maintainSize: true,
                maintainState: true,
                maintainAnimation: true,
                child: ExcludeSemantics(
                  child: ExcludeFocus(
                    child: Stack(children: [for (final (_, w) in widget.sizer) w]),
                  ),
                ),
              ),
              Positioned.fill(
                child: PageView(
                  controller: _controller,
                  onPageChanged: (p) => setState(() => _page = p),
                  children: [
                    for (final (_, w) in widget.pages)
                      Align(alignment: Alignment.topCenter, child: w),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          container: true,
          label: env.strings.pageOf(_page + 1, n),
          child: ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < n; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 20 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _page
                          ? env.colours.accent
                          : env.colours.muted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---- tabs ----

Widget? buildTabs(BuildContext context, PaywallEnv env, PaywallNode node, String path) {
  final shown = [
    for (var i = 0; i < node.items.length; i++)
      if (env.words(node.items[i].text('words')).isNotEmpty) i,
  ];
  if (shown.isEmpty) return null;
  return _Tabs(env: env, node: node, path: path, shown: shown);
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.env, required this.node, required this.path, required this.shown});

  final PaywallEnv env;
  final PaywallNode node;
  final String path;

  /// The document indexes of the tabs that have a title.
  final List<int> shown;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  int _tab = 0;
  String? _seenHighlight;

  @override
  void didUpdateWidget(_Tabs old) {
    super.didUpdateWidget(old);
    final h = widget.env.highlight;
    if (h != _seenHighlight) {
      _seenHighlight = h;
      for (final i in widget.shown) {
        if (_within(h, '${widget.path}.items[$i]')) {
          _tab = i;
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final env = widget.env;
    final current = widget.shown.contains(_tab) ? _tab : widget.shown.first;
    final c = env.colours;
    final headers = <Widget>[];
    for (final i in widget.shown) {
      final on = i == current;
      final label = env.words(widget.node.items[i].text('words'));
      final header = InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _tab = i),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? c.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: paywallTextStyle(
              context,
              'body',
              on ? c.onAccent : c.text,
            ).copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w400),
          ),
        ),
      );
      headers.add(
        Semantics(
          button: true,
          selected: on,
          inMutuallyExclusiveGroup: true,
          label: label,
          onTap: () => setState(() => _tab = i),
          child: outlined(
            env,
            '${widget.path}.items[$i]',
            pickable(env, '${widget.path}.items[$i]', ExcludeSemantics(child: header)),
          ),
        ),
      );
    }
    final body = buildNodes(
      context,
      env,
      widget.node.items[current].children,
      '${widget.path}.items[$current].children',
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: headers,
          ),
        ),
        ...body,
      ],
    );
  }
}

// ---- switch ----

Widget? buildSwitch(BuildContext context, PaywallEnv env, PaywallNode node) {
  final words = env.words(node.text('words'));
  final on = node.text('on'), off = node.text('off');
  if (words.isEmpty || on == null || off == null) return null;
  final value = env.host.selectedId == on;
  final target = value ? off : on;
  final product = env.packages.where((p) => p.id == target).firstOrNull?.product;
  final enabled = product != null;
  final c = env.colours;
  return MergeSemantics(
    child: Row(
      children: [
        Expanded(
          child: Text(words, style: paywallTextStyle(context, 'body', enabled ? c.text : c.muted)),
        ),
        const SizedBox(width: 12),
        Switch(
          value: value,
          onChanged: enabled ? (v) => env.host.select(v ? on : off) : null,
          thumbColor: WidgetStatePropertyAll(value ? c.onAccent : c.muted),
          trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.accent : c.surface,
          ),
          trackOutlineColor: WidgetStatePropertyAll(value ? c.accent : c.muted),
          // A tick in the thumb says "on" without colour.
          thumbIcon: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? const Icon(Icons.check, size: 16) : null,
          ),
        ),
      ],
    ),
  );
}

// ---- countdown ----

Widget? buildCountdown(BuildContext context, PaywallEnv env, PaywallNode node) {
  final words = env.words(node.text('words'));
  final endsAt = DateTime.tryParse(node.text('ends_at') ?? '');
  // It exists only for a real end: no end, or one that has passed, draws nothing.
  if (endsAt == null || !endsAt.isAfter(env.host.now())) return null;
  return _Countdown(env: env, words: words, endsAt: endsAt);
}

class _Countdown extends StatefulWidget {
  const _Countdown({required this.env, required this.words, required this.endsAt});

  final PaywallEnv env;
  final String words;
  final DateTime endsAt;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!widget.endsAt.isAfter(widget.env.host.now())) {
        _timer?.cancel();
        _timer = null;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final env = widget.env;
    final left = widget.endsAt.difference(env.host.now());
    if (left <= Duration.zero) return const SizedBox.shrink();
    final d = left.inDays, h = left.inHours % 24, m = left.inMinutes % 60, s = left.inSeconds % 60;
    final clock = '${d > 0 ? '${d}d ' : ''}${_two(h)}:${_two(m)}:${_two(s)}';
    final spoken = '${d > 0 ? '${d}d ' : ''}${_two(h)}:${_two(m)}';
    final c = env.colours;
    return Semantics(
      container: true,
      label: widget.words,
      value: spoken,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              if (widget.words.isNotEmpty)
                Text(
                  widget.words,
                  style: paywallTextStyle(context, 'body', c.text),
                  textAlign: TextAlign.center,
                ),
              Text(
                clock,
                style: paywallTextStyle(
                  context,
                  'heading',
                  c.accent,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
