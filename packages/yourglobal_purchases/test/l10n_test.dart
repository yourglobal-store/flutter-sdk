// The fixed words in every language: none missing, every figure in its place, lengths of time and
// dates as the language writes them.
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/src/l10n/account_words.dart';
import 'package:yourglobal_purchases/src/l10n/language.dart';
import 'package:yourglobal_purchases/src/l10n/paywall_words.dart';
import 'package:yourglobal_purchases/src/paywall/paywall_purchase.dart' show chargeLine;
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

const _seventeen = [
  'cs',
  'da',
  'de',
  'en',
  'es',
  'fi',
  'fr',
  'it',
  'ja',
  'ko',
  'nb',
  'nl',
  'pl',
  'pt',
  'sv',
  'tr',
  'zh',
];

PaywallStrings words(String code) => PaywallStrings.of(Locale(code));

Set<String> figures(String text) => {for (final m in RegExp(r'\{(\w+)\}').allMatches(text)) m[1]!};

const _year = StoreProduct(
  id: 'y',
  title: 'Y',
  price: '29,99 €',
  rawPrice: 29.99,
  currencyCode: 'EUR',
  period: 'P1Y',
);

StoreProduct _with(IntroOffer intro) => StoreProduct(
  id: 'y',
  title: 'Y',
  price: '29,99 €',
  rawPrice: 29.99,
  currencyCode: 'EUR',
  period: 'P1Y',
  intro: intro,
);

const _pass = StoreProduct(
  id: 'p',
  title: 'P',
  price: '4,99 €',
  rawPrice: 4.99,
  currencyCode: 'EUR',
);

void main() {
  for (final (name, all) in [('paywall', paywallWords), ('account', accountWords)]) {
    test('$name: 17 languages, each with every word and every figure of the English one', () {
      expect(all.keys.toList()..sort(), _seventeen);
      expect(languages.keys.toList()..sort(), _seventeen);
      final english = all['en']!;
      for (final e in all.entries) {
        expect(e.value.keys.toSet(), english.keys.toSet(), reason: e.key);
        for (final w in english.entries) {
          final text = e.value[w.key]!;
          expect(text.trim(), isNotEmpty, reason: '${e.key} ${w.key}');
          expect(figures(text), figures(w.value), reason: '${e.key} ${w.key}: $text');
        }
      }
    });
  }

  test('a language names every unit, for one and for more', () {
    for (final code in _seventeen) {
      final s = words(code);
      for (final unit in ['D', 'W', 'M', 'Y']) {
        for (final n in [1, 2, 3, 5, 6, 12, 22, 25]) {
          for (final text in [s.period('P$n$unit'), s.every('P$n$unit'), s.duration('P$n$unit')]) {
            expect(text, isNotEmpty, reason: '$code P$n$unit');
            expect(text, isNot(contains('{')), reason: '$code P$n$unit: $text');
          }
          if (n > 1) expect(s.duration('P$n$unit'), contains('$n'));
        }
        expect(s.planName('P1$unit'), isNotEmpty);
      }
      for (var m = 1; m <= 12; m++) {
        final date = s.date(DateTime(2027, m, 14), now: DateTime(2027, m, 1));
        expect(date, contains('14'), reason: '$code $m');
        expect(date, isNot(contains('2027')), reason: '$code $m: near, so no year');
        expect(s.date(DateTime(2027, m, 14)), contains('2027'));
      }
    }
  });

  test('Polish and Czech count one, a few and many', () {
    final pl = words('pl'), cs = words('cs');
    expect(
      [
        for (final n in [1, 2, 4, 5, 12, 14, 22, 25, 102]) pl.duration('P${n}M'),
      ],
      [
        '1 miesiąc',
        '2 miesiące',
        '4 miesiące',
        '5 miesięcy',
        '12 miesięcy',
        '14 miesięcy',
        '22 miesiące',
        '25 miesięcy',
        '102 miesiące',
      ],
    );
    expect(pl.every('P3M'), 'co 3 miesiące');
    expect(pl.every('P6M'), 'co 6 miesięcy');
    expect(
      [
        for (final n in [1, 2, 4, 5, 22]) cs.duration('P${n}D'),
      ],
      ['1 den', '2 dny', '4 dny', '5 dní', '22 dní'],
    );
    expect(cs.every('P3M'), 'každé 3 měsíce');
    expect(cs.every('P6M'), 'každých 6 měsíců');
  });

  test('what a language joins to a number', () {
    expect(words('sv').every('P3M'), 'var 3:e månad');
    expect(words('sv').every('P2M'), 'var 2:a månad');
    expect(words('fr').date(DateTime(2027, 5), now: DateTime(2027, 4, 20)), '1er mai');
    expect(words('fr').date(DateTime(2027, 5, 21), now: DateTime(2027, 4, 20)), '21 mai');
    expect(words('it').cancelBy('8 maggio'), "Disdici prima dell'8 maggio e non paghi nulla.");
    expect(words('it').cancelBy('11 maggio'), "Disdici prima dell'11 maggio e non paghi nulla.");
    expect(words('it').cancelBy('18 maggio'), 'Disdici prima del 18 maggio e non paghi nulla.');
    expect(words('it').oneTimePass('4,99 €', '8 maggio'), contains("automaticamente l'8 maggio."));
    expect(words('ja').date(DateTime(2027, 4, 14), now: DateTime(2027, 4)), '4月14日');
    expect(words('de').planName('P3M'), 'Alle 3 Monate');
  });

  test('a Norwegian phone says no, nb or nn, and a language there is not gets English', () {
    expect(words('no').language, 'nb');
    expect(words('nn').language, 'nb');
    expect(words('xx').language, 'en');
    expect(AccountStrings.of(null).language, 'en');
    expect(AccountStrings.of(const Locale('nl', 'BE')).title, 'Jouw abonnement');
  });

  test('an app adds a language, or puts its own words in place of ours', () {
    addTearDown(() => PaywallLanguages.remove('ar'));
    addTearDown(() => PaywallLanguages.remove('de'));
    PaywallLanguages.add('ar', paywall: {'continue': 'متابعة'}, account: {'title': 'خطتك'});
    expect(words('ar').continueWord, 'متابعة');
    expect(words('ar').retry, 'Retry', reason: 'a word left out is the English one');
    expect(AccountStrings.of(const Locale('ar')).title, 'خطتك');
    PaywallLanguages.add('de', paywall: {'continue': 'Los'});
    expect(words('de').continueWord, 'Los');
    expect(words('de').retry, 'Erneut versuchen');
    expect(PaywallLanguages.all, containsAll(['ar', 'de', 'zh']));
  });

  group('the charge line', () {
    final now = DateTime(2027, 5, 6, 15);
    const week = IntroOffer(kind: IntroKind.free, price: '', period: 'P7D');

    test('a free trial says what is paid, until when it is stopped, and where', () {
      String line(String code, [StoreKind store = StoreKind.play]) =>
          chargeLine(words(code), _with(week), now: now, store: store);
      expect(
        line('en'),
        'Free for 7 days, then 29,99 € a year. Renews every year until you cancel. '
        'Cancel before 13 May and you pay nothing. You cancel in Google Play, under Subscriptions.',
      );
      expect(
        line('nl'),
        '7 dagen gratis, daarna 29,99 € per jaar. Wordt elk jaar verlengd tot je opzegt. '
        'Zeg op vóór 13 mei, dan betaal je niets. Opzeggen doe je in Google Play, onder Abonnementen.',
      );
      expect(
        line('de'),
        '7 Tage kostenlos, danach 29,99 € pro Jahr. Verlängert sich jedes Jahr, bis du kündigst. '
        'Kündige vor dem 13. Mai, dann zahlst du nichts. '
        'Kündigen kannst du bei Google Play unter „Abos“.',
      );
      expect(
        line('ja'),
        '最初の7日間は無料、その後29,99 €／年。解約するまで毎年自動で更新されます。'
        '5月13日より前に解約すれば、料金はかかりません。解約はGoogle Playの「定期購入」から行えます。',
      );
      // Apple wants a day: the charge is on 13 May, so 12 May is a day too late.
      expect(
        line('en', StoreKind.appStore),
        contains(
          'Cancel before 12 May and you pay nothing. You cancel in Settings, under your name, in Subscriptions.',
        ),
      );
      expect(line('en', StoreKind.macAppStore), contains('You cancel in the App Store'));
      expect(line('en', StoreKind.test), endsWith('Cancel before 13 May and you pay nothing.'));
    });

    test('a trial of months has no date: how long a month is, is the store\'s own sum', () {
      final month = _with(const IntroOffer(kind: IntroKind.free, price: '', period: 'P1M'));
      expect(
        chargeLine(words('en'), month, now: now, store: StoreKind.play),
        contains('Cancel before the free period ends and you pay nothing.'),
      );
      expect(
        chargeLine(words('en'), month, now: now, store: StoreKind.appStore),
        contains('Cancel at least one day before the free period ends and you pay nothing.'),
      );
    });

    test('nothing about cancelling for free where nothing is free', () {
      expect(
        chargeLine(words('en'), _year, now: now, store: StoreKind.play),
        '29,99 € a year. Renews every year until you cancel.',
      );
      final paid = _with(
        const IntroOffer(kind: IntroKind.payUpFront, price: '0,99 €', period: 'P1M'),
      );
      expect(
        chargeLine(words('en'), paid, now: now, store: StoreKind.play),
        '0,99 € for 1 month, then 29,99 € a year. Renews every year until you cancel.',
      );
    });

    test('a pass says when it ends, counted from the end of the one that runs', () {
      expect(
        chargeLine(words('en'), _pass, days: 30, now: now),
        'One-time purchase of 4,99 €. It ends automatically on 5 June.',
      );
      expect(
        chargeLine(words('nl'), _pass, days: 30, now: now, runsUntil: DateTime(2027, 5, 10, 9)),
        'Eenmalige aankoop van 4,99 €. Stopt automatisch op 9 juni.',
      );
      expect(chargeLine(words('en'), _pass, now: now), 'One-time purchase of 4,99 €');
    });
  });
}
