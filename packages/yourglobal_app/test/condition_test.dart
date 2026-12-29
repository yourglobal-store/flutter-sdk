import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

// The backend and the dashboard's preview are tested against the same cases.
void main() {
  final file = File('test/fixtures/app-conditions.fixtures.json');
  final doc = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final facts = (doc['facts'] as Map).map(
    (k, v) => MapEntry(k as String, (v as Map).cast<String, Object?>()),
  );
  for (final c in (doc['cases'] as List).cast<Map>()) {
    test('condition: ${c['name']}', () {
      expect(conditionHolds(c['when'], facts[c['who']]!), c['want']);
    });
  }

  test('a rule that does not read is false', () {
    expect(conditionHolds(null, {}), isFalse);
    expect(conditionHolds({'field': 'nope', 'op': 'is', 'value': 'x'}, {'nope': 'x'}), isFalse);
    expect(conditionHolds({'field': 'dark', 'op': 'is', 'value': 'yes'}, {'dark': true}), isFalse);
  });

  test('what only the phone knows is a field like the others', () {
    final rule = {
      'all': [
        {'field': 'selected_package', 'op': 'is', 'value': 'year'},
        {'field': 'intro_offer', 'op': 'is', 'value': true},
        {'field': 'width', 'op': 'gte', 'value': 600},
        {
          'not': {'field': 'dark', 'op': 'is', 'value': true},
        },
      ],
    };
    expect(
      conditionHolds(rule, {
        'selected_package': 'year',
        'intro_offer': true,
        'width': 820,
        'dark': false,
      }),
      isTrue,
    );
    expect(
      conditionHolds(rule, {
        'selected_package': 'month',
        'intro_offer': true,
        'width': 820,
        'dark': false,
      }),
      isFalse,
    );
    expect(
      conditionHolds(rule, {
        'selected_package': 'year',
        'intro_offer': true,
        'width': 390,
        'dark': false,
      }),
      isFalse,
    );
  });
}
