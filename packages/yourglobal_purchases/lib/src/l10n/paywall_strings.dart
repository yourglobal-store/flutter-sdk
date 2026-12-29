// The fixed words the paywall view draws itself, English and Dutch. A paywall's own text comes from
// its document; these are what the view must say whatever the document says (what is charged, the
// state of a purchase, a failed load). Any other language draws the English, which is better than a
// blank.
//
// A small lookup by language on purpose: the package needs no gen-l10n step. The account center's
// words are in account_strings.dart.
import 'dart:ui' show Locale;

/// The view's fixed words in one language, with the period arithmetic of the words that name a
/// length of time.
class PaywallStrings {
  const PaywallStrings._(this.language, this._words);

  /// The words for [locale]'s language; English when there are none.
  factory PaywallStrings.of(Locale locale) {
    final language = _tables.containsKey(locale.languageCode) ? locale.languageCode : 'en';
    return PaywallStrings._(language, _tables[language]!);
  }

  /// `en` or `nl`: which table is read.
  final String language;
  final Map<String, String> _words;

  bool get _nl => language == 'nl';

  /// The word [key] with each `{name}` replaced.
  String t(String key, [Map<String, String> args = const {}]) {
    var text = _words[key] ?? _en[key] ?? '';
    args.forEach((name, value) => text = text.replaceAll('{$name}', value));
    return text;
  }

  // The states and failures.
  String get loadFailed => t('load_failed');
  String get retry => t('retry');
  String get offline => t('offline');
  String get noStore => t('no_store');
  String get checking => t('checking');
  String get deferred => t('deferred');
  String get pending => t('pending');
  String entitled(String plan) => t('entitled', {'plan': plan});
  String get entitledProvisional => t('entitled_provisional');
  String get refused => t('refused');
  String get refusedOther => t('refused_other');
  String get tryAgain => t('try_again');
  String get signInOther => t('sign_in_other');
  String reference(String id) => t('reference', {'id': id});
  String get failed => t('failed');
  String get loadingPrices => t('loading_prices');
  String get notAvailable => t('not_available');
  String get alreadyBought => t('already_bought');
  String get continueWord => t('continue');
  String chargeUnknown(String price) => t('charge_unknown', {'price': price});

  // The charge line.
  String oneTime(String price) => t('one_time', {'price': price});
  String get compareName => t('compare_name');
  String get comparePrice => t('compare_price');
  String get comparePerMonth => t('compare_per_month');
  String aboutPerMonth(String price) => t('about_per_month', {'price': price});
  String aboutPrice(String price) => t('about_price', {'price': price});
  String pageOf(int page, int count) => t('page_of', {'page': '$page', 'count': '$count'});
  String get playVideo => t('play_video');
  String stars(int n) => t('stars', {'n': '$n'});
  String get selected => t('selected');
  String get notSelected => t('not_selected');
  String get unavailable => t('unavailable');

  /// What is charged under the purchase button for a subscription with no offer.
  String chargePlain({required String price, required String period, required String every}) =>
      t('charge_plain', {'price': price, 'period': period, 'every': every});

  /// The same with a free first stretch of [offer] ("7 days").
  String chargeAfterFree({
    required String offer,
    required String price,
    required String period,
    required String every,
  }) => t('charge_after_free', {'offer': offer, 'price': price, 'period': period, 'every': every});

  /// With a first stretch paid up front: [offerPrice] once for [offer].
  String chargeAfterPaid({
    required String offerPrice,
    required String offer,
    required String price,
    required String period,
    required String every,
  }) => t('charge_after_paid', {
    'offerPrice': offerPrice,
    'offer': offer,
    'price': price,
    'period': period,
    'every': every,
  });

  /// With a first stretch paid each cycle: [offerPrice] [offerPeriod] for [offer].
  String chargeAfterEachCycle({
    required String offerPrice,
    required String offerPeriod,
    required String offer,
    required String price,
    required String period,
    required String every,
  }) => t('charge_after_cycles', {
    'offerPrice': offerPrice,
    'offerPeriod': offerPeriod,
    'offer': offer,
    'price': price,
    'period': period,
    'every': every,
  });

  // Lengths of time, from an ISO 8601 period.

  /// "a month", "every 3 months" (Dutch: "per maand", "per 3 maanden"); empty for something that is
  /// not a period.
  String period(String? iso) {
    final p = IsoPeriod.parse(iso);
    if (p == null) return '';
    if (_nl) {
      return p.count == 1 ? 'per ${_unit(p.unit, 1)}' : 'per ${p.count} ${_unit(p.unit, p.count)}';
    }
    return p.count == 1 ? 'a ${_unit(p.unit, 1)}' : 'every ${p.count} ${_unit(p.unit, p.count)}';
  }

  /// "every month", "every 3 months" (Dutch: "elke maand", "elk jaar").
  String every(String? iso) {
    final p = IsoPeriod.parse(iso);
    if (p == null) return '';
    if (_nl) {
      if (p.count == 1) return '${p.unit == 'Y' ? 'elk' : 'elke'} ${_unit(p.unit, 1)}';
      return 'elke ${p.count} ${_unit(p.unit, p.count)}';
    }
    return p.count == 1
        ? 'every ${_unit(p.unit, 1)}'
        : 'every ${p.count} ${_unit(p.unit, p.count)}';
  }

  /// How long [cycles] of [iso] last: "7 days", "1 week", "3 months".
  String duration(String? iso, [int cycles = 1]) {
    final p = IsoPeriod.parse(iso);
    if (p == null) return '';
    final n = p.count * (cycles < 1 ? 1 : cycles);
    return '$n ${_unit(p.unit, n)}';
  }

  /// "Monthly", "Yearly", "Every 3 months" for a package's name; "One-time" for a purchase that
  /// does not renew.
  String planName(String? iso) {
    final p = IsoPeriod.parse(iso);
    if (iso == null) return t('plan_one_time');
    if (p == null) return '';
    if (p.count == 1) {
      return switch (p.unit) {
        'D' => t('plan_daily'),
        'W' => t('plan_weekly'),
        'M' => t('plan_monthly'),
        _ => t('plan_yearly'),
      };
    }
    return t('plan_every', {'n': '${p.count}', 'unit': _unit(p.unit, p.count)});
  }

  String _unit(String unit, int n) {
    final one = n == 1;
    if (_nl) {
      return switch (unit) {
        'D' => one ? 'dag' : 'dagen',
        'W' => one ? 'week' : 'weken',
        'M' => one ? 'maand' : 'maanden',
        _ => 'jaar',
      };
    }
    return switch (unit) {
      'D' => one ? 'day' : 'days',
      'W' => one ? 'week' : 'weeks',
      'M' => one ? 'month' : 'months',
      _ => one ? 'year' : 'years',
    };
  }

  /// A date for `offer_ends`. By hand: intl's date formats need each language's data loaded first,
  /// and a paywall must not fail on that.
  String date(DateTime d) {
    final day = d.day, year = d.year;
    if (_nl) return '$day ${_nlMonths[d.month - 1]} $year';
    if (language == 'en') return '$day ${_enMonths[d.month - 1]} $year';
    return '$year-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

/// An ISO 8601 period of one unit: `P7D`, `P1W`, `P1M`, `P3M`, `P1Y`. Anything with two units
/// (`P1Y6M`) is not read.
class IsoPeriod {
  const IsoPeriod(this.count, this.unit);

  final int count;

  /// `D`, `W`, `M` or `Y`.
  final String unit;

  static final _re = RegExp(r'^P(\d{1,4})([DWMY])$');

  static IsoPeriod? parse(String? iso) {
    if (iso == null) return null;
    final m = _re.firstMatch(iso.trim().toUpperCase());
    if (m == null) return null;
    final n = int.parse(m.group(1)!);
    return n < 1 ? null : IsoPeriod(n, m.group(2)!);
  }

  /// Days, with a month as a twelfth of a year of 365.25 days.
  double get days =>
      count *
      switch (unit) {
        'D' => 1.0,
        'W' => 7.0,
        'M' => 365.25 / 12,
        _ => 365.25,
      };

  double get months => days / (365.25 / 12);
  double get weeks => days / 7;
}

const _enMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _nlMonths = [
  'jan',
  'feb',
  'mrt',
  'apr',
  'mei',
  'jun',
  'jul',
  'aug',
  'sep',
  'okt',
  'nov',
  'dec',
];

const _en = <String, String>{
  'load_failed': 'We cannot load the prices right now',
  'retry': 'Retry',
  'offline': 'You are offline',
  'no_store': 'Purchases are not available on this device',
  'checking': 'Checking your purchase…',
  'deferred': 'We have your payment and are still activating it',
  'pending': 'Waiting for your payment to be confirmed. Nothing is charged until it is.',
  'entitled': 'You have {plan}',
  'entitled_provisional': 'We are still confirming this with the store.',
  'refused': 'We could not confirm your purchase. Your payment is kept safe, and we can try again.',
  'refused_other': 'This purchase belongs to another account.',
  'try_again': 'Try again',
  'sign_in_other': 'Sign in to that account',
  'reference': 'Reference {id}',
  'failed': 'The purchase did not go through. You have not been charged.',
  'loading_prices': 'Loading prices',
  'not_available': 'Not available',
  'unavailable': 'not available',
  'already_bought': 'Already bought? Sign in',
  'continue': 'Continue',
  'charge_unknown': '{price}. Renews until you cancel.',
  'one_time': 'One-time purchase of {price}',
  'charge_plain': '{price} {period}. Renews {every} until you cancel.',
  'charge_after_free': 'Free for {offer}, then {price} {period}. Renews {every} until you cancel.',
  'charge_after_paid':
      '{offerPrice} for {offer}, then {price} {period}. Renews {every} until you cancel.',
  'charge_after_cycles':
      '{offerPrice} {offerPeriod} for {offer}, then {price} {period}. Renews {every} until you cancel.',
  'compare_name': 'Plan',
  'compare_price': 'Price',
  'compare_per_month': 'Per month',
  'about_per_month': 'about {price} a month',
  'about_price': 'about {price}',
  'page_of': 'Page {page} of {count}',
  'play_video': 'Play video',
  'stars': '{n} out of 5 stars',
  'selected': 'Selected',
  'not_selected': 'Not selected',
  'plan_one_time': 'One-time',
  'plan_daily': 'Daily',
  'plan_weekly': 'Weekly',
  'plan_monthly': 'Monthly',
  'plan_yearly': 'Yearly',
  'plan_every': 'Every {n} {unit}',
};

const _nlWords = <String, String>{
  'load_failed': 'We kunnen de prijzen nu niet laden',
  'retry': 'Opnieuw proberen',
  'offline': 'Je bent offline',
  'no_store': 'Aankopen zijn niet beschikbaar op dit apparaat',
  'checking': 'Je aankoop wordt gecontroleerd…',
  'deferred': 'We hebben je betaling en zijn die nog aan het activeren',
  'pending': 'We wachten tot je betaling is bevestigd. Er wordt niets afgeschreven tot dat zo is.',
  'entitled': 'Je hebt {plan}',
  'entitled_provisional': 'We bevestigen dit nog bij de winkel.',
  'refused':
      'We konden je aankoop niet bevestigen. Je betaling is veilig bewaard en we kunnen het opnieuw proberen.',
  'refused_other': 'Deze aankoop hoort bij een ander account.',
  'try_again': 'Opnieuw proberen',
  'sign_in_other': 'Log in op dat account',
  'reference': 'Referentie {id}',
  'failed': 'De aankoop is niet gelukt. Er is niets afgeschreven.',
  'loading_prices': 'Prijzen laden',
  'not_available': 'Niet beschikbaar',
  'unavailable': 'niet beschikbaar',
  'already_bought': 'Al gekocht? Log in',
  'continue': 'Doorgaan',
  'charge_unknown': '{price}. Wordt verlengd tot je opzegt.',
  'one_time': 'Eenmalige aankoop van {price}',
  'charge_plain': '{price} {period}. Wordt {every} verlengd tot je opzegt.',
  'charge_after_free':
      'Gratis voor {offer}, daarna {price} {period}. Wordt {every} verlengd tot je opzegt.',
  'charge_after_paid':
      '{offerPrice} voor {offer}, daarna {price} {period}. Wordt {every} verlengd tot je opzegt.',
  'charge_after_cycles':
      '{offerPrice} {offerPeriod} voor {offer}, daarna {price} {period}. Wordt {every} verlengd tot je opzegt.',
  'compare_name': 'Abonnement',
  'compare_price': 'Prijs',
  'compare_per_month': 'Per maand',
  'about_per_month': 'ongeveer {price} per maand',
  'about_price': 'ongeveer {price}',
  'page_of': 'Pagina {page} van {count}',
  'play_video': 'Video afspelen',
  'stars': '{n} van 5 sterren',
  'selected': 'Geselecteerd',
  'not_selected': 'Niet geselecteerd',
  'plan_one_time': 'Eenmalig',
  'plan_daily': 'Dagelijks',
  'plan_weekly': 'Wekelijks',
  'plan_monthly': 'Maandelijks',
  'plan_yearly': 'Jaarlijks',
  'plan_every': 'Elke {n} {unit}',
};

const _tables = <String, Map<String, String>>{'en': _en, 'nl': _nlWords};
