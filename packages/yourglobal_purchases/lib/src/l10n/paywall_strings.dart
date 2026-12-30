// The fixed words the paywall view draws itself. A paywall's own text comes from its document; these
// are what the view must say whatever the document says (what is charged, how to stop, the state of a
// purchase, a failed load). A language there are no words in draws the English, which is better than
// a blank.
import 'dart:ui' show Locale;

import 'language.dart';

export 'language.dart' show IsoPeriod;

/// The view's fixed words in one language.
class PaywallStrings extends PaywallLanguageStrings {
  const PaywallStrings._(super.language);

  /// The words for [locale]'s language; English when there are none.
  factory PaywallStrings.of(Locale locale) => PaywallStrings._(languageFor(locale.languageCode));

  // The states and failures.
  String get loadFailed => t('load_failed');
  String get retry => t('retry');
  String get offline => t('offline');
  String get noStore => t('no_store');
  String get checking => t('checking');
  String get deferred => t('deferred');
  String get pending => t('pending');
  String entitled(String plan) => t('entitled', {'plan': plan});
  String get entitledPack => t('entitled_pack');
  String get entitledProvisional => t('entitled_provisional');
  String get refused => t('refused');
  String get refusedOther => t('refused_other');
  String get tryAgain => t('try_again');
  String get signInOther => t('sign_in_other');
  String reference(String id) => t('reference', {'id': id});
  String get failed => t('failed');
  String get restoreNothing => t('restore_nothing');
  String get loadingPrices => t('loading_prices');
  String get notAvailable => t('not_available');
  String get alreadyBought => t('already_bought');
  String get continueWord => t('continue');
  String get closeWord => t('close');
  String chargeUnknown(String price) => t('charge_unknown', {'price': price});

  // The charge line.
  String oneTime(String price) => t('one_time', {'price': price});

  /// A pass: paid once, and it ends by itself on [date].
  String oneTimePass(String price, String date) =>
      t('one_time_pass', {'price': price, 'date': date});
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

  /// Until when a free trial is stopped without paying: before [date], which the caller already set
  /// a day early where the store asks for a day.
  String cancelBy(String date) => t('cancel_by', {'date': date});

  /// The same where the date cannot be told: a trial counted in months.
  String get cancelInTime => t('cancel_in_time');
  String get cancelDayEarly => t('cancel_day_early');

  // Where it is stopped.
  String get wherePlay => t('where_play');
  String get whereIos => t('where_ios');
  String get whereMac => t('where_mac');

  // Lengths of time, from an ISO 8601 period.

  /// "a month", "every 3 months" (Dutch: "per maand", "per 3 maanden"); empty for something that is
  /// not a period.
  String period(String? iso) => periodOf(IsoPeriod.parse(iso));

  /// "every month", "every 3 months" (Dutch: "elke maand", "elk jaar").
  String every(String? iso) => everyOf(IsoPeriod.parse(iso));

  /// How long [cycles] of [iso] last: "7 days", "1 week", "3 months".
  String duration(String? iso, [int cycles = 1]) {
    final p = IsoPeriod.parse(iso);
    return p == null ? '' : lengthOf(p.count * (cycles < 1 ? 1 : cycles), p.unit);
  }

  /// "30 days": how long a pass lasts.
  String days(int n) => lengthOf(n, 'D');

  /// "Monthly", "Yearly", "Every 3 months" for a package's name; "One-time" for a purchase that
  /// does not renew.
  String planName(String? iso) {
    if (iso == null) return t('plan_one_time');
    final p = IsoPeriod.parse(iso);
    if (p == null) return '';
    if (p.count == 1) return rules.unit(p.unit).plan;
    final every = everyOf(p);
    return every.isEmpty ? '' : '${every[0].toUpperCase()}${every.substring(1)}';
  }

  /// A date in a sentence: "14 April", with the year when it is far from [now]. Without [now] the
  /// year is always there.
  String date(DateTime d, {DateTime? now}) => dateOf(d, now: now);
}
