import 'dart:math' as math;

import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'services/api_client.dart';
import 'services/itinéraire/directions_service.dart';
import 'services/realtime_service.dart';
import 'services/session.dart';

String get currentUserId => AppSession.instance.currentUser?.id ?? '';

/// Commission de la plateforme affichée aux utilisateurs (5 %).
const double kMooviCommissionRate = 0.05;

/// Catégories de course proposées par l'application (la catégorie
/// « confort » n'est plus proposée).
const List<String> kRideTypes = ['voiture', 'moto'];

/// Le client ne peut pas proposer moins de 70 % de l'estimation.
const double kMinPriceRatio = 0.70;

/// Plafond du prix proposé par le client : 3 × l'estimation.
const int kMaxPriceFactor = 3;

/// Durée d'affichage d'une proposition de chauffeur (si l'API ne donne pas
/// `expiresAt`).
const Duration kOfferLifetime = Duration(seconds: 15);

/// Prix d'une catégorie pour un trajet (`priceEstimates[type]` de
/// `POST /api/maps/routes/compute`) : estimation de l'API (proposée telle
/// quelle), minimum autorisé (70 % de l'estimation), plafond client, pas du
/// sélecteur et monnaie. Montants entiers.
class RidePriceEstimate {
  const RidePriceEstimate({
    required this.rideType,
    required this.estimate,
    required this.min,
    required this.max,
    required this.step,
    this.driverMax,
    this.currency,
  });

  final String rideType;

  /// Estimation (= prix conseillé, `estimatedPrice` de la course).
  final int estimate;

  /// Prix minimum accepté par l'API (70 % de l'estimation).
  final int min;

  /// Plafond du sélecteur côté client (3 × l'estimation).
  final int max;

  /// Prix maximum qu'un chauffeur peut contre-proposer (information).
  final int? driverMax;
  final int step;

  /// Code monnaie (XOF, XAF, MAD).
  final String? currency;

  /// Lit les champs `estimate` / `min` / `driverMax` / `step` / `currency`,
  /// avec repli sur les anciens noms (`recommendedPrice`, `minPrice`,
  /// `maxPrice`).
  static RidePriceEstimate? fromJson(Map<String, dynamic> json) {
    final estimate = (asNum(json['estimate']) ??
            asNum(json['suggested']) ??
            asNum(json['recommendedPrice']))
        ?.round();
    if (estimate == null || estimate <= 0) return null;
    final floor = asNum(json['minPrice'])?.round() ?? 0;
    final min = (asNum(json['min'])?.round() ??
            math.max((estimate * kMinPriceRatio).ceil(), floor))
        .clamp(0, estimate);
    var max = estimate * kMaxPriceFactor;
    final serverMax = asNum(json['maxPrice'])?.round();
    if (serverMax != null && serverMax >= estimate) {
      max = math.min(max, serverMax);
    }
    return RidePriceEstimate(
      rideType: json['rideType']?.toString() ?? 'voiture',
      estimate: estimate,
      min: min,
      max: max,
      step: math.max(1, asNum(json['step'])?.round() ?? 50),
      driverMax: asNum(json['driverMax'])?.round(),
      currency: json['currency']?.toString(),
    );
  }
}

/// Itinéraire et prix par catégorie (`POST /api/maps/routes/compute`).
Future<({RouteInfo route, Map<String, RidePriceEstimate> prices})>
    computeRideRoute(LatLng from, LatLng to) async {
  final data = await ApiClient.instance.request(
    'POST',
    '/api/maps/routes/compute',
    body: {
      'originLat': from.latitude,
      'originLng': from.longitude,
      'destinationLat': to.latitude,
      'destinationLng': to.longitude,
      'travelMode': 'DRIVE',
    },
  );
  final encoded = data['encodedPolyline']?.toString() ?? '';
  if (encoded.isEmpty) throw Exception('Aucun itinéraire trouvé');

  final raw = data['priceEstimates'];
  final entries = raw is Map
      ? raw.entries.map((e) => {
            'rideType': e.key,
            if (e.value is Map) ...Map<String, dynamic>.from(e.value as Map),
          })
      : (raw as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e));
  final prices = <String, RidePriceEstimate>{};
  for (final json in entries) {
    final estimate = RidePriceEstimate.fromJson(json);
    if (estimate != null && kRideTypes.contains(estimate.rideType)) {
      prices[estimate.rideType] = estimate;
    }
  }

  return (
    route: RouteInfo(
      points: PolylinePoints.decodePolyline(encoded)
          .map((p) => LatLng(p.latitude, p.longitude))
          .toList(),
      distanceMeters: asNum(data['distanceMeters'])?.toInt() ?? 0,
      duration: Duration(seconds: asNum(data['durationSeconds'])?.toInt() ?? 0),
      encodedPolyline: encoded,
    ),
    prices: prices,
  );
}

String _two(int v) => v.toString().padLeft(2, '0');

/// Date au format ISO 8601 UTC sans millisecondes : « 2026-12-01T07:30:00Z ».
String isoUtc(DateTime date) {
  final d = date.toUtc();
  return '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}'
      'T${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}Z';
}

/// Date de prise en charge d'une course planifiée (heure locale), ou null
/// pour une course immédiate.
DateTime? rideScheduledAt(Map<String, dynamic> ride) {
  final at = asDate(ride['scheduledAt']);
  if (at == null) return null;
  if (ride['isScheduled'] == false) return null;
  return at;
}

/// Badge des courses planifiées : « Prévue le 01/12 à 08:30 ».
String scheduledBadgeLabel(DateTime at) =>
    'Prévue le ${_two(at.day)}/${_two(at.month)} à ${_two(at.hour)}:${_two(at.minute)}';

/// Crée une course (`POST /api/rides`) et renvoie son identifiant.
/// [scheduledAt] (optionnel) planifie la prise en charge : entre 15 min et
/// 7 jours à l'avance, sinon l'API répond `INVALID_SCHEDULE`.
/// Lève [ApiException] (ex. `ACTIVE_RIDE_EXISTS`, `PRICE_OUT_OF_RANGE`,
/// `INVALID_SCHEDULE`).
Future<String?> addRide(
    {required double departureLat,
    required double departureLng,
    required double destinationLat,
    required double destinationLng,
    required int price,
    String departureAddress = 'Point de départ',
    String destinationAddress = 'Destination',
    String rideType = 'voiture',
    String distanceText = '',
    String durationText = '',
    int? distanceMeters,
    int? durationSeconds,
    String? polyline,
    String? promoCode,
    DateTime? scheduledAt}) async {
  final data = await ApiClient.instance.request('POST', '/api/rides', body: {
    'departureLat': departureLat,
    'departureLng': departureLng,
    'destinationLat': destinationLat,
    'destinationLng': destinationLng,
    'departureAddress': departureAddress,
    'destinationAddress': destinationAddress,
    'rideType': rideType,
    'price': price,
    if (distanceText.isNotEmpty) 'distanceText': distanceText,
    if (durationText.isNotEmpty) 'durationText': durationText,
    if (distanceMeters != null && distanceMeters > 0)
      'distanceMeters': distanceMeters,
    if (durationSeconds != null && durationSeconds > 0)
      'durationSeconds': durationSeconds,
    if (polyline != null && polyline.isNotEmpty) 'polyline': polyline,
    if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
    if (scheduledAt != null) 'scheduledAt': isoUtc(scheduledAt),
  });
  return (data['id'] ?? data['rideId'])?.toString();
}

/// Chauffeurs disponibles autour d'un point (`GET /api/drivers/nearby`).
Future<List<Map<String, dynamic>>> findNearbyDrivers(
    double latitude, double longitude,
    {String? vehicleType}) async {
  final data = await ApiClient.instance.request('GET', '/api/drivers/nearby',
      query: {'lat': latitude, 'lng': longitude, 'vehicleType': vehicleType});
  return (data['drivers'] as List? ?? const [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
}

/// Course du passager pendant la recherche de chauffeur : statut + offres en
/// une seule requête (`GET /api/rides/<id>` renvoie les offres au passager).
///
/// Rechargée à chaque offre reçue / retirée et à chaque changement de statut
/// (acceptée, annulée, expirée). Une offre expirée (`ride:offer_expired`,
/// 15 s) est retirée localement, sans requête. Interrogation de secours
/// toutes les 6 s seulement si le socket est coupé.
Stream<Map<String, dynamic>> watchRideWithOffers(String rideId) =>
    liveApi<Map<String, dynamic>>(
      () => ApiClient.instance.request('GET', '/api/rides/$rideId'),
      rideId: rideId,
      events: const {
        'ride:offer_received',
        'ride:offer_withdrawn',
        'ride:offer_expired',
        'ride:accepted',
        'ride:status_changed',
        'ride:cancelled',
        'ride:expired',
        'ride:taken',
      },
      where: (e) => e.rideId == rideId,
      onEvent: (e, last) {
        if (e.name != 'ride:offer_expired' || last == null) return null;
        final offerId = e.data['offerId']?.toString();
        if (offerId == null) return null;
        return {
          ...last,
          'offers': [
            for (final o in (last['offers'] as List? ?? const []))
              if (o is! Map || (o['id'] ?? o['offerId'])?.toString() != offerId)
                o,
          ],
        };
      },
      fallback: const Duration(seconds: 6),
      safety: const Duration(seconds: 20),
    );
