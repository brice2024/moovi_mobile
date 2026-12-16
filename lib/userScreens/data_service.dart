import '../functions.dart';
import '../services/realtime_service.dart';

/// Chauffeurs disponibles affichés sur la carte passager.
///
/// `driverId` des événements `driver:location_updated` /
/// `driver:availability_changed` (et `id` de `GET /api/drivers/nearby`) est
/// un identifiant opaque, stable dans la journée : il ne sert QUE de clé de
/// marqueur sur la carte, jamais à identifier un chauffeur.
class NearbyDriversService {
  /// Délai minimum avant de recharger la liste après un passage en ligne
  /// (`driver:availability_changed`) : les annonces d'un même moment sont
  /// regroupées en une seule requête.
  static const reloadDebounce = Duration(seconds: 2);

  /// `GET /api/drivers/nearby` autour de la position fournie, mis à jour en
  /// temps réel : déplacements appliqués directement depuis
  /// `driver:location_updated`, chauffeur retiré dès qu'il passe hors ligne,
  /// liste rechargée (au plus une fois toutes les [reloadDebounce]) quand
  /// un chauffeur passe en ligne.
  Stream<List<Map<String, dynamic>>> getDrivers(
    ({double latitude, double longitude})? Function() position, {
    Duration interval = const Duration(seconds: 8),
  }) {
    return liveApi<List<Map<String, dynamic>>>(
      () async {
        final pos = position();
        if (pos == null) return const <Map<String, dynamic>>[];
        return findNearbyDrivers(pos.latitude, pos.longitude);
      },
      events: const {'driver:availability_changed', 'driver:location_updated'},
      onEvent: applyDriverEvent,
      debounce: reloadDebounce,
      fallback: interval,
      safety: const Duration(seconds: 30),
    );
  }

  /// Applique localement un événement de la carte : renvoie la nouvelle
  /// liste, ou null quand il faut recharger depuis l'API (chauffeur passé en
  /// ligne).
  static List<Map<String, dynamic>>? applyDriverEvent(
      RealtimeEvent e, List<Map<String, dynamic>>? last) {
    final id = e.data['driverId']?.toString();
    final list = last ?? const <Map<String, dynamic>>[];
    bool isMarker(Map<String, dynamic> d) => d['id']?.toString() == id;

    if (e.name == 'driver:availability_changed') {
      // Passage en ligne : rechargement (regroupé) pour connaître sa fiche.
      if (e.data['isAvailable'] != false) return null;
      // Hors ligne : marqueur retiré sans requête.
      return [for (final d in list) if (!isMarker(d)) d];
    }
    if (e.name != 'driver:location_updated') return null;
    // Chauffeur hors de la liste (trop loin) : rien à afficher, pas de
    // rechargement à chaque déplacement des autres chauffeurs.
    if (!list.any(isMarker)) return list;
    return [
      for (final d in list)
        if (isMarker(d))
          {
            ...d,
            'latitude': e.data['latitude'],
            'longitude': e.data['longitude'],
            'heading': e.data['heading'] ?? d['heading'],
            // Catégorie du véhicule (voiture, confort, moto) : marqueur et
            // délais d'approche par catégorie.
            if (e.data['vehicleType'] != null)
              'vehicleType': e.data['vehicleType'],
          }
        else
          d,
    ];
  }
}
