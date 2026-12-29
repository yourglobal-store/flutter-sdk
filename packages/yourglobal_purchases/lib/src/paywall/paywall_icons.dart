// The one table from a document's icon names (Phosphor's names, the set the dashboard draws) to
// Flutter's Material icons. A test holds every name a document may use to an entry. An unknown name
// is drawn as a dot.
import 'package:flutter/widgets.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show Icons;

/// Document icon name to Material icon.
const Map<String, IconData> paywallIcons = {
  'bell': Icons.notifications_outlined,
  'lightning': Icons.bolt,
  'star': Icons.star_rounded,
  'check': Icons.check,
  'check-circle': Icons.check_circle,
  'shield-check': Icons.verified_user,
  'clock': Icons.schedule,
  'calendar': Icons.calendar_today,
  'map-pin': Icons.place,
  'heart': Icons.favorite,
  'infinity': Icons.all_inclusive,
  'lock-open': Icons.lock_open,
  'cloud-check': Icons.cloud_done,
  'download': Icons.download,
  'chart-line': Icons.show_chart,
  'users': Icons.group,
  'gift': Icons.card_giftcard,
  'sparkle': Icons.auto_awesome,
  'wifi-slash': Icons.wifi_off,
  'x': Icons.close,
};

/// An icon of the document, always decorative (its meaning is in the words beside it): [name] at
/// [size] in [colour].
Widget paywallIcon(String? name, {required double size, required Color colour}) {
  final data = name == null ? null : paywallIcons[name];
  return ExcludeSemantics(
    child: data != null
        ? Icon(data, size: size, color: colour)
        : SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Container(
                width: size / 4,
                height: size / 4,
                decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
              ),
            ),
          ),
  );
}
