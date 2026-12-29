// The account center's words, in English and Dutch. A small lookup by language: no generator, no
// dependency. Each sentence says who acts ("Your payment failed, so Plus has stopped"), and a date
// is written as a user says it ("3 February").

import 'dart:ui' show Locale;

class AccountStrings {
  const AccountStrings._(this._nl);

  /// The words for [locale]: Dutch for `nl`, English for anything else.
  factory AccountStrings.of(Locale? locale) =>
      locale?.languageCode == 'nl' ? const AccountStrings._(true) : const AccountStrings._(false);

  static const AccountStrings en = AccountStrings._(false);
  static const AccountStrings nl = AccountStrings._(true);

  final bool _nl;

  String _t(String en, String nl) => _nl ? nl : en;

  // ---- Dates

  static const _monthsEn = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  static const _monthsNl = [
    'januari',
    'februari',
    'maart',
    'april',
    'mei',
    'juni',
    'juli',
    'augustus',
    'september',
    'oktober',
    'november',
    'december',
  ];

  /// `3 February`; the year too when the date is far from [now] (the session's): a date in the next
  /// months needs none.
  String date(DateTime d, {DateTime? now}) {
    final local = d.toLocal();
    final month = (_nl ? _monthsNl : _monthsEn)[local.month - 1];
    final showYear = now != null && d.difference(now).abs() > const Duration(days: 300);
    return '${local.day} $month${showYear ? ' ${local.year}' : ''}';
  }

  /// "a month", "a year": what a price is for; empty when the period is not known.
  String periodPhrase(String? iso) => switch (iso) {
    'P1Y' || 'P12M' => _t('a year', 'per jaar'),
    'P1M' => _t('a month', 'per maand'),
    'P1W' || 'P7D' => _t('a week', 'per week'),
    'P3M' => _t('every 3 months', 'per 3 maanden'),
    'P6M' => _t('every 6 months', 'per 6 maanden'),
    _ => '',
  };

  /// "yearly", "monthly" ... for an ISO 8601 period; the period itself when it is none of these.
  String periodWord(String? iso) => switch (iso) {
    'P1Y' || 'P12M' => _t('yearly', 'jaarlijks'),
    'P1M' => _t('monthly', 'maandelijks'),
    'P1W' || 'P7D' => _t('weekly', 'wekelijks'),
    'P3M' => _t('every 3 months', 'elke 3 maanden'),
    'P6M' => _t('every 6 months', 'elke 6 maanden'),
    _ => iso ?? '',
  };

  // ---- The plan

  String get title => _t('Your plan', 'Jouw abonnement');
  String get noPlan => _t('You have no plan.', 'Je hebt geen abonnement.');
  String get checkingPlan => _t('Checking your plan…', 'We kijken welk abonnement je hebt…');
  String get planNotRead =>
      _t('We could not check your plan.', 'We konden niet zien welk abonnement je hebt.');
  String running(String plan) => _t('You have $plan.', 'Je hebt $plan.');
  String renewsOn(String plan, String date) =>
      _t('$plan renews on $date.', '$plan wordt verlengd op $date.');

  // ---- A trial that is about to end

  /// A trial that needs no card: the plan ends on [date] unless the user subscribes.
  String trialEnds(String plan, String date) => _t(
    'Your trial ends on $date. Subscribe to keep $plan.',
    'Je proefperiode eindigt op $date. Abonneer je om $plan te houden.',
  );

  /// A store's trial with a card on file: the first charge is on [date]. [price] is the store's own
  /// text of one period (empty when the store's products are not loaded) and [period] what it is
  /// for ("a month", empty when not known).
  String trialStarts(String plan, String date, {required String price, required String period}) {
    if (price.isEmpty) return _t('$plan starts on $date.', '$plan gaat in op $date.');
    final p = period.isEmpty ? '' : ' $period';
    return _t('$plan starts on $date: $price$p.', '$plan gaat in op $date: $price$p.');
  }

  String get subscribe => _t('Subscribe', 'Abonneren');

  // ---- A price rise the store will make at the next renewal

  /// "From 3 March: €5.99 a month." With no date yet: "The price of Plus is going up to €5.99 a
  /// month." [period] is empty when the plan's period is not known.
  String priceRises({
    required String plan,
    required String date,
    required String price,
    required String period,
  }) {
    final p = period.isEmpty ? '' : ' $period';
    if (date.isEmpty) {
      return _t(
        'The price of $plan is going up to $price$p.',
        'De prijs van $plan gaat omhoog naar $price$p.',
      );
    }
    return _t('From $date: $price$p.', 'Vanaf $date: $price$p.');
  }

  /// The stronger words: the store holds the plan to the user's answer, and without it the plan
  /// ends.
  String priceRisesNeedsConsent({required String plan, required String date}) => date.isEmpty
      ? _t(
          'If you do not agree in the store, $plan ends at the next renewal.',
          'Ga je niet akkoord in de store, dan eindigt $plan bij de volgende verlenging.',
        )
      : _t(
          'If you do not agree in the store, $plan ends on $date.',
          'Ga je niet akkoord in de store, dan eindigt $plan op $date.',
        );

  String get seePriceInStore => _t('See it in the store', 'Bekijk het in de store');
  String get agreeInStore => _t('Agree in the store', 'Ga akkoord in de store');

  String endsOn(String plan, String date) => _t('$plan ends on $date.', '$plan eindigt op $date.');
  String graceBanner(String plan) => _t(
    'Your payment did not go through. Update it to keep $plan.',
    'Je betaling is niet gelukt. Werk hem bij om $plan te houden.',
  );
  String onHold(String plan) => _t(
    'Your payment failed, so $plan has stopped.',
    'Je betaling is mislukt, dus $plan is gestopt.',
  );
  String paused(String plan, String date) =>
      _t('You paused $plan until $date.', 'Je hebt $plan gepauzeerd tot $date.');
  String givenToYou(String plan) => _t('$plan was given to you.', '$plan is aan jou gegeven.');
  String boughtOnWeb(String plan) =>
      _t('You bought $plan on the web.', 'Je hebt $plan op het web gekocht.');
  String get updatePayment => _t('Update payment', 'Betaling bijwerken');
  String get resume => _t('Resume', 'Hervatten');
  String cancel(String plan) => _t('Cancel $plan', '$plan opzeggen');
  String get cancelHint => _t(
    'Opens the store\'s page where you can cancel.',
    'Opent de pagina van de winkel waar je kunt opzeggen.',
  );
  String get manageFailed => _t(
    'We could not open the store\'s page. Open it in your browser instead.',
    'We konden de pagina van de winkel niet openen. Open hem in je browser.',
  );
  String get openInBrowser => _t('Open in browser', 'Open in browser');
  String changesTo(String period, String date) =>
      _t('Changes to $period on $date.', 'Wisselt op $date naar $period.');

  // ---- Restore, refund, support

  String get restore => _t('Restore purchases', 'Aankopen herstellen');
  String get restoreFound => _t(
    'We checked your purchases with the store and sent them to our server.',
    'We hebben je aankopen bij de winkel opgevraagd en naar onze server gestuurd.',
  );
  String get restoreNothing => _t(
    'The store has no purchases for this account.',
    'De winkel heeft geen aankopen voor dit account.',
  );
  String get belongsToAnother =>
      _t('This purchase belongs to another account.', 'Deze aankoop hoort bij een ander account.');
  String get signInToIt => _t('Sign in to it', 'Log in op dat account');
  String get refund => _t('Request a refund', 'Geld terugvragen');
  String get refundHint => _t(
    'Opens Apple\'s page for problems with a purchase.',
    'Opent de pagina van Apple voor problemen met een aankoop.',
  );
  String get contactSupport => _t('Contact support', 'Contact opnemen met support');
  String get tryAgain => _t('Try again', 'Opnieuw proberen');
  String reference(String ref) => _t('Reference: $ref', 'Referentie: $ref');
  String get refusedBody => _t(
    'The store took your payment, but our server did not accept it yet. We keep it safe. Try again, or contact support.',
    'De winkel heeft je betaling aangenomen, maar onze server heeft hem nog niet geaccepteerd. We bewaren hem veilig. Probeer het opnieuw of neem contact op met support.',
  );
  String get deferredBody => _t(
    'Your payment went through. We are still confirming it with our server and keep trying.',
    'Je betaling is gelukt. We bevestigen hem nog bij onze server en blijven het proberen.',
  );
  String get signedOutBody => _t('Already bought on the web?', 'Al op het web gekocht?');
  String get signIn => _t('Sign in', 'Inloggen');
  String get pendingBody => _t(
    'The store has not taken your payment yet. Nothing is charged until it does.',
    'De winkel heeft je betaling nog niet aangenomen. Er wordt niets afgeschreven totdat hij dat doet.',
  );

  // ---- Notice

  String noticeEnded(String plan, String date) => _t(
    '$plan ended on $date. You can buy it again any time.',
    '$plan is geëindigd op $date. Je kunt het altijd opnieuw kopen.',
  );
  String noticeStopped(String plan, String date) => _t(
    '$plan was stopped on $date because the store took the payment back (a refund, for example). You do not have $plan now.',
    '$plan is gestopt op $date omdat de winkel de betaling heeft teruggedraaid (bijvoorbeeld door een terugbetaling). Je hebt nu geen $plan.',
  );
  String get gotIt => _t('Got it', 'Begrepen');

  // ---- Deleting the account

  String get deleteTitle => _t('Delete your account?', 'Account verwijderen?');
  String get deleteBody => _t(
    'Deleting your account does not cancel what you pay for. The store keeps charging you until you cancel it there.',
    'Je account verwijderen zegt niet op wat je betaalt. De winkel blijft je belasten totdat je het daar opzegt.',
  );
  String get deleteBodyPlain => _t(
    'This deletes your account and what it keeps.',
    'Dit verwijdert je account en wat erin staat.',
  );
  String get openCancelPage => _t('Open the cancel page', 'Open de pagina om op te zeggen');
  String get back => _t('Back', 'Terug');
  String get cont => _t('Continue', 'Doorgaan');
}
