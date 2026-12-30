// The account center's words. Each sentence says who acts ("Your payment failed, so Plus has
// stopped"), and a date is written as a user says it ("3 February"). The words themselves are in
// account_words.dart, by language.

import 'dart:ui' show Locale;

import 'language.dart';

class AccountStrings extends AccountLanguageStrings {
  const AccountStrings._(super.language);

  /// The words for [locale]'s language; English when there are none.
  factory AccountStrings.of(Locale? locale) => AccountStrings._(languageFor(locale?.languageCode));

  static const AccountStrings en = AccountStrings._('en');
  static const AccountStrings nl = AccountStrings._('nl');

  // ---- Dates

  /// `3 February`; the year too when the date is far from [now] (the session's): a date in the next
  /// months needs none.
  String date(DateTime d, {DateTime? now}) =>
      dateOf(d, now: now, withYear: now == null ? false : null);

  /// Twelve months are a year and seven days a week, however the store counts them.
  static IsoPeriod? _period(String? iso) => switch (iso) {
    'P12M' => const IsoPeriod(1, 'Y'),
    'P7D' => const IsoPeriod(1, 'W'),
    _ => IsoPeriod.parse(iso),
  };

  /// "a month", "a year": what a price is for; empty when the period is not known.
  String periodPhrase(String? iso) => periodOf(_period(iso));

  /// "yearly", "monthly" ... for an ISO 8601 period; the period itself when it cannot be read.
  String periodWord(String? iso) {
    final p = _period(iso);
    if (p == null) return iso ?? '';
    return p.count == 1 ? rules.unit(p.unit).plan.toLowerCase() : everyOf(p);
  }

  /// "30 days".
  String days(int n) => lengthOf(n, 'D');

  String _priced(String price, String period) =>
      period.isEmpty ? price : t('price_period', {'price': price, 'period': period});

  // ---- The plan

  String get title => t('title');
  String get noPlan => t('no_plan');
  String get checkingPlan => t('checking_plan');
  String get planNotRead => t('plan_not_read');
  String running(String plan) => t('running', {'plan': plan});
  String renewsOn(String plan, String date) => t('renews_on', {'plan': plan, 'date': date});

  // ---- A trial that is about to end

  /// A trial that needs no card: the plan ends on [date] unless the user subscribes.
  String trialEnds(String plan, String date) => t('trial_ends', {'plan': plan, 'date': date});

  /// A store's trial with a card on file: the first charge is on [date]. [price] is the store's own
  /// text of one period (empty when the store's products are not loaded) and [period] what it is
  /// for ("a month", empty when not known).
  String trialStarts(String plan, String date, {required String price, required String period}) =>
      price.isEmpty
      ? t('trial_starts', {'plan': plan, 'date': date})
      : t('trial_starts_price', {'plan': plan, 'date': date, 'price': _priced(price, period)});

  String get subscribe => t('subscribe');

  // ---- A price rise the store will make at the next renewal

  /// "From 3 March: €5.99 a month." With no date yet: "The price of Plus is going up to €5.99 a
  /// month." [period] is empty when the plan's period is not known.
  String priceRises({
    required String plan,
    required String date,
    required String price,
    required String period,
  }) => date.isEmpty
      ? t('price_rises_no_date', {'plan': plan, 'price': _priced(price, period)})
      : t('price_rises', {'date': date, 'price': _priced(price, period)});

  /// The stronger words: the store holds the plan to the user's answer, and without it the plan
  /// ends.
  String priceRisesNeedsConsent({required String plan, required String date}) =>
      date.isEmpty ? t('consent', {'plan': plan}) : t('consent_date', {'plan': plan, 'date': date});

  String get seePriceInStore => t('see_price');
  String get agreeInStore => t('agree');

  String endsOn(String plan, String date) => t('ends_on', {'plan': plan, 'date': date});

  /// "Add 120 days for €11.99.": the same pass once more, which counts from the day the current one
  /// ends.
  String addTime(String duration, String price) =>
      t('add_time', {'duration': duration, 'price': price});
  String get buyAgain => t('buy_again');

  String graceBanner(String plan) => t('grace', {'plan': plan});
  String onHold(String plan) => t('on_hold', {'plan': plan});
  String paused(String plan, String date) => t('paused', {'plan': plan, 'date': date});
  String givenToYou(String plan) => t('given', {'plan': plan});
  String boughtOnWeb(String plan) => t('on_web', {'plan': plan});
  String get updatePayment => t('update_payment');
  String get resume => t('resume');
  String cancel(String plan) => t('cancel', {'plan': plan});
  String get cancelHint => t('cancel_hint');
  String get manageFailed => t('manage_failed');
  String get openInBrowser => t('open_browser');
  String changesTo(String period, String date) => t('changes_to', {'period': period, 'date': date});

  // ---- Restore, refund, codes, support

  String get restore => t('restore');
  String get restoreFound => t('restore_found');
  String get restoreNothing => t('restore_nothing');
  String get belongsToAnother => t('belongs');
  String get signInToIt => t('sign_in_to_it');
  String get refund => t('refund');
  String get refundHint => t('refund_hint');
  String get redeemCode => t('redeem');
  String get redeemFailed => t('redeem_failed');
  String get balances => t('balances');
  String get contactSupport => t('support');
  String get tryAgain => t('try_again');
  String reference(String ref) => t('reference', {'id': ref});
  String get refusedBody => t('refused_body');
  String get deferredBody => t('deferred_body');
  String get signedOutBody => t('signed_out');
  String get signIn => t('sign_in');
  String get pendingBody => t('pending_body');

  // ---- Notice

  String noticeEnded(String plan, String date) => t('notice_ended', {'plan': plan, 'date': date});
  String noticeStopped(String plan, String date) =>
      t('notice_stopped', {'plan': plan, 'date': date});
  String get gotIt => t('got_it');

  // ---- Deleting the account

  String get deleteTitle => t('delete_title');
  String get deleteBody => t('delete_body');
  String get deleteBodyPlain => t('delete_body_plain');
  String get openCancelPage => t('open_cancel');
  String get back => t('back');
  String get cont => t('continue');
}
