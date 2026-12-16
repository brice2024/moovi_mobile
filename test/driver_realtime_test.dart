import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/services/driver_presence.dart';
import 'package:moovi/services/realtime_service.dart';
import 'package:moovi/userScreens/data_service.dart';
import 'package:moovi/widgets/driver_availability.dart';

/// Événements temps réel côté chauffeur : notice « zone d'affluence » du
/// bandeau d'accueil et rechargement regroupé de la carte passager.
void main() {
  final rt = RealtimeService.instance;

  void hotZone(String title) => rt.debugEmit(RealtimeEvent(
      'notification:new', {'type': 'demand_zone', 'title': title}));

  group('bandeau « disponible » : zone d\'affluence', () {
    final presence = DriverPresence.instance;
    const idle = 'Vous êtes disponible pour des courses';

    Future<void> pumpBar(WidgetTester t) async {
      presence.online.value = true;
      await t.pumpWidget(
          const MaterialApp(home: Scaffold(body: DriverOnlineBar())));
    }

    tearDown(() => presence.online.value = false);

    testWidgets('la notice s\'efface à expiration', (t) async {
      await pumpBar(t);
      expect(find.text(idle), findsOneWidget);

      hotZone('Forte affluence : Louis');
      await t.pump();
      expect(find.text('Forte affluence : Louis'), findsOneWidget);

      await t.pump(DriverOnlineBar.hotZoneLifetime - const Duration(minutes: 1));
      expect(find.text('Forte affluence : Louis'), findsOneWidget);

      await t.pump(const Duration(minutes: 1));
      expect(find.text('Forte affluence : Louis'), findsNothing);
      expect(find.text(idle), findsOneWidget);
    });

    testWidgets('une nouvelle notice relance le délai', (t) async {
      await pumpBar(t);
      hotZone('Zone A');
      await t.pump(const Duration(minutes: 20));
      hotZone('Zone B');
      await t.pump(const Duration(minutes: 20));
      expect(find.text('Zone B'), findsOneWidget);
      await t.pump(const Duration(minutes: 10));
      expect(find.text('Zone B'), findsNothing);
    });

    testWidgets('changer de disponibilité remet la notice à zéro', (t) async {
      await pumpBar(t);
      hotZone('Zone C');
      await t.pump();
      expect(find.text('Zone C'), findsOneWidget);

      presence.online.value = false;
      await t.pump();
      presence.online.value = true;
      await t.pump();
      expect(find.text('Zone C'), findsNothing);
      expect(find.text(idle), findsOneWidget);
    });
  });

  group('carte passager : chauffeurs proches', () {
    testWidgets('passages en ligne regroupés : un rechargement après 2 s',
        (t) async {
      var loads = 0;
      final sub = NearbyDriversService()
          .getDrivers(() {
            loads++;
            return null; // pas de position : aucune requête réseau
          }, interval: const Duration(minutes: 10))
          .listen((_) {});
      await t.pump();
      expect(loads, 1);

      for (var i = 0; i < 3; i++) {
        rt.debugEmit(RealtimeEvent('driver:availability_changed',
            {'driverId': 'opaque-$i', 'isAvailable': true}));
        await t.pump(const Duration(milliseconds: 600));
      }
      expect(loads, 1, reason: 'aucun rechargement avant 2 s de calme');

      await t.pump(NearbyDriversService.reloadDebounce);
      expect(loads, 2);

      // Passage hors ligne : marqueur retiré localement, sans requête.
      rt.debugEmit(const RealtimeEvent('driver:availability_changed',
          {'driverId': 'opaque-1', 'isAvailable': false}));
      await t.pump(const Duration(seconds: 3));
      expect(loads, 2);

      // Pas d'`await` : le Future d'annulation se termine hors de la zone
      // de temps simulé de testWidgets, qui resterait alors bloqué.
      unawaited(sub.cancel());
    });
  });
}
