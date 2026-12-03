import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../services/api_client.dart';

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.description,
    required this.mainText,
    this.secondaryText = '',
  });

  final String placeId;

  /// Texte complet, à mettre dans le champ une fois la suggestion choisie.
  final String description;

  /// Nom du lieu (ligne 1 dans l'UI), ex. "Gare de Rabat-Ville".
  final String mainText;

  /// Ville / pays (ligne 2 dans l'UI).
  final String secondaryText;
}

/// Lieu déjà connu affiché dans la recherche (destination récente).
class KnownPlace {
  const KnownPlace({
    required this.label,
    required this.address,
    required this.position,
    String? fieldText,
  }) : _fieldText = fieldText;

  final String? _fieldText;

  /// Texte placé dans le champ de recherche quand on choisit ce lieu.
  String get fieldText => _fieldText ?? label;

  final String label;
  final String address;
  final LatLng position;
}

class PlacesException implements Exception {
  const PlacesException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Recherche de lieux Google Places **via le proxy de l'API Moovi**
/// (`/api/maps/places/*`). La clé Google est stockée dans le `.env` de l'API.
class PlacesService {
  PlacesService({ApiClient? client}) : _api = client ?? ApiClient.instance;

  final ApiClient _api;

  Future<List<PlaceSuggestion>> autocomplete(
    String input, {
    String? sessionToken,
    String language = 'fr',
    String? country, // code ISO, ex. 'ga'
    LatLng? bias, // favorise les résultats proches de ce point
    int biasRadiusMeters = 50000,
  }) async {
    final data = await _call(() => _api.request(
          'GET',
          '/api/maps/places/autocomplete',
          query: {
            'input': input,
            'language': language,
            'country': country,
            'sessionToken': sessionToken,
            if (bias != null) 'lat': bias.latitude,
            if (bias != null) 'lng': bias.longitude,
          },
        ));

    final predictions = (data['predictions'] as List?) ?? const [];
    return predictions
        .whereType<Map>()
        .map((p) {
          final description = p['description']?.toString() ?? '';
          return PlaceSuggestion(
            placeId: p['placeId']?.toString() ?? '',
            description: description,
            mainText: p['mainText']?.toString() ?? description,
            secondaryText: p['secondaryText']?.toString() ?? '',
          );
        })
        .where((s) => s.placeId.isNotEmpty)
        .toList();
  }

  Future<LatLng> details(
    String placeId, {
    String? sessionToken,
    String language = 'fr',
  }) async {
    final data = await _call(() => _api.request(
          'GET',
          '/api/maps/places/details',
          query: {'placeId': placeId, 'sessionToken': sessionToken},
        ));
    final lat = asNum(data['latitude']);
    final lng = asNum(data['longitude']);
    if (lat == null || lng == null) {
      throw const PlacesException('Lieu introuvable.');
    }
    return LatLng(lat.toDouble(), lng.toDouble());
  }

  /// Le proxy de géocodage inverse ne répond pas (route absente) : on
  /// n'insiste pas pendant la session.
  static bool _reverseUnavailable = false;

  /// Adresse lisible d'un point (`GET /api/maps/geocode/reverse`), ou null
  /// si elle est inconnue ou si l'API ne propose pas encore ce service.
  /// Ne lève jamais d'exception : le point reste utilisable sans adresse.
  Future<String?> reverseGeocode(LatLng position,
          {String language = 'fr'}) async =>
      (await reverseLookup(position, language: language)).address;

  /// Comme [reverseGeocode], mais indique aussi si le point est hors de la
  /// zone de service du pays de l'utilisateur (refus `OUTSIDE_SERVICE_AREA`
  /// de l'API) : ce point ne peut alors pas servir à une course.
  Future<ReverseLookup> reverseLookup(LatLng position,
      {String language = 'fr'}) async {
    try {
      return ReverseLookup(
          address: await _reverseAddress(position, language: language));
    } on ApiException catch (e) {
      if (e.code == 'OUTSIDE_SERVICE_AREA') {
        return ReverseLookup(outsideServiceArea: true, message: e.message);
      }
      return const ReverseLookup();
    } catch (_) {
      return const ReverseLookup();
    }
  }

  Future<String?> _reverseAddress(LatLng position,
      {required String language}) async {
    if (_reverseUnavailable) return null;
    try {
      final data = await _api.request(
        'GET',
        '/api/maps/geocode/reverse',
        query: {
          'lat': position.latitude,
          'lng': position.longitude,
          'language': language,
        },
      );
      final address =
          (data['address'] ?? data['formattedAddress'] ?? data['description'])
              ?.toString()
              .trim();
      return address == null || address.isEmpty ? null : address;
    } on ApiException catch (e) {
      // Hors zone : remonté à [reverseLookup] (pas une panne du service).
      if (e.code == 'OUTSIDE_SERVICE_AREA') rethrow;
      // Route absente de l'API (ancienne version) : ne plus insister. Une
      // adresse simplement introuvable pour ce point (ADDRESS_NOT_FOUND) ne
      // désactive pas le service.
      final routeMissing = (e.statusCode == 404 && e.code != 'ADDRESS_NOT_FOUND') ||
          e.statusCode == 405;
      if (routeMissing) _reverseUnavailable = true;
      return null;
    }
  }

  /// Dernières destinations distinctes des courses du passager
  /// (`GET /api/users/me/recent-destinations`), les plus récentes d'abord.
  Future<List<KnownPlace>> recentDestinations({int limit = 5}) async {
    final data = await _api.request('GET', '/api/users/me/recent-destinations',
        query: {'limit': limit});
    final result = <KnownPlace>[];
    for (final raw
        in (data['destinations'] as List? ?? const []).whereType<Map>()) {
      final lat = asNum(raw['latitude']);
      final lng = asNum(raw['longitude']);
      final address = raw['address']?.toString().trim() ?? '';
      if (lat == null || lng == null || address.isEmpty) continue;
      final parts = address.split(',');
      result.add(KnownPlace(
        label: parts.first.trim(),
        address: parts.length > 1 ? parts.skip(1).join(',').trim() : address,
        position: LatLng(lat.toDouble(), lng.toDouble()),
        fieldText: address,
      ));
    }
    return result;
  }

  Future<Map<String, dynamic>> _call(
      Future<Map<String, dynamic>> Function() request) async {
    try {
      return await request();
    } on ApiException catch (e) {
      throw PlacesException(e.message);
    } catch (_) {
      throw const PlacesException(
          'Connexion impossible. Vérifiez votre réseau.');
    }
  }

  void dispose() {}
}

/// Résultat d'une recherche d'adresse pour un point choisi sur la carte.
class ReverseLookup {
  const ReverseLookup({
    this.address,
    this.outsideServiceArea = false,
    this.message,
  });

  /// Adresse lisible, ou null si elle est inconnue.
  final String? address;

  /// Point hors de la zone de service du pays de l'utilisateur.
  final bool outsideServiceArea;

  /// Message de l'API à afficher quand [outsideServiceArea] est vrai.
  final String? message;
}
