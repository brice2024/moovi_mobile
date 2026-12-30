import 'dart:ui' show Locale;

import '../services/session.dart';

/// Pays où Moovi est ouvert, avec leur indicatif et leur monnaie.
///
/// Source unique côté app : ne jamais écrire « FCFA », « +241 » ou un pays en
/// dur dans les écrans. Utiliser [formatMoney], [currencyLabel] et
/// [kMooviCountries] / [countryForPhone].
class MooviCountry {
  const MooviCountry({
    required this.iso2,
    required this.iso3,
    required this.name,
    required this.dialCode,
    required this.currency,
    required this.mobileMoney,
    required this.priceSteps,
    this.trunkZero = false,
    this.nationalDigits,
    this.strictTrunkZero = false,
  });

  /// Code ISO alpha-2 (ex. « TG »), utilisé par le sélecteur d'indicatif.
  final String iso2;

  /// Code ISO alpha-3 (ex. « TGO »), utilisé par l'API et PawaPay.
  final String iso3;
  final String name;

  /// Indicatif international, ex. « +228 ».
  final String dialCode;

  /// Code monnaie ISO 4217 : XOF, XAF ou MAD.
  final String currency;

  /// Recharge / paiement Mobile Money disponible dans ce pays.
  final bool mobileMoney;

  /// Pas d'augmentation rapide d'un prix négocié par le chauffeur, dans la
  /// monnaie du pays (dirham : petits montants).
  final List<int> priceSteps;

  /// Numéros nationaux écrits avec un « 0 » en tête qui ne fait pas partie
  /// du numéro international : Maroc (06… → +212 6…) et Gabon depuis la
  /// nouvelle numérotation (074 58 58 87 → +241 74 58 58 87). Au Togo et au
  /// Sénégal, il n'y en a pas.
  final bool trunkZero;

  /// Chiffres après l'indicatif, quand la liste de flutter_intl_phone_field
  /// n'est plus à jour (Gabon : 8, elle en indique 9). Null : longueurs de
  /// cette liste.
  final int? nationalDigits;

  /// Le « 0 » initial n'est accepté qu'avec le format national complet : le
  /// numéro international ne commence jamais par 0 (Gabon : « 07458587 »,
  /// chiffre oublié ou ancien numéro à 8 chiffres, est refusé ; Maroc :
  /// « 074676741 », souvent un numéro gabonais saisi avec +212).
  final bool strictTrunkZero;
}

const MooviCountry kTogo = MooviCountry(
    iso2: 'TG', iso3: 'TGO', name: 'Togo', dialCode: '+228',
    currency: 'XOF', mobileMoney: true, priceSteps: [500, 1000, 2000]);

/// Gabon : +241 suivi de 8 chiffres ; le 0 du format national à 9 chiffres
/// (074 58 58 87) est retiré.
const MooviCountry kGabon = MooviCountry(
    iso2: 'GA', iso3: 'GAB', name: 'Gabon', dialCode: '+241',
    currency: 'XAF', mobileMoney: true, priceSteps: [500, 1000, 2000],
    trunkZero: true, nationalDigits: 8, strictTrunkZero: true);

const MooviCountry kSenegal = MooviCountry(
    iso2: 'SN', iso3: 'SEN', name: 'Sénégal', dialCode: '+221',
    currency: 'XOF', mobileMoney: true, priceSteps: [500, 1000, 2000]);

/// Au Maroc : pas de Mobile Money (espèces ; wallet rechargé par l'admin).
const MooviCountry kMaroc = MooviCountry(
    iso2: 'MA', iso3: 'MAR', name: 'Maroc', dialCode: '+212',
    currency: 'MAD', mobileMoney: false, priceSteps: [2, 5, 10],
    trunkZero: true, strictTrunkZero: true);

const List<MooviCountry> kMooviCountries = [kTogo, kGabon, kSenegal, kMaroc];

/// Pays par défaut : indicatif proposé à l'écran de connexion quand le pays
/// de l'utilisateur n'est pas deviné, monnaie et carte à défaut d'autre
/// indice.
const MooviCountry kDefaultCountry = kGabon;

/// Pays d'un numéro au format international (null si non pris en charge).
MooviCountry? countryForPhone(String? phone) {
  if (phone == null) return null;
  final p = phone.replaceAll(RegExp(r'\s'), '');
  for (final c in kMooviCountries) {
    if (p.startsWith(c.dialCode)) return c;
  }
  return null;
}

/// Pays à partir d'un code ISO (alpha-2 ou alpha-3).
MooviCountry? countryForCode(String? code) {
  if (code == null) return null;
  final c = code.toUpperCase();
  for (final country in kMooviCountries) {
    if (country.iso2 == c || country.iso3 == c) return country;
  }
  return null;
}

/// Zones approximatives (rectangles) des pays Moovi : latitude min et max,
/// longitude min et max. Elles débordent un peu sur les pays voisins, ce qui
/// suffit pour présélectionner un indicatif que l'utilisateur peut changer.
const Map<String, List<double>> _countryBoxes = {
  'GA': [-3.98, 2.33, 8.65, 14.55],
  'TG': [6.10, 11.14, -0.15, 1.81],
  'SN': [12.30, 16.70, -17.55, -11.35],
  'MA': [27.00, 35.95, -13.30, -0.99],
};

/// Pays Moovi d'une position GPS, null hors des pays desservis.
MooviCountry? countryForPosition(double latitude, double longitude) {
  for (final entry in _countryBoxes.entries) {
    final b = entry.value;
    if (latitude >= b[0] && latitude <= b[1] &&
        longitude >= b[2] && longitude <= b[3]) {
      return countryForCode(entry.key);
    }
  }
  return null;
}

/// Premier pays Moovi parmi les régions réglées dans le téléphone (ex.
/// fr_SN), null si aucune n'est desservie.
MooviCountry? countryForLocales(Iterable<Locale> locales) {
  for (final locale in locales) {
    final country = countryForCode(locale.countryCode);
    if (country != null) return country;
  }
  return null;
}

/// Premier pays Moovi qui utilise la monnaie [currency] (XOF, XAF, MAD), null
/// si aucun.
MooviCountry? countryForCurrency(String? currency) {
  if (currency == null) return null;
  final c = currency.toUpperCase();
  for (final country in kMooviCountries) {
    if (country.currency == c) return country;
  }
  return null;
}

/// Pas d'augmentation rapide d'un prix dans la monnaie [currency] (à défaut,
/// monnaie de l'utilisateur connecté).
List<int> priceStepsFor([String? currency]) =>
    (countryForCurrency(currency ?? currentCurrency()) ?? kDefaultCountry)
        .priceSteps;

/// Monnaie de l'utilisateur connecté : champ `currency` renvoyé par l'API,
/// sinon pays du numéro de téléphone, sinon pays par défaut.
String currentCurrency() {
  final raw = AppSession.instance.currentUser?.raw;
  final fromApi = raw?['currency']?.toString();
  if (fromApi != null && fromApi.isNotEmpty) return fromApi;
  final phone = raw?['phoneNumber']?.toString() ?? raw?['phone']?.toString();
  return countryForPhone(phone)?.currency ?? kDefaultCountry.currency;
}

/// Libellé affiché d'une monnaie : XOF et XAF → « FCFA », MAD → « MAD ».
String currencyLabel([String? currency]) {
  final code = currency ?? currentCurrency();
  switch (code.toUpperCase()) {
    case 'XOF':
    case 'XAF':
      return 'FCFA';
    case 'MAD':
      return 'MAD';
    default:
      return code;
  }
}

/// Montant formaté avec séparateur de milliers et monnaie,
/// ex. « 2 500 FCFA », « 45 MAD ». Les montants sont des entiers.
/// [currency] : code de la course ou du wallet (champ `currency` de l'API) ;
/// à défaut, monnaie de l'utilisateur connecté.
String formatMoney(num? amount, {String? currency, bool withSign = false}) {
  final value = (amount ?? 0).round();
  final digits = value.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  final sign = value < 0 ? '-' : (withSign && value > 0 ? '+' : '');
  return '$sign$buf ${currencyLabel(currency)}';
}
