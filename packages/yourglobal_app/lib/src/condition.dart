// One grammar for a rule: `all`, `any`, `not` or a test of a field. The backend reads the same one,
// and both are held to test/fixtures/app-conditions.fixtures.json (test/condition_test.dart). A paywall
// component's `when` is such a rule, and the phone knows the fields only it can: selected_package,
// intro_offer, width, dark.

/// Whether [rule] is true of somebody whose known fields are [facts]. A rule that does not read, or
/// names a field nobody knows the grammar of, is false. A field with no value fails every test but
/// `is_not`, `not_in` and `missing`.
bool conditionHolds(Object? rule, Map<String, Object?> facts) {
  if (rule is! Map) return false;
  final all = rule['all'], any = rule['any'], not = rule['not'];
  if (all is List && all.isNotEmpty) return all.every((r) => conditionHolds(r, facts));
  if (any is List && any.isNotEmpty) return any.any((r) => conditionHolds(r, facts));
  if (not != null) return !conditionHolds(not, facts);
  final field = rule['field'], op = rule['op'], want = rule['value'];
  if (field is! String || op is! String) return false;
  final kind = _kindOf(field);
  if (kind == null) return false;
  final have = facts[field];
  final known = have != null;
  if (op == 'known') return known;
  if (op == 'missing') return !known;
  if (!known) return op == 'is_not' || op == 'not_in';
  switch (kind) {
    case _Kind.number:
      final a = _number(have), b = _number(want);
      return a != null && b != null && _ordered(op, a.compareTo(b));
    case _Kind.version:
      final a = _version('$have'), b = _version('$want');
      return a != null && b != null && _ordered(op, _compareVersions(a, b));
    case _Kind.flag:
      return have is bool && want is bool && op == 'is' && have == want;
    case _Kind.text:
      final a = '$have';
      switch (op) {
        case 'in':
          return _texts(want).contains(a);
        case 'not_in':
          return !_texts(want).contains(a);
      }
      if (want is! String) return false;
      return switch (op) {
        'is' => a == want,
        'is_not' => a != want,
        'contains' => a.contains(want),
        _ => false,
      };
  }
}

enum _Kind { text, number, version, flag }

const _fields = <String, _Kind>{
  'country': _Kind.text,
  'locale': _Kind.text,
  'platform': _Kind.text,
  'app_version': _Kind.version,
  'plan': _Kind.text,
  'plan_state': _Kind.text,
  'spent_eur': _Kind.number,
  'purchases': _Kind.number,
  'days_since_first_seen': _Kind.number,
  'days_since_last_payment': _Kind.number,
  'signed_in': _Kind.flag,
  'trial_used': _Kind.flag,
  'selected_package': _Kind.text,
  'intro_offer': _Kind.flag,
  'width': _Kind.number,
  'dark': _Kind.flag,
};

_Kind? _kindOf(String field) {
  if (field.startsWith('attributes.') && field.length > 11 && field.length <= 51) return _Kind.text;
  return _fields[field];
}

num? _number(Object? v) => v is num ? v : null;

List<String> _texts(Object? v) =>
    v is List && v.every((x) => x is String) ? v.cast<String>() : const [];

bool _ordered(String op, int c) => switch (op) {
  'is' => c == 0,
  'is_not' => c != 0,
  'gt' => c > 0,
  'gte' => c >= 0,
  'lt' => c < 0,
  'lte' => c <= 0,
  _ => false,
};

final _versionRe = RegExp(r'^[0-9]{1,6}(\.[0-9]{1,6}){0,3}([-+][0-9A-Za-z.-]{1,30})?$');

List<int>? _version(String s) {
  if (!_versionRe.hasMatch(s)) return null;
  final core = s.split(RegExp(r'[-+]')).first;
  return core.split('.').map(int.parse).toList();
}

int _compareVersions(List<int> a, List<int> b) {
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}
