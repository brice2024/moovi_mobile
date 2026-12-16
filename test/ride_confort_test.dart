// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/driversScreens/choose_vehicle_page.dart';
import 'package:moovi/driversScreens/test/driver_theme.dart' show VehicleTypeChip;
import 'package:moovi/driversScreens/test/ride_offer.dart';
import 'package:moovi/functions.dart';
import 'package:moovi/services/realtime_service.dart';
import 'package:moovi/theme/moovi_countries.dart';
import 'package:moovi/userScreens/data_service.dart';
import 'package:moovi/userScreens/ride/ride_style.dart' show formatAmount;
import 'package:moovi/userScreens/ride/vehicle_markers.dart';
import 'package:moovi/userScreens/widgets/ride_sheet_colors.dart';

/// Prix de l'API au Gabon pour 5 km (`priceEstimates` /
/// `options`), dans l'ordre voiture, confort, moto.
const _voiture = {
  'rideType': 'voiture',
  'estimate': 2500,
  'min': 1750,
  'driverMax': 3250,
  'maxPrice': 50000,
  'step': 50,
  'currency': 'XAF',
};
const _confort = {
  'rideType': 'confort',
  'estimate': 3000,
  'suggested': 3000,
  'recommendedPrice': 3000,
  'min': 2100,
  'driverMax': 3900,
  'minPrice': 750,
  'maxPrice': 50000,
  'step': 50,
  'currency': 'XAF',
  'country': 'GAB',
};
const _moto = {
  'rideType': 'moto',
  'estimate': 1300,
  'min': 910,
  'maxPrice': 50000,
  'step': 50,
  'currency': 'XAF',
};

Map<String, RidePriceEstimate> _prices(List<Map<String, dynamic>> options) => {
      for (final json in options)
        json['rideType'] as String: RidePriceEstimate.fromJson(json)!,
    };

/// Catégorie Confort : conversions vers et depuis l'API, libellés, feuille
/// de choix de la catégorie.
void main() {
  group('conversion de la catégorie', () {
    test('valeurs de l\'API dans l\'ordre voiture, confort, moto', () {
      expect(kRideTypes, ['voiture', 'confort', 'moto']);
      expect(RideType.values.map((t) => t.apiValue), kRideTypes);
    });

    test('confort lu depuis l\'API, casse et espaces ignorés', () {
      expect(RideType.tryParse('confort'), RideType.confort);
      expect(RideType.tryParse(' Confort '), RideType.confort);
      expect(RideType.tryParse('CONFORT'), RideType.confort);
      expect(RideType.fromApi('confort'), RideType.confort);
      expect(RideType.confort.apiValue, 'confort');
      expect(RideType.fromApi(RideType.confort.apiValue), RideType.confort);
    });

    test('valeur inconnue : null, ou voiture par défaut', () {
      expect(RideType.tryParse('premium'), isNull);
      expect(RideType.tryParse(null), isNull);
      expect(RideType.fromApi('premium'), RideType.voiture);
      expect(RideType.fromApi(null), RideType.voiture);
    });

    test('un véhicule Confort assure aussi les courses Voiture', () {
      expect(RideType.confort.servedRideTypes,
          [RideType.confort, RideType.voiture]);
      expect(RideType.voiture.servedRideTypes, [RideType.voiture]);
      expect(RideType.moto.servedRideTypes, [RideType.moto]);
    });

    test('type de véhicule du chauffeur (inscription)', () {
      expect(VehicleType.fromApi('confort'), VehicleType.confort);
      expect(VehicleType.confort.apiValue, 'confort');
      expect(VehicleType.car.apiValue, 'voiture');
      expect(VehicleType.moto.apiValue, 'moto');
      expect(VehicleType.fromApi('voiture'), VehicleType.car);
      expect(VehicleType.fromApi('inconnu'), isNull);
    });

    test('prix Confort de l\'API', () {
      final estimate = RidePriceEstimate.fromJson(_confort)!;
      expect(estimate.rideType, 'confort');
      expect(estimate.estimate, 3000);
      expect(estimate.min, 2100);
      expect(estimate.driverMax, 3900);
      expect(estimate.max, 50000);
      expect(estimate.step, 50);
      expect(estimate.currency, 'XAF');
    });

    test('course Confort vue par le chauffeur', () {
      final offer = RideOffer.fromApi(const {
        'id': 'r1',
        'rideType': 'confort',
        'price': 3000,
        'estimatedPrice': 3000,
        'driverMaxPrice': 3900,
      });
      expect(offer.type, RideType.confort);
      expect(offer.rideTypeName, 'confort');
      expect(offer.isConfort, isTrue);
      expect(offer.isMoto, isFalse);
      expect(offer.maxOfferPrice, 3900);
      expect(RideOffer.fromApi(const {'id': 'r2', 'rideType': 'moto'}).type,
          RideType.moto);
      expect(RideOffer.fromApi(const {'id': 'r3'}).type, RideType.voiture);
    });
  });

  group('carte : Confort utilise la voiture', () {
    test('silhouette et catégorie du chauffeur', () {
      const confortDriver = {'id': 'd1', 'vehicleType': 'confort'};
      expect(vehicleKindFromData(confortDriver), VehicleKind.voiture);
      expect(rideTypeFromData(confortDriver), RideType.confort);
      expect(vehicleKindForRideType('confort'), VehicleKind.voiture);
      expect(vehicleKindForRideType('moto'), VehicleKind.moto);
      expect(rideTypeFromData(const {'vehicleType': 'moto'}), RideType.moto);
      expect(rideTypeFromData(const {'id': 'd2'}), RideType.voiture);
    });

    test('position en temps réel : vehicleType de l\'événement conservé', () {
      const drivers = [
        {'id': 'opaque-1', 'vehicleType': 'voiture', 'latitude': 0.4},
      ];
      final next = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:location_updated', {
          'driverId': 'opaque-1',
          'latitude': 0.41,
          'longitude': 9.47,
          'vehicleType': 'confort',
        }),
        drivers,
      )!;
      expect(next.single['vehicleType'], 'confort');
      final unchanged = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:location_updated',
            {'driverId': 'opaque-1', 'latitude': 0.42, 'longitude': 9.48}),
        drivers,
      )!;
      expect(unchanged.single['vehicleType'], 'voiture');
    });
  });

  group('libellés', () {
    test('libellé de la catégorie', () {
      expect(RideType.confort.label, 'Confort');
      expect(rideTypeLabel('confort'), 'Confort');
      expect(rideTypeLabel('voiture'), 'Voiture');
      expect(rideTypeLabel('moto'), 'Moto');
    });

    test('notification de nouvelle course', () {
      expect(newRideTitle('confort'), 'Nouvelle course Confort');
      expect(newRideTitle('voiture'), 'Nouvelle course');
      expect(newRideTitle(null), 'Nouvelle course');
    });

    testWidgets('puce de catégorie des offres chauffeur', (t) async {
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(body: VehicleTypeChip(type: RideType.confort))));
      expect(find.text('CONFORT'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    });
  });

  group('inscription et changement de véhicule', () {
    testWidgets('choix du véhicule chauffeur : Confort entre Voiture et Moto',
        (t) async {
      await t.pumpWidget(const MaterialApp(home: ChooseVehiclePage()));
      expect(find.text('Confort'), findsOneWidget);
      expect(find.text("Véhicule haut de gamme, plus d'espace"),
          findsOneWidget);
      final y = {
        for (final label in ['Voiture', 'Confort', 'Moto'])
          label: t.getTopLeft(find.text(label)).dy,
      };
      expect(y['Voiture']! < y['Confort']!, isTrue);
      expect(y['Confort']! < y['Moto']!, isTrue);
      await t.tap(find.text('Confort'));
      await t.pump();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('changement de véhicule : véhicule actuel présélectionné',
        (t) async {
      await t.pumpWidget(const MaterialApp(
          home: ChooseVehiclePage(initial: VehicleType.confort)));
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });
  });

  group('feuille de choix de la catégorie', () {
    test('Confort seulement si l\'API en donne le prix', () {
      List<String> ids(Map<String, RidePriceEstimate> prices) =>
          visibleRideOptions(prices).map((o) => o.id).toList();
      expect(ids(_prices([_voiture, _confort, _moto])),
          ['voiture', 'confort', 'moto']);
      // Ancienne API : pas d'option confort.
      expect(ids(_prices([_voiture, _moto])), ['voiture', 'moto']);
      // Prix pas encore connus : la place de Confort est gardée.
      expect(ids(const {}), ['voiture', 'confort', 'moto']);
    });

    Widget sheet(Map<String, RidePriceEstimate> prices) => MaterialApp(
          home: Scaffold(
            body: RideSelectionSheet(
              departureLat: 0.39,
              departureLng: 9.45,
              destinationLat: 0.42,
              destinationLng: 9.47,
              priceEstimates: prices,
              onMessage: (_) {},
              onConfirm: (_, __, ___) {},
            ),
          ),
        );

    testWidgets('option Confort entre Voiture et Moto, avec le prix de l\'API',
        (t) async {
      await t.pumpWidget(sheet(_prices([_voiture, _confort, _moto])));
      expect(find.text('Confort'), findsOneWidget);
      expect(find.text('Véhicule haut de gamme'), findsOneWidget);
      // Montant formaté comme dans l'application (« 3 000 FCFA »).
      expect(find.text(formatMoney(3000, currency: 'XAF')), findsOneWidget);
      final y = {
        for (final label in ['Voiture', 'Confort', 'Moto'])
          label: t.getTopLeft(find.text(label)).dy,
      };
      expect(y['Voiture']! < y['Confort']!, isTrue);
      expect(y['Confort']! < y['Moto']!, isTrue);

      // Choisir Confort : le sélecteur reprend l'estimation Confort.
      await t.tap(find.text('Confort'));
      await t.pump();
      expect(find.text(formatAmount(3000)), findsOneWidget);
    });

    testWidgets('ancienne API sans Confort : option absente', (t) async {
      await t.pumpWidget(sheet(_prices([_voiture, _moto])));
      expect(find.text('Voiture'), findsOneWidget);
      expect(find.text('Moto'), findsOneWidget);
      expect(find.text('Confort'), findsNothing);
    });

    testWidgets('Confort choisi puis absent des nouveaux prix : retour à '
        'Voiture', (t) async {
      await t.pumpWidget(sheet(_prices([_voiture, _confort, _moto])));
      await t.tap(find.text('Confort'));
      await t.pump();
      expect(find.text(formatAmount(3000)), findsOneWidget);

      await t.pumpWidget(sheet(_prices([_voiture, _moto])));
      await t.pump();
      expect(find.text('Confort'), findsNothing);
      // Prix conseillé Voiture dans le sélecteur.
      expect(find.text(formatAmount(2500)), findsOneWidget);
    });
  });
}
