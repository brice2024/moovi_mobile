// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/demand_service.dart';
import '../theme/moovi_tokens.dart';

/// Notice « zone d'affluence » de l'espace chauffeur : où aller pour avoir
/// plus de chances de recevoir des courses, avec l'itinéraire en un geste.
class DemandZoneBanner extends StatelessWidget {
  const DemandZoneBanner({super.key, required this.zones});

  /// Zones triées par l'API (les plus fortes et les plus proches d'abord).
  final List<DemandZone> zones;

  @override
  Widget build(BuildContext context) {
    if (zones.isEmpty) return const SizedBox.shrink();
    final inside = zones.where((z) => z.insideZone).toList();
    if (inside.isNotEmpty) return _InsideCard(zone: inside.first);
    final zone = zones.first;
    final others = zones.length - 1;
    final distance = zone.distanceKm == null
        ? ''
        : ' · ${zone.distanceKm!.toStringAsFixed(1).replaceAll('.', ',')} km';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(MooviShape.radius),
        elevation: 2,
        shadowColor: Colors.black26,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(MooviShape.radius),
            border: Border.all(
                color: zone.color.withValues(alpha: 0.5), width: 1.4),
          ),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: zone.color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child:
                  Icon(Icons.local_fire_department_rounded, color: zone.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zone.isHigh ? 'Forte affluence' : 'Affluence en hausse',
                    style: TextStyle(
                      color: zone.color,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                    ),
                  ),
                  Text(
                    '${zone.label}$distance',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: MooviColors2.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    zone.message ??
                        (others > 0
                            ? 'Plus de chances d\'avoir des courses · $others autre${others > 1 ? 's' : ''} zone${others > 1 ? 's' : ''}'
                            : 'Plus de chances d\'avoir des courses'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: MooviColors2.textGrey, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: zone.color,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => DemandService.navigateTo(context, zone.center),
              icon: const Icon(Icons.navigation_rounded, size: 18),
              label: const Text('Y aller'),
            ),
          ]),
        ),
      ),
    );
  }
}

class _InsideCard extends StatelessWidget {
  const _InsideCard({required this.zone});
  final DemandZone zone;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFE8F5E9),
          borderRadius: BorderRadius.circular(MooviShape.radius),
          border:
              Border.all(color: MooviColors2.success.withValues(alpha: 0.5)),
        ),
        child: Row(children: [
          const Icon(Icons.check_circle_rounded, color: MooviColors2.success),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Vous êtes dans une zone de forte affluence (${zone.label}). '
              'Restez en ligne : les demandes arrivent ici.',
              style: const TextStyle(color: MooviColors2.ink, fontSize: 13),
            ),
          ),
        ]),
      ),
    );
  }
}
