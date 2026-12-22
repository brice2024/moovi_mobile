import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/theme/moovi_countries.dart';
import 'package:moovi/widgets/referral_page.dart';

/// Page « Parraine tes amis » : progression n/5, course gratuite selon son
/// statut, filleuls et saisie du code d'un parrain (`/api/users/me/referral`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> calls;
  late Map<String, dynamic> lastBody;

  http.Response success(Map<String, dynamic> data) => http.Response(
        jsonEncode({'success': true, 'data': data}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  Map<String, dynamic> summary({
    int done = 3,
    Map<String, dynamic>? freeRide,
    bool enabled = true,
    bool excluded = false,
    bool canApplyCode = false,
  }) =>
      {
        'referralCode': 'PAUL1234',
        'inviteLink': 'https://api.mooviride.com/i/PAUL1234',
        'shareMessage':
            'Rejoins-moi sur Moovi : https://api.mooviride.com/i/PAUL1234',
        'program': {
          'enabled': enabled,
          'goal': 5,
          'reward': 'free_ride',
          'excluded': excluded,
        },
        'stats': {
          'invitations': 9,
          'signups': 4,
          'firstRides': done,
          'inReview': 1,
          'rejected': 0,
        },
        'progress': {'done': done, 'goal': 5},
        'freeRide': freeRide,
        'canApplyCode': canApplyCode,
        'referrals': [
          {'firstName': 'Awa', 'status': 'validated'},
          {'firstName': 'Eve', 'status': 'in_review'},
          {'firstName': 'Tom', 'status': 'signed_up'},
        ],
      };

  void serve(Map<String, dynamic> data) {
    ApiClient.instance.httpClient = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');
      if (request.body.isNotEmpty) {
        lastBody = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      }
      return success(request.method == 'GET' ? data : {});
    });
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: ReferralPage()));
    await tester.pumpAndSettle();
  }

  setUp(() {
    calls = [];
    lastBody = {};
    ApiClient.instance.accessToken = 'jeton';
  });

  testWidgets('progression, compteurs et filleuls', (tester) async {
    serve(summary());
    await open(tester);

    expect(find.text('Parraine tes amis'), findsOneWidget);
    expect(find.text('Invite 5 amis et gagne 1 course gratuite !'),
        findsOneWidget);
    expect(
        find.text('3 / 5 amis ont fait leur première course'), findsOneWidget);
    expect(
        find.text('1 première course est en cours de vérification par Moovi.'),
        findsOneWidget);
    expect(find.text('Première course faite'), findsOneWidget);
    expect(
        find.text('Première course en cours de vérification'), findsOneWidget);
    expect(find.text('Inscrit · première course à faire'), findsOneWidget);
    expect(find.text('Partager sur WhatsApp'), findsOneWidget);
    // Pas encore de course gratuite ni de saisie de code.
    expect(find.textContaining('Course gratuite'), findsNothing);
    expect(find.text('Code de parrainage'), findsNothing);
  });

  testWidgets('course gratuite disponible, avec plafond', (tester) async {
    serve(summary(done: 5, freeRide: {
      'id': 'c1',
      'status': 'available',
      'currency': 'XAF',
      'maxAmount': 3000,
    }));
    await open(tester);

    expect(find.text('Course gratuite disponible'), findsOneWidget);
    expect(find.textContaining('automatiquement à votre prochaine course'),
        findsOneWidget);
    expect(find.textContaining(formatMoney(3000, currency: 'XAF')),
        findsOneWidget);
  });

  testWidgets('objectif atteint : validation par Moovi en attente',
      (tester) async {
    serve(summary(done: 5, freeRide: {'id': 'c1', 'status': 'pending'}));
    await open(tester);
    expect(find.text('Objectif atteint !'), findsOneWidget);
    expect(find.textContaining('en cours de validation par Moovi'),
        findsOneWidget);
  });

  testWidgets('parrain exclu : avertissement, ni code ni partage',
      (tester) async {
    serve(summary(excluded: true));
    await open(tester);
    expect(
        find.text('Votre compte ne participe plus au programme de parrainage.'),
        findsOneWidget);
    expect(find.text('Partager sur WhatsApp'), findsNothing);
    expect(find.text('PAUL1234'), findsNothing);
  });

  testWidgets('« Copier le lien » copie le lien seul', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    serve(summary());
    await open(tester);
    await tester.tap(find.text('Copier le lien'));
    await tester.pumpAndSettle();
    expect(copied, 'https://api.mooviride.com/i/PAUL1234');
  });

  testWidgets('course gratuite expirée sans date : phrase complète',
      (tester) async {
    serve(summary(done: 5, freeRide: {'id': 'c1', 'status': 'expired'}));
    await open(tester);
    expect(find.text('Elle n\'est plus valable.'), findsOneWidget);
  });

  testWidgets('campagne suspendue : pas de boutons de partage', (tester) async {
    serve(summary(enabled: false));
    await open(tester);
    expect(find.textContaining('Le parrainage est suspendu'), findsOneWidget);
    expect(find.text('Partager sur WhatsApp'), findsNothing);
  });

  testWidgets('saisie du code d\'un parrain', (tester) async {
    serve(summary(canApplyCode: true));
    await open(tester);
    await tester.enterText(find.byType(TextField), 'awa12345');
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /api/users/me/referral/apply'));
    expect(lastBody, {'code': 'awa12345'});
  });

  test('les notifications du parrainage ouvrent la page', () {
    expect(referralNotificationTypes,
        containsAll(['referral_goal_reached', 'free_ride_available']));
  });
}
