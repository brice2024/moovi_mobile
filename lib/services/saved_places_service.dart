import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'api_client.dart';

/// Lieu affiché dans la recherche (enregistré ou destination récente).
class KnownPlace {
  const KnownPlace({
    required this.label,
    required this.address,
    required this.position,
    this.id,
    String? fieldText,
  }) : _fieldText = fieldText;

  final String? _fieldText;

  /// Texte placé dans le champ de recherche quand on choisit ce lieu.
  String get fieldText => _fieldText ?? label;

  /// Identifiant du lieu enregistré (null pour une destination récente).
  final String? id;
  final String label;
  final String address;
  final LatLng position;

  bool isNear(LatLng other) =>
      (position.latitude - other.latitude).abs() < 0.0002 &&
      (position.longitude - other.longitude).abs() < 0.0002;
}

/// Lieux enregistrés (`/api/users/me/saved-places`, 20 au maximum) et
/// destinations récentes (`/api/users/me/recent-destinations`).
class SavedPlacesService {
  SavedPlacesService._();
  static final SavedPlacesService instance = SavedPlacesService._();

  final _api = ApiClient.instance;

  /// Nombre maximum de lieux enregistrés (au-delà : `SAVED_PLACES_LIMIT`).
  static const maxSavedPlaces = 20;

  /// Derniers lieux enregistrés connus (mis à jour après chaque modification).
  final ValueNotifier<List<KnownPlace>> saved = ValueNotifier(const []);

  /// `GET /api/users/me/saved-places`
  Future<List<KnownPlace>> refreshSaved() async {
    final data = await _api.request('GET', '/api/users/me/saved-places');
    final places = [
      for (final raw in (data['places'] as List? ?? const []).whereType<Map>())
        if (_savedFrom(Map<String, dynamic>.from(raw)) case final p?) p,
    ];
    saved.value = places;
    return places;
  }

  /// `POST /api/users/me/saved-places` (422 `SAVED_PLACES_LIMIT` au-delà de 20).
  Future<KnownPlace?> savePlace({
    required String label,
    required String address,
    required LatLng position,
  }) async {
    final data = await _api.request('POST', '/api/users/me/saved-places', body: {
      'label': label,
      'address': address,
      'latitude': position.latitude,
      'longitude': position.longitude,
    });
    final raw = data['place'] is Map ? data['place'] as Map : data;
    final place = _savedFrom(Map<String, dynamic>.from(raw));
    if (place != null) {
      saved.value = [
        place,
        for (final p in saved.value)
          if (p.id != place.id) p,
      ];
    }
    return place;
  }

  /// `DELETE /api/users/me/saved-places/<id>`
  Future<void> deletePlace(String id) async {
    await _api.request('DELETE', '/api/users/me/saved-places/$id');
    saved.value = [
      for (final p in saved.value)
        if (p.id != id) p,
    ];
  }

  /// Dernières destinations distinctes des courses du passager.
  Future<List<KnownPlace>> recentDestinations({int limit = 5}) async {
    final data = await _api.request('GET', '/api/users/me/recent-destinations',
        query: {'limit': limit});
    final result = <KnownPlace>[];
    for (final raw in (data['destinations'] as List? ?? const []).whereType<Map>()) {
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

  KnownPlace? _savedFrom(Map<String, dynamic> data) {
    final lat = asNum(data['latitude']);
    final lng = asNum(data['longitude']);
    if (lat == null || lng == null) return null;
    final address = data['address']?.toString() ?? '';
    final label = data['label']?.toString() ?? '';
    return KnownPlace(
      id: data['id']?.toString(),
      label: label.isEmpty ? address : label,
      address: address,
      position: LatLng(lat.toDouble(), lng.toDouble()),
      fieldText: address.isEmpty ? null : address,
    );
  }
}
