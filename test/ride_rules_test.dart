import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/driversScreens/test/ride_offer.dart';
import 'package:moovi/functions.dart';
import 'package:moovi/services/driver_service.dart';
import 'package:moovi/services/pawapay_service.dart';
import 'package:moovi/services/realtime_service.dart';
import 'package:moovi/services/ride_payment_service.dart';
import 'package:moovi/theme/moovi_countries.dart';
import 'package:moovi/userScreens/data_service.dart';

/// Règles pures : attribution d'une course, messages d'annulation, bornes de
/// prix, table des pays, statuts de paiement et carte des chauffeurs.
void main() {
  group('attribution de la course (C3)', () {
    // Détail minimal renvoyé aux autres candidats une fois la course prise.
    const minimal = {'id': 'r1', 'status': 'accepted', 'assignedToYou': false};

    test('détail minimal : attribuée à un autre, sans autre champ', () {
      expect(rideAssignedToMe(minimal, 'd1'), isFalse);
      expect(rideAssignedToOther(minimal, 'd1'), isTrue);
      expect(candidateRideOutcome(minimal, 'd1'),
          CandidateRideOutcome.assignedToOther);
      // Aucun plantage sur les champs absents.
      final offer = RideOffer.fromApi(minimal);
      expect(offer.id, 'r1');
      expect(offer.clientPhone, isNull);
    });

    test('assignedToYou ou driverId identique : attribuée à moi', () {
      expect(
          candidateRideOutcome(
              {'status': 'accepted', 'assignedToYou': true}, 'd1'),
          CandidateRideOutcome.assignedToMe);
      expect(
          candidateRideOutcome({'status': 'accepted', 'driverId': 'd1'}, 'd1'),
          CandidateRideOutcome.assignedToMe);
      expect(
          candidateRideOutcome({'status': 'accepted', 'driverId': 'd2'}, 'd1'),
          CandidateRideOutcome.assignedToOther);
    });

    test('recherche, annulation, expiration', () {
      expect(candidateRideOutcome({'status': 'searching'}, 'd1'),
          CandidateRideOutcome.open);
      expect(
          candidateRideOutcome(
              {'status': 'cancelled', 'assignedToYou': false}, 'd1'),
          CandidateRideOutcome.cancelled);
      expect(candidateRideOutcome({'status': 'expired'}, 'd1'),
          CandidateRideOutcome.expired);
      expect(rideAssignedToOther({'status': 'cancelled', 'assignedToYou': false}, 'd1'),
          isFalse);
      expect(rideAssignedToOther({'status': 'searching'}, 'd1'), isFalse);
    });

    test('course active du chauffeur (reprise, notification)', () {
      expect(isDriverActiveRide({'status': 'in_progress', 'driverId': 'd1'}, 'd1'),
          isTrue);
      expect(
          isDriverActiveRide(
              {'status': 'completed', 'driverId': 'd1', 'isPaid': false}, 'd1'),
          isTrue);
      expect(
          isDriverActiveRide(
              {'status': 'completed', 'driverId': 'd1', 'isPaid': true}, 'd1'),
          isFalse);
      expect(isDriverActiveRide({'status': 'cancelled', 'driverId': 'd1'}, 'd1'),
          isFalse);
      expect(isDriverActiveRide(minimal, 'd1'), isFalse);
    });
  });

  group('message d\'annulation selon cancelledBy', () {
    test('passager, équipe Moovi, système, inconnu', () {
      expect(rideCancelledMessage({'cancelledBy': 'passenger'}),
          'La course a été annulée par le passager.');
      expect(rideCancelledMessage({'cancelledBy': 'admin'}),
          'La course a été annulée par l\'équipe Moovi.');
      expect(rideCancelledMessage({'cancelledBy': 'system'}),
          'La course a été annulée automatiquement.');
      expect(
          rideCancelledMessage({
            'cancelledBy': 'system',
            'cancelReason': 'Course restée sans chauffeur.',
          }),
          'La course a été annulée automatiquement : '
          'Course restée sans chauffeur.');
      expect(rideCancelledMessage(const {}), 'La course a été annulée.');
    });
  });

  group('bornes de prix de l\'API', () {
    test('pourcentage calculé à partir des montants', () {
      expect(boundPercentLabel(3250, 2500), '130 %');
      expect(boundPercentLabel(1750, 2500), '70 %');
      // Arrondi au pas (dirham) : la vraie part est affichée.
      expect(boundPercentLabel(18, 25), '72 %');
      // Borne confondue avec l'estimation, ou montant absent : pas de %.
      expect(boundPercentLabel(2500, 2500), isNull);
      expect(boundPercentLabel(null, 2500), isNull);
      expect(boundPercentLabel(3250, null), isNull);
      expect(boundPercentLabel(3250, 0), isNull);
    });

    test('plafond client : maxPrice de l\'API, facteur local en repli', () {
      final fromApi = RidePriceEstimate.fromJson(
          {'rideType': 'voiture', 'estimate': 2500, 'min': 1750, 'maxPrice': 50000})!;
      expect(fromApi.min, 1750);
      expect(fromApi.max, 50000);
      final fallback =
          RidePriceEstimate.fromJson({'rideType': 'moto', 'estimate': 1000})!;
      expect(fallback.max, 1000 * kMaxPriceFactor);
      expect(fallback.min, (1000 * kMinPriceRatio).ceil());
    });

    test('maximum chauffeur : driverMaxPrice de l\'API d\'abord', () {
      final offer = RideOffer.fromApi(const {
        'id': 'r1',
        'price': 2500,
        'estimatedPrice': 2500,
        'driverMaxPrice': 3000,
      });
      expect(offer.maxOfferPrice, 3000);
      final noBound = RideOffer.fromApi(
          const {'id': 'r1', 'price': 2500, 'estimatedPrice': 2500});
      expect(noBound.maxOfferPrice, (2500 * RideOffer.maxOfferRatio).floor());
    });
  });

  group('pays et monnaies', () {
    test('pas de négociation selon la monnaie de la course', () {
      expect(priceStepsFor('MAD'), kMaroc.priceSteps);
      expect(priceStepsFor('XAF'), kGabon.priceSteps);
      expect(priceStepsFor('XOF'), kTogo.priceSteps);
      expect(countryForCurrency('mad'), kMaroc);
      expect(countryForCurrency('EUR'), isNull);
    });

    test('formatMoney : séparateur de milliers et libellé', () {
      // Séparateur de milliers : espace fine insécable (U+202F).
      expect(formatMoney(1000, currency: 'XAF'), '1 000 FCFA');
      expect(formatMoney(12500, currency: 'XOF'), '12 500 FCFA');
      expect(formatMoney(45, currency: 'MAD'), '45 MAD');
    });

    test('PawaPay : indicatif et devise des pays Moovi depuis la table', () {
      for (final moovi in kMooviCountries) {
        final pawapay = kPawaPayCountries
            .where((c) => c.code == moovi.iso3)
            .toList();
        if (!moovi.mobileMoney) {
          // Maroc : pas de Mobile Money, absent de PawaPay.
          expect(pawapay, isEmpty, reason: moovi.name);
          continue;
        }
        expect(pawapay, hasLength(1), reason: moovi.name);
        expect(pawapay.single.moovi, moovi);
        expect(pawapay.single.dialCode, moovi.dialCode);
        expect(pawapay.single.currency, moovi.currency);
        expect(pawapay.single.name, moovi.name);
        expect(pawapay.single.operators, isNotEmpty);
      }
    });

    test('PawaPay : filtrer les opérateurs garde le pays Moovi', () {
      final togo = kPawaPayCountries.firstWhere((c) => c.code == 'TGO');
      final filtered = togo.withOperators([togo.operators.first]);
      expect(filtered.moovi, kTogo);
      expect(filtered.dialCode, '+228');
      expect(filtered.operators, hasLength(1));
      // Pays hors Moovi : champs conservés.
      final ghana = kPawaPayCountries.firstWhere((c) => c.code == 'GHA');
      final ghanaFiltered = ghana.withOperators(ghana.operators);
      expect(ghanaFiltered.moovi, isNull);
      expect(ghanaFiltered.currency, ghana.currency);
    });
  });

  group('paiement Mobile Money', () {
    test('REFUNDED est un statut définitif', () {
      const refunded = RidePaymentStatus(status: 'REFUNDED');
      expect(refunded.isRefunded, isTrue);
      expect(refunded.isFinal, isTrue);
      expect(refunded.isFailed, isFalse);
      expect(const RidePaymentStatus(status: 'SUBMITTED').isFinal, isFalse);
      expect(const RidePaymentStatus(status: 'duplicate').isFinal, isTrue);
    });
  });

  group('courses disponibles (C7)', () {
    test('liste vide avec locationRequired et message de l\'API', () {
      final rides = AvailableRides.fromApi(const {
        'rides': [],
        'locationRequired': true,
        'message': 'Activez votre localisation.',
      });
      expect(rides, isEmpty);
      expect(rides.locationRequired, isTrue);
      expect(rides.message, 'Activez votre localisation.');
    });

    test('se comporte comme une liste de courses', () {
      final rides = AvailableRides.fromApi(const {
        'rides': [
          {'id': 'a'},
          {'id': 'b'},
        ],
      });
      expect(rides.locationRequired, isFalse);
      expect(rides.map((r) => r['id']), ['a', 'b']);
      expect(rides.any((r) => r['id'] == 'b'), isTrue);
    });
  });

  group('carte passager : driverId opaque = clé de marqueur (C1)', () {
    final drivers = [
      {'id': 'opaque-1', 'latitude': 0.39, 'longitude': 9.45},
      {'id': 'opaque-2', 'latitude': 0.40, 'longitude': 9.46},
    ];

    test('déplacement appliqué au marqueur de même clé', () {
      final next = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:location_updated',
            {'driverId': 'opaque-2', 'latitude': 0.41, 'longitude': 9.47}),
        drivers,
      )!;
      expect(next[1]['latitude'], 0.41);
      expect(next[0], drivers[0]);
    });

    test('chauffeur inconnu : liste inchangée, pas de rechargement', () {
      final next = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:location_updated',
            {'driverId': 'autre', 'latitude': 1, 'longitude': 1}),
        drivers,
      );
      expect(next, same(drivers));
    });

    test('hors ligne : marqueur retiré ; en ligne : rechargement', () {
      final offline = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:availability_changed',
            {'driverId': 'opaque-1', 'isAvailable': false}),
        drivers,
      )!;
      expect(offline.map((d) => d['id']), ['opaque-2']);
      final online = NearbyDriversService.applyDriverEvent(
        const RealtimeEvent('driver:availability_changed',
            {'driverId': 'opaque-3', 'isAvailable': true}),
        drivers,
      );
      expect(online, isNull);
    });
  });
}
