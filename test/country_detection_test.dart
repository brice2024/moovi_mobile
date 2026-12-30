import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/theme/moovi_countries.dart';

/// Pays deviné pour l'indicatif de l'écran de connexion : position (zones
/// approximatives) ou région du téléphone, seulement parmi les pays Moovi.
void main() {
  test('position : pays Moovi, null ailleurs', () {
    expect(countryForPosition(0.39, 9.45), kGabon); // Libreville
    expect(countryForPosition(-0.72, 8.78), kGabon); // Port-Gentil
    expect(countryForPosition(6.13, 1.22), kTogo); // Lomé
    expect(countryForPosition(14.69, -17.44), kSenegal); // Dakar
    expect(countryForPosition(33.57, -7.59), kMaroc); // Casablanca
    expect(countryForPosition(4.05, 9.70), isNull); // Douala
    expect(countryForPosition(48.85, 2.35), isNull); // Paris
  });

  test('région du téléphone : premier pays Moovi, null sinon', () {
    expect(countryForLocales(const [Locale('fr', 'FR'), Locale('fr', 'SN')]),
        kSenegal);
    expect(countryForLocales(const [Locale('fr', 'GA')]), kGabon);
    expect(countryForLocales(const [Locale('en', 'US'), Locale('fr')]), isNull);
  });

  test('Gabon par défaut', () {
    expect(kDefaultCountry, kGabon);
  });
}
