// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'api_client.dart';
import 'contact_service.dart';

/// Zone d'affluence (`GET /api/drivers/demand-zones`) : beaucoup de demandes
/// et peu de chauffeurs, ou zone annoncée par Moovi (concert, aéroport…).
class DemandZone {
  final String id;
  final String source; // computed | manual
  final String label;
  final String? message;
  final String level; // medium | high
  final LatLng center;
  final double radiusMeters;
  final double? distanceKm;
  final bool insideZone;
  final int? requests;

  const DemandZone({
    required this.id,
    required this.source,
    required this.label,
    required this.level,
    required this.center,
    required this.radiusMeters,
    this.message,
    this.distanceKm,
    this.insideZone = false,
    this.requests,
  });

  bool get isHigh => level == 'high';

  factory DemandZone.fromApi(Map<String, dynamic> j) => DemandZone(
        id: j['id']?.toString() ?? '',
        source: j['source']?.toString() ?? 'computed',
        label: j['label']?.toString() ?? 'Zone de forte affluence',
        message: j['message']?.toString(),
        level: j['level']?.toString() ?? 'medium',
        center: LatLng(asNum(j['latitude'])?.toDouble() ?? 0,
            asNum(j['longitude'])?.toDouble() ?? 0),
        radiusMeters: asNum(j['radiusMeters'])?.toDouble() ?? 500,
        distanceKm: asNum(j['distanceKm'])?.toDouble(),
        insideZone: j['insideZone'] == true,
        requests: asNum(j['requests'])?.toInt(),
      );

  /// Rouge (forte) ou orange (moyenne).
  Color get color => isHigh ? const Color(0xFFE5322D) : const Color(0xFFFF7A00);
}

class DemandService {
  DemandService._();
  static final instance = DemandService._();

  /// Zones proches de [position] (sinon dernière position connue du serveur).
  Future<List<DemandZone>> zonesNear(LatLng? position) async {
    final query = position == null
        ? ''
        : '?lat=${position.latitude}&lng=${position.longitude}';
    final data = await ApiClient.instance
        .request('GET', '/api/drivers/demand-zones$query');
    final raw = data['zones'];
    if (raw is! List) return const [];
    return [
      for (final z in raw)
        if (z is Map) DemandZone.fromApi(Map<String, dynamic>.from(z)),
    ];
  }

  /// Itinéraire vers la zone dans Google Maps (ou le navigateur).
  static Future<void> navigateTo(BuildContext context, LatLng target) =>
      ContactService.open(
        context,
        'https://www.google.com/maps/dir/?api=1'
        '&destination=${target.latitude},${target.longitude}&travelmode=driving',
      );
}
