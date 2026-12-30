import 'dart:ui' show PlatformDispatcher;

import 'package:geolocator/geolocator.dart';

import '../theme/moovi_countries.dart';

/// Pays Moovi de l'utilisateur, pour présélectionner l'indicatif à l'écran
/// de connexion. Null si aucun indice ne désigne un pays desservi : l'écran
/// garde alors [kDefaultCountry] (Gabon).
///
/// 1. Position, seulement si l'autorisation est déjà accordée : l'écran de
///    connexion ne la demande pas (elle l'est à l'ouverture de la carte).
/// 2. Région réglée dans le téléphone (ex. fr_SN), souvent absente ou « FR ».
Future<MooviCountry?> detectUserCountry() async {
  return await _countryFromPosition() ??
      countryForLocales(PlatformDispatcher.instance.locales);
}

Future<MooviCountry?> _countryFromPosition() async {
  try {
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }
    final position = await Geolocator.getLastKnownPosition() ??
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.low,
            timeLimit: Duration(seconds: 5),
          ),
        );
    return countryForPosition(position.latitude, position.longitude);
  } catch (_) {
    // Localisation désactivée, délai dépassé ou plateforme sans GPS.
    return null;
  }
}
