// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:moovi/services/demand_service.dart';
import 'package:moovi/widgets/demand_zone_banner.dart';

DemandZone _zone({bool inside = false, String level = 'high'}) =>
    DemandZone.fromApi({
      'id': 'c1',
      'source': 'computed',
      'label': 'Louis',
      'level': level,
      'latitude': 0.39,
      'longitude': 9.45,
      'radiusMeters': 600,
      'distanceKm': 2.14,
      'insideZone': inside,
    });

Future<void> _pump(WidgetTester t, List<DemandZone> zones) => t.pumpWidget(
    MaterialApp(home: Scaffold(body: DemandZoneBanner(zones: zones))));

void main() {
  testWidgets('aucune zone : rien n\'est affiché', (t) async {
    await _pump(t, const []);
    expect(find.text('Y aller'), findsNothing);
  });

  testWidgets('zone proche : notice et bouton Y aller', (t) async {
    await _pump(t, [_zone()]);
    expect(find.text('Forte affluence'), findsOneWidget);
    expect(find.text('Louis · 2,1 km'), findsOneWidget);
    expect(find.text('Y aller'), findsOneWidget);
  });

  testWidgets('déjà dans la zone : pas d\'itinéraire', (t) async {
    await _pump(t, [_zone(inside: true)]);
    expect(find.text('Y aller'), findsNothing);
  });

  test('couleur selon le niveau', () {
    expect(_zone().color, const Color(0xFFE5322D));
    expect(_zone(level: 'medium').color, const Color(0xFFFF7A00));
    expect(_zone().center, const LatLng(0.39, 9.45));
  });
}
