// ignore: deprecated_member_use
import 'package:flutter/material.dart';

// Couleurs : jetons du nouveau design dans lib/theme/moovi_tokens.dart
// (MooviColors2, MooviText, MooviShape). Monnaies : lib/theme/moovi_countries.dart
// (formatMoney, currencyLabel). Ce fichier ne garde que les éléments propres
// au parcours course client.

/// Étoiles de note (pictogramme seulement, absent des jetons).
const Color kRideStarColor = Color(0xFFFFB800);

/// Style clair de la carte (maquettes 77 à 101) : fond gris très clair,
/// routes blanches, libellés gris, ni icônes de lieux ni transports.
const String kMooviLightMapStyle = '''
[
  {"elementType": "geometry", "stylers": [{"color": "#F4F4F4"}]},
  {"elementType": "labels.icon", "stylers": [{"visibility": "off"}]},
  {"elementType": "labels.text.fill", "stylers": [{"color": "#8A8A8A"}]},
  {"elementType": "labels.text.stroke", "stylers": [{"color": "#F7F7F7"}]},
  {"featureType": "administrative.locality", "elementType": "labels.text.fill", "stylers": [{"color": "#6B6B6B"}]},
  {"featureType": "administrative.neighborhood", "elementType": "labels.text.fill", "stylers": [{"color": "#9A9A9A"}]},
  {"featureType": "administrative.land_parcel", "stylers": [{"visibility": "off"}]},
  {"featureType": "poi", "elementType": "geometry", "stylers": [{"color": "#EDEDED"}]},
  {"featureType": "poi", "elementType": "labels.text", "stylers": [{"visibility": "off"}]},
  {"featureType": "poi.park", "elementType": "geometry", "stylers": [{"color": "#E6E6E6"}]},
  {"featureType": "road", "elementType": "geometry.fill", "stylers": [{"color": "#FFFFFF"}]},
  {"featureType": "road", "elementType": "geometry.stroke", "stylers": [{"color": "#E3E3E3"}]},
  {"featureType": "road", "elementType": "labels.text.fill", "stylers": [{"color": "#A0A0A0"}]},
  {"featureType": "road.highway", "elementType": "geometry.fill", "stylers": [{"color": "#FFFFFF"}]},
  {"featureType": "road.highway", "elementType": "geometry.stroke", "stylers": [{"color": "#D6D6D6"}]},
  {"featureType": "road.highway", "elementType": "labels.text.fill", "stylers": [{"color": "#7A7A7A"}]},
  {"featureType": "transit", "stylers": [{"visibility": "off"}]},
  {"featureType": "water", "elementType": "geometry", "stylers": [{"color": "#D9DCDF"}]},
  {"featureType": "water", "elementType": "labels.text.fill", "stylers": [{"color": "#A3A7AB"}]}
]
''';

const _frDays = [
  'lundi',
  'mardi',
  'mercredi',
  'jeudi',
  'vendredi',
  'samedi',
  'dimanche'
];
const _frDaysShort = ['Lun.', 'Mar.', 'Mer.', 'Jeu.', 'Ven.', 'Sam.', 'Dim.'];
const _frMonthsShort = [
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

String _two(int v) => v.toString().padLeft(2, '0');

/// « 08:30 »
String formatHour(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

/// « 24/11 à 08:30 »
String formatDayMonthHour(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)} à ${formatHour(d)}';

/// Libellé court d'un jour : « Aujourd'hui », « Demain », « Mer. 26 nov. ».
String formatDayLabel(DateTime d, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final day = DateUtils.dateOnly(d);
  final diff = day.difference(today).inDays;
  if (diff == 0) return "Aujourd'hui";
  if (diff == 1) return 'Demain';
  return '${_frDaysShort[d.weekday - 1]} ${d.day} ${_frMonthsShort[d.month - 1]}';
}

/// Libellé de la puce de planification : « Demain 08:30 ».
String formatScheduleChip(DateTime d) =>
    '${formatDayLabel(d)} ${formatHour(d)}';

/// Libellé long : « mercredi 26 nov. à 08:30 ».
String formatScheduleLong(DateTime d) =>
    '${_frDays[d.weekday - 1]} ${d.day} ${_frMonthsShort[d.month - 1]} à ${formatHour(d)}';

/// Montant entier avec séparateur de milliers, sans monnaie : « 12 500 ».
/// La monnaie s'affiche à côté, en plus petit, avec `currencyLabel`.
String formatAmount(num value) {
  final v = value.round();
  final s = v.abs().toString();
  final buf = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// Partie courte d'une adresse (avant la première virgule).
String shortAddress(String address) {
  final first = address.split(',').first.trim();
  return first.isEmpty ? address : first;
}
