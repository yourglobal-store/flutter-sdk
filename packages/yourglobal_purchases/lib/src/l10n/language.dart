// What a language does with a length of time and with a date: "a month", "every 3 months", "7 days",
// "14 April". The words themselves are in paywall_words.dart and account_words.dart.
//
// By hand on purpose: the package needs no gen-l10n step, and intl's date formats need each
// language's data loaded first, which a paywall must not fail on.

import 'account_words.dart';
import 'paywall_words.dart';

/// One unit of time in one language. `{n}` is the number. A list holds a form for each plural of the
/// language, in the order [LanguageRules.plural] counts them; the last one stands for all that follow.
class UnitWords {
  const UnitWords({
    required this.count,
    required this.per,
    required this.every,
    required this.everyN,
    required this.plan,
    this.perN,
  });

  /// How long something lasts: "1 day", "7 days".
  final List<String> count;

  /// What a price is for: "a month"; [perN] for more than one, else as [everyN].
  final String per;
  final List<String>? perN;

  /// How often something renews: "every month", "every 3 months".
  final String every;
  final List<String> everyN;

  /// The name of a plan of this length: "Monthly".
  final String plan;
}

class LanguageRules {
  const LanguageRules({
    required this.day,
    required this.week,
    required this.month,
    required this.year,
    required this.months,
    required this.date,
    required this.dateWithYear,
    this.plural = _oneAndMore,
    this.polish = _asItIs,
  });

  final UnitWords day;
  final UnitWords week;
  final UnitWords month;
  final UnitWords year;

  /// The months as they stand in a date.
  final List<String> months;

  /// `{d}`, `{m}` and `{y}` in the language's own order.
  final String date;
  final String dateWithYear;

  /// Which form of a list goes with a number.
  final int Function(int n) plural;

  /// A last touch on a whole sentence, for a language that joins an article to a number.
  final String Function(String text) polish;

  UnitWords unit(String letter) => switch (letter) {
    'D' => day,
    'W' => week,
    'M' => month,
    _ => year,
  };

  String form(List<String> forms, int n) {
    final i = plural(n);
    return forms[i < forms.length ? i : forms.length - 1].replaceAll('{n}', '$n');
  }

  String dateOf(DateTime d, {required bool withYear}) => (withYear ? dateWithYear : date)
      .replaceAll('{d}', '${d.day}')
      .replaceAll('{m}', months[d.month - 1])
      .replaceAll('{y}', '${d.year}');
}

int _oneAndMore(int n) => n == 1 ? 0 : 1;
String _asItIs(String text) => text;

int _polishPlural(int n) {
  if (n == 1) return 0;
  final last = n % 10, lastTwo = n % 100;
  return last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14) ? 1 : 2;
}

int _czechPlural(int n) => n == 1 ? 0 : (n >= 2 && n <= 4 ? 1 : 2);

/// "il 8 maggio" is "l'8 maggio", and "prima del 11" is "prima dell'11".
String _italian(String text) => text.replaceAllMapped(
  RegExp(r'\b([Ii]l|[Dd]el|[Dd]al|[Aa]l) (8|11)(?= )'),
  (m) => switch (m[1]!) {
    'il' => "l'${m[2]}",
    'Il' => "L'${m[2]}",
    final article => "${article}l'${m[2]}",
  },
);

/// The first of the month is "1er" in French.
String _french(String text) =>
    text.replaceAllMapped(RegExp('\\b1 (?=(${_monthsFr.join('|')}))'), (_) => '1er ');

/// Swedish says "var 3:e månad", "var 2:a månad".
String _swedish(String text) => text.replaceAllMapped(RegExp(r'\b(\d+):e\b'), (m) {
  final n = int.parse(m[1]!);
  final a = (n % 10 == 1 || n % 10 == 2) && n % 100 != 11 && n % 100 != 12;
  return '$n:${a ? 'a' : 'e'}';
});

const _monthsFr = [
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

const _numbered = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12'];

/// The languages the package has its own words in.
const Map<String, LanguageRules> languages = {
  'en': LanguageRules(
    day: UnitWords(
      count: ['{n} day', '{n} days'],
      per: 'a day',
      every: 'every day',
      everyN: ['every {n} days'],
      plan: 'Daily',
    ),
    week: UnitWords(
      count: ['{n} week', '{n} weeks'],
      per: 'a week',
      every: 'every week',
      everyN: ['every {n} weeks'],
      plan: 'Weekly',
    ),
    month: UnitWords(
      count: ['{n} month', '{n} months'],
      per: 'a month',
      every: 'every month',
      everyN: ['every {n} months'],
      plan: 'Monthly',
    ),
    year: UnitWords(
      count: ['{n} year', '{n} years'],
      per: 'a year',
      every: 'every year',
      everyN: ['every {n} years'],
      plan: 'Yearly',
    ),
    months: [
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
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
  ),
  'nl': LanguageRules(
    day: UnitWords(
      count: ['{n} dag', '{n} dagen'],
      per: 'per dag',
      perN: ['per {n} dagen'],
      every: 'elke dag',
      everyN: ['elke {n} dagen'],
      plan: 'Dagelijks',
    ),
    week: UnitWords(
      count: ['{n} week', '{n} weken'],
      per: 'per week',
      perN: ['per {n} weken'],
      every: 'elke week',
      everyN: ['elke {n} weken'],
      plan: 'Wekelijks',
    ),
    month: UnitWords(
      count: ['{n} maand', '{n} maanden'],
      per: 'per maand',
      perN: ['per {n} maanden'],
      every: 'elke maand',
      everyN: ['elke {n} maanden'],
      plan: 'Maandelijks',
    ),
    year: UnitWords(
      count: ['{n} jaar'],
      per: 'per jaar',
      perN: ['per {n} jaar'],
      every: 'elk jaar',
      everyN: ['elke {n} jaar'],
      plan: 'Jaarlijks',
    ),
    months: [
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
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
  ),
  'de': LanguageRules(
    day: UnitWords(
      count: ['{n} Tag', '{n} Tage'],
      per: 'pro Tag',
      every: 'jeden Tag',
      everyN: ['alle {n} Tage'],
      plan: 'Täglich',
    ),
    week: UnitWords(
      count: ['{n} Woche', '{n} Wochen'],
      per: 'pro Woche',
      every: 'jede Woche',
      everyN: ['alle {n} Wochen'],
      plan: 'Wöchentlich',
    ),
    month: UnitWords(
      count: ['{n} Monat', '{n} Monate'],
      per: 'pro Monat',
      every: 'jeden Monat',
      everyN: ['alle {n} Monate'],
      plan: 'Monatlich',
    ),
    year: UnitWords(
      count: ['{n} Jahr', '{n} Jahre'],
      per: 'pro Jahr',
      every: 'jedes Jahr',
      everyN: ['alle {n} Jahre'],
      plan: 'Jährlich',
    ),
    months: [
      'Januar',
      'Februar',
      'März',
      'April',
      'Mai',
      'Juni',
      'Juli',
      'August',
      'September',
      'Oktober',
      'November',
      'Dezember',
    ],
    date: '{d}. {m}',
    dateWithYear: '{d}. {m} {y}',
  ),
  'fr': LanguageRules(
    day: UnitWords(
      count: ['{n} jour', '{n} jours'],
      per: 'par jour',
      every: 'chaque jour',
      everyN: ['tous les {n} jours'],
      plan: 'Quotidien',
    ),
    week: UnitWords(
      count: ['{n} semaine', '{n} semaines'],
      per: 'par semaine',
      every: 'chaque semaine',
      everyN: ['toutes les {n} semaines'],
      plan: 'Hebdomadaire',
    ),
    month: UnitWords(
      count: ['{n} mois'],
      per: 'par mois',
      every: 'chaque mois',
      everyN: ['tous les {n} mois'],
      plan: 'Mensuel',
    ),
    year: UnitWords(
      count: ['{n} an', '{n} ans'],
      per: 'par an',
      every: 'chaque année',
      everyN: ['tous les {n} ans'],
      plan: 'Annuel',
    ),
    months: _monthsFr,
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
    polish: _french,
  ),
  'es': LanguageRules(
    day: UnitWords(
      count: ['{n} día', '{n} días'],
      per: 'al día',
      every: 'cada día',
      everyN: ['cada {n} días'],
      plan: 'Diario',
    ),
    week: UnitWords(
      count: ['{n} semana', '{n} semanas'],
      per: 'a la semana',
      every: 'cada semana',
      everyN: ['cada {n} semanas'],
      plan: 'Semanal',
    ),
    month: UnitWords(
      count: ['{n} mes', '{n} meses'],
      per: 'al mes',
      every: 'cada mes',
      everyN: ['cada {n} meses'],
      plan: 'Mensual',
    ),
    year: UnitWords(
      count: ['{n} año', '{n} años'],
      per: 'al año',
      every: 'cada año',
      everyN: ['cada {n} años'],
      plan: 'Anual',
    ),
    months: [
      'enero',
      'febrero',
      'marzo',
      'abril',
      'mayo',
      'junio',
      'julio',
      'agosto',
      'septiembre',
      'octubre',
      'noviembre',
      'diciembre',
    ],
    date: '{d} de {m}',
    dateWithYear: '{d} de {m} de {y}',
  ),
  'it': LanguageRules(
    day: UnitWords(
      count: ['{n} giorno', '{n} giorni'],
      per: 'al giorno',
      every: 'ogni giorno',
      everyN: ['ogni {n} giorni'],
      plan: 'Giornaliero',
    ),
    week: UnitWords(
      count: ['{n} settimana', '{n} settimane'],
      per: 'a settimana',
      every: 'ogni settimana',
      everyN: ['ogni {n} settimane'],
      plan: 'Settimanale',
    ),
    month: UnitWords(
      count: ['{n} mese', '{n} mesi'],
      per: 'al mese',
      every: 'ogni mese',
      everyN: ['ogni {n} mesi'],
      plan: 'Mensile',
    ),
    year: UnitWords(
      count: ['{n} anno', '{n} anni'],
      per: "all'anno",
      every: 'ogni anno',
      everyN: ['ogni {n} anni'],
      plan: 'Annuale',
    ),
    months: [
      'gennaio',
      'febbraio',
      'marzo',
      'aprile',
      'maggio',
      'giugno',
      'luglio',
      'agosto',
      'settembre',
      'ottobre',
      'novembre',
      'dicembre',
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
    polish: _italian,
  ),
  'pt': LanguageRules(
    day: UnitWords(
      count: ['{n} dia', '{n} dias'],
      per: 'por dia',
      every: 'todos os dias',
      everyN: ['a cada {n} dias'],
      plan: 'Diário',
    ),
    week: UnitWords(
      count: ['{n} semana', '{n} semanas'],
      per: 'por semana',
      every: 'todas as semanas',
      everyN: ['a cada {n} semanas'],
      plan: 'Semanal',
    ),
    month: UnitWords(
      count: ['{n} mês', '{n} meses'],
      per: 'por mês',
      every: 'todos os meses',
      everyN: ['a cada {n} meses'],
      plan: 'Mensal',
    ),
    year: UnitWords(
      count: ['{n} ano', '{n} anos'],
      per: 'por ano',
      every: 'todos os anos',
      everyN: ['a cada {n} anos'],
      plan: 'Anual',
    ),
    months: [
      'janeiro',
      'fevereiro',
      'março',
      'abril',
      'maio',
      'junho',
      'julho',
      'agosto',
      'setembro',
      'outubro',
      'novembro',
      'dezembro',
    ],
    date: '{d} de {m}',
    dateWithYear: '{d} de {m} de {y}',
  ),
  'pl': LanguageRules(
    day: UnitWords(
      count: ['{n} dzień', '{n} dni', '{n} dni'],
      per: 'dziennie',
      every: 'codziennie',
      everyN: ['co {n} dni'],
      plan: 'Dziennie',
    ),
    week: UnitWords(
      count: ['{n} tydzień', '{n} tygodnie', '{n} tygodni'],
      per: 'tygodniowo',
      every: 'co tydzień',
      everyN: ['co {n} tygodni', 'co {n} tygodnie', 'co {n} tygodni'],
      plan: 'Tygodniowo',
    ),
    month: UnitWords(
      count: ['{n} miesiąc', '{n} miesiące', '{n} miesięcy'],
      per: 'miesięcznie',
      every: 'co miesiąc',
      everyN: ['co {n} miesięcy', 'co {n} miesiące', 'co {n} miesięcy'],
      plan: 'Miesięcznie',
    ),
    year: UnitWords(
      count: ['{n} rok', '{n} lata', '{n} lat'],
      per: 'rocznie',
      every: 'co rok',
      everyN: ['co {n} lat', 'co {n} lata', 'co {n} lat'],
      plan: 'Rocznie',
    ),
    months: [
      'stycznia',
      'lutego',
      'marca',
      'kwietnia',
      'maja',
      'czerwca',
      'lipca',
      'sierpnia',
      'września',
      'października',
      'listopada',
      'grudnia',
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
    plural: _polishPlural,
  ),
  'sv': LanguageRules(
    day: UnitWords(
      count: ['{n} dag', '{n} dagar'],
      per: 'per dag',
      every: 'varje dag',
      everyN: ['var {n}:e dag'],
      plan: 'Dagligen',
    ),
    week: UnitWords(
      count: ['{n} vecka', '{n} veckor'],
      per: 'per vecka',
      every: 'varje vecka',
      everyN: ['var {n}:e vecka'],
      plan: 'Veckovis',
    ),
    month: UnitWords(
      count: ['{n} månad', '{n} månader'],
      per: 'per månad',
      every: 'varje månad',
      everyN: ['var {n}:e månad'],
      plan: 'Månadsvis',
    ),
    year: UnitWords(
      count: ['{n} år'],
      per: 'per år',
      every: 'varje år',
      everyN: ['vart {n}:e år'],
      plan: 'Årsvis',
    ),
    months: [
      'januari',
      'februari',
      'mars',
      'april',
      'maj',
      'juni',
      'juli',
      'augusti',
      'september',
      'oktober',
      'november',
      'december',
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
    polish: _swedish,
  ),
  'da': LanguageRules(
    day: UnitWords(
      count: ['{n} dag', '{n} dage'],
      per: 'pr. dag',
      every: 'hver dag',
      everyN: ['hver {n}. dag'],
      plan: 'Dagligt',
    ),
    week: UnitWords(
      count: ['{n} uge', '{n} uger'],
      per: 'pr. uge',
      every: 'hver uge',
      everyN: ['hver {n}. uge'],
      plan: 'Ugentligt',
    ),
    month: UnitWords(
      count: ['{n} måned', '{n} måneder'],
      per: 'pr. måned',
      every: 'hver måned',
      everyN: ['hver {n}. måned'],
      plan: 'Månedligt',
    ),
    year: UnitWords(
      count: ['{n} år'],
      per: 'pr. år',
      every: 'hvert år',
      everyN: ['hvert {n}. år'],
      plan: 'Årligt',
    ),
    months: [
      'januar',
      'februar',
      'marts',
      'april',
      'maj',
      'juni',
      'juli',
      'august',
      'september',
      'oktober',
      'november',
      'december',
    ],
    date: '{d}. {m}',
    dateWithYear: '{d}. {m} {y}',
  ),
  'nb': LanguageRules(
    day: UnitWords(
      count: ['{n} dag', '{n} dager'],
      per: 'per dag',
      every: 'hver dag',
      everyN: ['hver {n}. dag'],
      plan: 'Daglig',
    ),
    week: UnitWords(
      count: ['{n} uke', '{n} uker'],
      per: 'per uke',
      every: 'hver uke',
      everyN: ['hver {n}. uke'],
      plan: 'Ukentlig',
    ),
    month: UnitWords(
      count: ['{n} måned', '{n} måneder'],
      per: 'per måned',
      every: 'hver måned',
      everyN: ['hver {n}. måned'],
      plan: 'Månedlig',
    ),
    year: UnitWords(
      count: ['{n} år'],
      per: 'per år',
      every: 'hvert år',
      everyN: ['hvert {n}. år'],
      plan: 'Årlig',
    ),
    months: [
      'januar',
      'februar',
      'mars',
      'april',
      'mai',
      'juni',
      'juli',
      'august',
      'september',
      'oktober',
      'november',
      'desember',
    ],
    date: '{d}. {m}',
    dateWithYear: '{d}. {m} {y}',
  ),
  'fi': LanguageRules(
    day: UnitWords(
      count: ['{n} päivä', '{n} päivää'],
      per: 'päivässä',
      every: 'joka päivä',
      everyN: ['{n} päivän välein'],
      plan: 'Päivittäin',
    ),
    week: UnitWords(
      count: ['{n} viikko', '{n} viikkoa'],
      per: 'viikossa',
      every: 'joka viikko',
      everyN: ['{n} viikon välein'],
      plan: 'Viikoittain',
    ),
    month: UnitWords(
      count: ['{n} kuukausi', '{n} kuukautta'],
      per: 'kuukaudessa',
      every: 'joka kuukausi',
      everyN: ['{n} kuukauden välein'],
      plan: 'Kuukausittain',
    ),
    year: UnitWords(
      count: ['{n} vuosi', '{n} vuotta'],
      per: 'vuodessa',
      every: 'joka vuosi',
      everyN: ['{n} vuoden välein'],
      plan: 'Vuosittain',
    ),
    months: [
      'tammikuuta',
      'helmikuuta',
      'maaliskuuta',
      'huhtikuuta',
      'toukokuuta',
      'kesäkuuta',
      'heinäkuuta',
      'elokuuta',
      'syyskuuta',
      'lokakuuta',
      'marraskuuta',
      'joulukuuta',
    ],
    date: '{d}. {m}',
    dateWithYear: '{d}. {m} {y}',
  ),
  'cs': LanguageRules(
    day: UnitWords(
      count: ['{n} den', '{n} dny', '{n} dní'],
      per: 'za den',
      every: 'každý den',
      everyN: ['každé {n} dny', 'každé {n} dny', 'každých {n} dní'],
      plan: 'Denně',
    ),
    week: UnitWords(
      count: ['{n} týden', '{n} týdny', '{n} týdnů'],
      per: 'za týden',
      every: 'každý týden',
      everyN: ['každé {n} týdny', 'každé {n} týdny', 'každých {n} týdnů'],
      plan: 'Týdně',
    ),
    month: UnitWords(
      count: ['{n} měsíc', '{n} měsíce', '{n} měsíců'],
      per: 'za měsíc',
      every: 'každý měsíc',
      everyN: ['každé {n} měsíce', 'každé {n} měsíce', 'každých {n} měsíců'],
      plan: 'Měsíčně',
    ),
    year: UnitWords(
      count: ['{n} rok', '{n} roky', '{n} let'],
      per: 'za rok',
      every: 'každý rok',
      everyN: ['každé {n} roky', 'každé {n} roky', 'každých {n} let'],
      plan: 'Ročně',
    ),
    months: [
      'ledna',
      'února',
      'března',
      'dubna',
      'května',
      'června',
      'července',
      'srpna',
      'září',
      'října',
      'listopadu',
      'prosince',
    ],
    date: '{d}. {m}',
    dateWithYear: '{d}. {m} {y}',
    plural: _czechPlural,
  ),
  'tr': LanguageRules(
    day: UnitWords(
      count: ['{n} gün'],
      per: 'günlük',
      every: 'her gün',
      everyN: ['her {n} günde bir'],
      plan: 'Günlük',
    ),
    week: UnitWords(
      count: ['{n} hafta'],
      per: 'haftalık',
      every: 'her hafta',
      everyN: ['her {n} haftada bir'],
      plan: 'Haftalık',
    ),
    month: UnitWords(
      count: ['{n} ay'],
      per: 'aylık',
      every: 'her ay',
      everyN: ['her {n} ayda bir'],
      plan: 'Aylık',
    ),
    year: UnitWords(
      count: ['{n} yıl'],
      per: 'yıllık',
      every: 'her yıl',
      everyN: ['her {n} yılda bir'],
      plan: 'Yıllık',
    ),
    months: [
      'Ocak',
      'Şubat',
      'Mart',
      'Nisan',
      'Mayıs',
      'Haziran',
      'Temmuz',
      'Ağustos',
      'Eylül',
      'Ekim',
      'Kasım',
      'Aralık',
    ],
    date: '{d} {m}',
    dateWithYear: '{d} {m} {y}',
  ),
  'ja': LanguageRules(
    day: UnitWords(
      count: ['{n}日間'],
      per: '／日',
      perN: ['／{n}日'],
      every: '毎日',
      everyN: ['{n}日ごとに'],
      plan: '1日プラン',
    ),
    week: UnitWords(
      count: ['{n}週間'],
      per: '／週',
      perN: ['／{n}週間'],
      every: '毎週',
      everyN: ['{n}週間ごとに'],
      plan: '週間プラン',
    ),
    month: UnitWords(
      count: ['{n}か月間'],
      per: '／月',
      perN: ['／{n}か月'],
      every: '毎月',
      everyN: ['{n}か月ごとに'],
      plan: '月間プラン',
    ),
    year: UnitWords(
      count: ['{n}年間'],
      per: '／年',
      perN: ['／{n}年'],
      every: '毎年',
      everyN: ['{n}年ごとに'],
      plan: '年間プラン',
    ),
    months: _numbered,
    date: '{m}月{d}日',
    dateWithYear: '{y}年{m}月{d}日',
  ),
  'ko': LanguageRules(
    day: UnitWords(
      count: ['{n}일'],
      per: '/일',
      perN: ['/{n}일'],
      every: '매일',
      everyN: ['{n}일마다'],
      plan: '일간',
    ),
    week: UnitWords(
      count: ['{n}주'],
      per: '/주',
      perN: ['/{n}주'],
      every: '매주',
      everyN: ['{n}주마다'],
      plan: '주간',
    ),
    month: UnitWords(
      count: ['{n}개월'],
      per: '/월',
      perN: ['/{n}개월'],
      every: '매월',
      everyN: ['{n}개월마다'],
      plan: '월간',
    ),
    year: UnitWords(
      count: ['{n}년'],
      per: '/년',
      perN: ['/{n}년'],
      every: '매년',
      everyN: ['{n}년마다'],
      plan: '연간',
    ),
    months: _numbered,
    date: '{m}월 {d}일',
    dateWithYear: '{y}년 {m}월 {d}일',
  ),
  'zh': LanguageRules(
    day: UnitWords(
      count: ['{n}天'],
      per: '/天',
      perN: ['/{n}天'],
      every: '每天',
      everyN: ['每{n}天'],
      plan: '按天',
    ),
    week: UnitWords(
      count: ['{n}周'],
      per: '/周',
      perN: ['/{n}周'],
      every: '每周',
      everyN: ['每{n}周'],
      plan: '按周',
    ),
    month: UnitWords(
      count: ['{n}个月'],
      per: '/月',
      perN: ['/{n}个月'],
      every: '每月',
      everyN: ['每{n}个月'],
      plan: '按月',
    ),
    year: UnitWords(
      count: ['{n}年'],
      per: '/年',
      perN: ['/{n}年'],
      every: '每年',
      everyN: ['每{n}年'],
      plan: '按年',
    ),
    months: _numbered,
    date: '{m}月{d}日',
    dateWithYear: '{y}年{m}月{d}日',
  ),
};

/// The language of [languages] for a language code: a Norwegian phone says `no`, `nb` or `nn`.
/// English for one there is not.
String languageFor(String? code) => switch (code) {
  final c? when languages.containsKey(c) || PaywallLanguages._paywall.containsKey(c) => c,
  'no' || 'nn' => 'nb',
  _ => 'en',
};

/// Words an app adds for a language the package has none in, or puts in place of the package's own.
abstract final class PaywallLanguages {
  static final Map<String, LanguageRules> _rules = {};
  static final Map<String, Map<String, String>> _paywall = {};
  static final Map<String, Map<String, String>> _account = {};

  /// Adds the language [code] (`ar`), or changes some words of one there is. [paywall] and [account]
  /// hold the words by key; the keys and their placeholders are those of `lib/src/l10n/`. A word that
  /// is left out stays in the package's own language, or in English. [rules] says how the language
  /// writes a length of time and a date; without it a new language uses the English ones.
  ///
  /// Call it before the first paywall, in `main()`.
  static void add(
    String code, {
    Map<String, String> paywall = const {},
    Map<String, String> account = const {},
    LanguageRules? rules,
  }) {
    if (rules != null) _rules[code] = rules;
    _paywall[code] = {...?_paywall[code], ...paywall};
    _account[code] = {...?_account[code], ...account};
  }

  /// Takes back what [add] added for [code].
  static void remove(String code) {
    _rules.remove(code);
    _paywall.remove(code);
    _account.remove(code);
  }

  /// Every language there are words in.
  static List<String> get all => {...languages.keys, ..._paywall.keys}.toList()..sort();
}

/// The words of one language, by key, with the lengths of time and dates that go into them.
abstract class LanguageStrings {
  const LanguageStrings(this.language);

  /// The language of these words: `en`, `nl`, `de` ...
  final String language;

  Map<String, Map<String, String>> get _own;
  Map<String, Map<String, String>> get _added;

  LanguageRules get rules =>
      PaywallLanguages._rules[language] ?? languages[language] ?? languages['en']!;

  static final _placeholder = RegExp(r'\{(\w+)\}');

  /// The word [key], with each `{name}` replaced.
  String t(String key, [Map<String, String> args = const {}]) {
    final text = _added[language]?[key] ?? _own[language]?[key] ?? _own['en']![key] ?? '';
    if (args.isEmpty) return text;
    return rules.polish(text.replaceAllMapped(_placeholder, (m) => args[m[1]!] ?? m[0]!));
  }

  /// "a month", "every 3 months": what a price is for. Empty for something that is not a period.
  String periodOf(IsoPeriod? p) {
    if (p == null) return '';
    final u = rules.unit(p.unit);
    return p.count == 1 ? u.per : rules.polish(rules.form(u.perN ?? u.everyN, p.count));
  }

  /// "every month", "every 3 months".
  String everyOf(IsoPeriod? p) {
    if (p == null) return '';
    final u = rules.unit(p.unit);
    return p.count == 1 ? u.every : rules.polish(rules.form(u.everyN, p.count));
  }

  /// "7 days", "1 week", "3 months".
  String lengthOf(int n, String unit) => rules.form(rules.unit(unit).count, n);

  /// "14 April", with the year when [d] is more than 300 days from [now] or [now] is not given.
  String dateOf(DateTime d, {DateTime? now, bool? withYear}) {
    final local = d.toLocal();
    final year = withYear ?? (now == null || d.difference(now).abs() > const Duration(days: 300));
    return rules.polish(rules.dateOf(local, withYear: year));
  }
}

abstract class PaywallLanguageStrings extends LanguageStrings {
  const PaywallLanguageStrings(super.language);

  @override
  Map<String, Map<String, String>> get _own => paywallWords;
  @override
  Map<String, Map<String, String>> get _added => PaywallLanguages._paywall;
}

abstract class AccountLanguageStrings extends LanguageStrings {
  const AccountLanguageStrings(super.language);

  @override
  Map<String, Map<String, String>> get _own => accountWords;
  @override
  Map<String, Map<String, String>> get _added => PaywallLanguages._account;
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
