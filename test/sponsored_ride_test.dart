import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moovi/driversScreens/test/offers_page.dart' show OfferCard;
import 'package:moovi/driversScreens/test/ride_offer.dart';
import 'package:moovi/functions.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/userScreens/ride/ride_completed_page.dart';
import 'package:moovi/userScreens/ride/ride_style.dart' show formatAmount;
import 'package:moovi/userScreens/widgets/ride_sheet_colors.dart';

/// Moovi Free Ride : code sponsorisé saisi à la commande (course à 0, prix
/// au plus le plafond), badge côté chauffeur, confirmation du passager.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> calls;
  late Map<String, Map<String, dynamic>> bodies;

  http.Response json(Object body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  void serve(http.Response Function(http.Request request) handler) {
    ApiClient.instance.httpClient = MockClient((request) async {
      final call = '${request.method} ${request.url.path}';
      calls.add(call);
      if (request.body.isNotEmpty) {
        bodies[call] =
            Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      }
      return handler(request);
    });
  }

  setUp(() {
    calls = [];
    bodies = {};
    ApiClient.instance.accessToken = 'jeton';
  });

  const voiture = {
    'rideType': 'voiture',
    'estimate': 2500,
    'min': 1750,
    'driverMax': 3250,
    'maxPrice': 50000,
    'step': 50,
    'currency': 'XAF',
  };

  Widget sheet(List<String> messages) => MaterialApp(
        home: Scaffold(
          body: RideSelectionSheet(
            departureLat: 0.39,
            departureLng: 9.45,
            destinationLat: 0.42,
            destinationLng: 9.47,
            priceEstimates: {'voiture': RidePriceEstimate.fromJson(voiture)!},
            onMessage: messages.add,
            onConfirm: (_, __, ___) {},
          ),
        ),
      );

  Future<void> typeCode(WidgetTester t, String code) async {
    await t.tap(find.text('J\'ai un code promo'));
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('promo-code-field')), code);
    await t.tap(find.text('Appliquer'));
    await t.pumpAndSettle();
  }

  testWidgets('code sponsorisé : course offerte, prix ramené au plafond',
      (t) async {
    t.view.physicalSize = const Size(1200, 3000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    serve((request) {
      if (request.url.path == '/api/rides/promo-code/check') {
        return json({
          'success': true,
          'data': {
            'code': 'FREE10',
            'kind': 'sponsored',
            'sponsored': true,
            'maxAmount': 2000,
            'currency': 'XAF',
          },
        });
      }
      return json({
        'success': true,
        'data': {'id': 'r1'},
      }, 201);
    });
    final messages = <String>[];
    await t.pumpWidget(sheet(messages));
    expect(find.text(formatAmount(2500)), findsOneWidget);

    await typeCode(t, 'free10');
    expect(bodies['POST /api/rides/promo-code/check']?['promoCode'], 'FREE10');
    expect(find.text('Course sponsorisée par Moovi'), findsOneWidget);
    expect(find.textContaining('Vous ne payez rien'), findsOneWidget);
    // Prix demandé ramené au plafond du code.
    expect(find.text(formatAmount(2000)), findsOneWidget);
    // Prix conseillé (2 500) au-dessus du plafond : pas de « Rétablir ».
    expect(find.textContaining('Prix conseillé'), findsNothing);

    await t.tap(find.text('TROUVER UN CHAUFFEUR'));
    await t.pumpAndSettle();
    expect(bodies['POST /api/rides']?['promoCode'], 'FREE10');
    expect(bodies['POST /api/rides']?['price'], 2000);
    expect(messages, isEmpty);

    // Retirer le code : commande normale, au prix conseillé (le prix
    // n'avait été baissé qu'à cause du plafond).
    await t.tap(find.text('Retirer'));
    await t.pump();
    expect(find.text('Course sponsorisée par Moovi'), findsNothing);
    expect(find.text(formatAmount(2500)), findsOneWidget);
  });

  testWidgets('code refusé : message sous le champ', (t) async {
    t.view.physicalSize = const Size(1200, 3000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    serve((_) => json({
          'success': false,
          'error': {
            'code': 'PROMO_LIMIT_REACHED',
            'message': 'Ce code promo a atteint sa limite.',
          },
        }, 422));
    await t.pumpWidget(sheet([]));
    await typeCode(t, 'FULL');
    expect(find.text('Ce code promo a atteint sa limite.'), findsOneWidget);
    expect(find.text('Course sponsorisée par Moovi'), findsNothing);
  });

  test('carte chauffeur : indicateur sponsorisé lu depuis l\'API', () {
    final offer = RideOffer.fromApi(const {
      'id': 'r1',
      'rideType': 'voiture',
      'price': 2000,
      'sponsored': true,
    });
    expect(offer.sponsored, isTrue);
    expect(RideOffer.fromApi(const {'id': 'r2', 'price': 2000}).sponsored,
        isFalse);
  });

  testWidgets('carte chauffeur : « Course sponsorisée par Moovi »', (t) async {
    final offer = RideOffer.fromApi(const {
      'id': 'r1',
      'rideType': 'voiture',
      'price': 2000,
      'currency': 'XAF',
      'sponsored': true,
    });
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: OfferCard(offer: offer)))));
    expect(find.text('COURSE SPONSORISÉE PAR MOOVI'), findsOneWidget);
  });

  testWidgets('fin de course sponsorisée : le passager confirme', (t) async {
    t.view.physicalSize = const Size(1200, 3000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    const ride = {
      'id': 'r1',
      'status': 'completed',
      'currency': 'XAF',
      'amountDue': 0,
      'isPaid': true,
      'paymentMethod': 'sponsored',
      'sponsored': true,
      'sponsoredConfirmed': false,
    };
    serve((request) {
      if (request.url.path == '/api/rides/r1/sponsored/confirm') {
        return json({
          'success': true,
          'data': {
            'ride': {...ride, 'sponsoredConfirmed': true},
          },
        });
      }
      return json({
        'success': true,
        'data': {'countries': <dynamic>[]},
      });
    });
    final updates = ValueNotifier<Map<String, dynamic>>(ride);
    await t.pumpWidget(MaterialApp(
      home: RideCompletedPage(
        rideId: 'r1',
        amount: 0,
        from: 'Gare routière',
        to: 'Aéroport',
        currency: 'XAF',
        rideUpdates: updates,
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('Course sponsorisée par Moovi'), findsOneWidget);
    // Ni espèces ni Mobile Money à proposer.
    expect(find.text('Paiement en cash'), findsNothing);
    expect(find.text('Mobile Money'), findsNothing);

    await t.tap(find.byKey(const ValueKey('confirm-sponsored-ride')));
    await t.pumpAndSettle();
    expect(calls, contains('POST /api/rides/r1/sponsored/confirm'));
    expect(find.text('Merci, course confirmée. Vous n\'avez rien à payer.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-sponsored-ride')), findsNothing);
  });

  test('PromoCodeInfo : réduction fixe', () {
    final info = PromoCodeInfo.fromApi(const {
      'code': 'MOINS500',
      'sponsored': false,
      'discountAmount': 500,
      'currency': 'XAF',
    });
    expect(info.sponsored, isFalse);
    expect(info.discountAmount, 500);
    expect(info.maxAmount, isNull);
  });

  test('checkPromoCode : code absent de la réponse, on garde le code saisi',
      () async {
    serve((_) => json({
          'success': true,
          'data': {'sponsored': true, 'maxAmount': 2000, 'currency': 'XAF'},
        }));
    final info = await checkPromoCode(' free10 ');
    expect(info.code, 'FREE10');
    expect(info.sponsored, isTrue);
  });
}
