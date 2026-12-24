// Petits utilitaires de mise en forme (nombres, dates) sans dépendance à intl.
// Les montants se formatent avec `formatMoney` (theme/moovi_countries.dart),
// les dates de l'API se lisent avec `asDate` (services/api_client.dart).

/// 12500 -> "12 500".
String formatNumber(num amount) {
  final value = amount.round();
  final digits = value.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  return '${value < 0 ? '-' : ''}$buf';
}

/// Version compacte pour les axes de graphique : 12500 -> "12,5k".
String formatCompact(num value) {
  if (value.abs() >= 1000000) return '${_trim(value / 1000000)}M';
  if (value.abs() >= 1000) return '${_trim(value / 1000)}k';
  return value.round().toString();
}

/// Taux de commission : 0.05 -> "5 %", 0.125 -> "12,5 %".
String formatRate(double rate) {
  final pct = rate * 100;
  if ((pct - pct.round()).abs() < 0.05) return '${pct.round()} %';
  return '${pct.toStringAsFixed(1).replaceAll('.', ',')} %';
}

String _trim(num v) {
  final s = v.toStringAsFixed(1);
  return (s.endsWith('.0') ? s.substring(0, s.length - 2) : s)
      .replaceAll('.', ',');
}

const _monthsShort = [
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

/// Noms des mois en français (« Janvier » … « Décembre »).
const kMonthsFr = [
  'Janvier',
  'Février',
  'Mars',
  'Avril',
  'Mai',
  'Juin',
  'Juillet',
  'Août',
  'Septembre',
  'Octobre',
  'Novembre',
  'Décembre',
];

/// Jours calendaires de [from] à [to] (dates locales). Calcul sur des dates
/// UTC à minuit : un passage à l'heure d'été ou un changement de décalage
/// (journée de 23 h ou 25 h) ne fausse pas le résultat.
int _calendarDaysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays;

String _hm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// "14:30".
String formatTime(DateTime d) => _hm(d);

/// "AUJOURD'HUI, 14:30" / "HIER, 09:05" / "12 NOV., 14:30".
String formatRelativeDate(DateTime? date, {bool upper = true}) {
  if (date == null) return upper ? "À L'INSTANT" : "À l'instant";
  final now = DateTime.now();
  final diff = _calendarDaysBetween(date, now);
  String label;
  if (diff == 0) {
    label = "Aujourd'hui";
  } else if (diff == 1) {
    label = 'Hier';
  } else {
    label = '${date.day} ${_monthsShort[date.month - 1]}';
    if (date.year != now.year) label += ' ${date.year}';
  }
  final text = '$label, ${_hm(date)}';
  return upper ? text.toUpperCase() : text;
}

/// En-tête de groupe de l'historique : "AUJOURD'HUI", "HIER • 24 OCTOBRE",
/// "22 OCTOBRE" (année ajoutée si différente).
String formatDayHeader(DateTime day) {
  final now = DateTime.now();
  final d = DateTime(day.year, day.month, day.day);
  final diff = _calendarDaysBetween(d, now);
  final date =
      '${d.day} ${kMonthsFr[d.month - 1]}${d.year != now.year ? ' ${d.year}' : ''}'
          .toUpperCase();
  if (diff == 0) return "AUJOURD'HUI";
  if (diff == 1) return 'HIER • $date';
  return date;
}

/// "Octobre 2024".
String formatMonth(DateTime month) =>
    '${kMonthsFr[month.month - 1]} ${month.year}';

/// Jour et mois en toutes lettres : "1er février", "31 janvier".
String formatDayMonth(DateTime day) =>
    '${day.day == 1 ? '1er' : day.day} ${kMonthsFr[day.month - 1].toLowerCase()}';

/// Paramètre `month` de l'API : "2024-10".
String apiMonth(DateTime month) =>
    '${month.year}-${month.month.toString().padLeft(2, '0')}';
