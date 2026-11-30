import 'services/api_client.dart';
import 'services/realtime_service.dart';
import 'services/session.dart';

String get currentUserId => AppSession.instance.currentUser?.id ?? '';

/// Commission de la plateforme affichée aux utilisateurs (5 %).
const double kMooviCommissionRate = 0.05;

/// Catégories de course proposées par l'application (la catégorie
/// « confort » n'est plus proposée).
const List<String> kRideTypes = ['voiture', 'moto'];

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
/// (acceptée, annulée, expirée). Interrogation de secours toutes les 6 s
/// seulement si le socket est coupé.
Stream<Map<String, dynamic>> watchRideWithOffers(String rideId) =>
    liveApi<Map<String, dynamic>>(
      () => ApiClient.instance.request('GET', '/api/rides/$rideId'),
      rideId: rideId,
      events: const {
        'ride:offer_received',
        'ride:offer_withdrawn',
        'ride:accepted',
        'ride:status_changed',
        'ride:cancelled',
        'ride:expired',
        'ride:taken',
      },
      where: (e) => e.rideId == rideId,
      fallback: const Duration(seconds: 6),
      safety: const Duration(seconds: 20),
    );
