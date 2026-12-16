import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moovi/auth_wrapper.dart';
import 'package:moovi/authScreens/otp_verification.dart';
import 'package:moovi/authScreens/sign_or_login.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/services/auth.dart';
import 'package:moovi/services/session.dart';

/// Choix du parcours de connexion selon `GET /api/auth/config` : connexion
/// directe par numéro seul (`phoneLoginWithoutOtp` vrai, temporaire) ou code
/// SMS (faux, ou 404 d'une API antérieure) ; erreur réseau affichée sans
/// rien envoyer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const phone = '+212612345678';
  const networkMessage =
      'Connexion au serveur Moovi impossible. Vérifiez votre réseau.';

  http.Response json(int status, Map<String, dynamic> body) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  http.Response success(Map<String, dynamic> data) =>
      json(200, {'success': true, 'data': data});

  http.Response apiError(int status, String code, [String? message]) =>
      json(status, {
        'success': false,
        'error': {'code': code, 'message': message ?? 'Erreur $code'},
      });

  http.Response config(bool withoutOtp) =>
      success({'phoneLoginWithoutOtp': withoutOtp, 'otpLength': 6});

  /// Réponse de connexion (même forme que `/api/auth/otp/verify`).
  http.Response session({String firstName = 'Awa'}) => success({
        'accessToken': 'access-1',
        'refreshToken': 'refresh-1',
        'tokenType': 'Bearer',
        'isNewUser': true,
        'referralCode': 'AWA12345',
        'user': {
          'id': 'u1',
          'phoneNumber': phone,
          'firstName': firstName,
          'role': 'passenger',
        },
      });

  http.Response otpSent() => success({
        'phoneNumber': phone,
        'expiresInSeconds': 300,
        'resendCooldownSeconds': 30,
        'channel': 'sms',
      });

  // API simulée : une réponse par « MÉTHODE /chemin », 404 sinon (ancienne
  // API sans la route).
  late List<String> calls;
  late Map<String, Map<String, dynamic>> bodies;
  late Map<String, Map<String, String>> headers;

  void serve(Map<String, http.Response Function()> routes) {
    ApiClient.instance.httpClient = MockClient((request) async {
      final key = '${request.method} ${request.url.path}';
      calls.add(key);
      headers[key] = request.headers;
      if (request.body.isNotEmpty) {
        bodies[key] =
            Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      }
      final route = routes[key];
      return route == null ? apiError(404, 'NOT_FOUND') : route();
    });
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    calls = [];
    bodies = {};
    headers = {};
    final auth = AuthService.instance
      ..clearAuthConfig()
      ..clock = DateTime.now;
    auth.consumeFreshLogin();
    AppSession.instance.setUser(null);
    ApiClient.instance
      ..accessToken = null
      ..refreshToken = null;
  });

  group('AuthService', () {
    test('réglage vrai : connexion directe, requête sans authentification',
        () async {
      serve({'GET /api/auth/config': () => config(true)});
      ApiClient.instance.accessToken = 'ancien-jeton';
      expect(
          await AuthService.instance.resolveLoginFlow(), LoginFlow.withoutOtp);
      expect(headers['GET /api/auth/config']!['Authorization'], isNull);
    });

    test('réglage faux : code SMS', () async {
      serve({'GET /api/auth/config': () => config(false)});
      expect(await AuthService.instance.resolveLoginFlow(), LoginFlow.otp);
    });

    test('404 (API sans la route) : code SMS, rien gardé en mémoire',
        () async {
      serve({});
      expect(await AuthService.instance.resolveLoginFlow(), LoginFlow.otp);
      expect(await AuthService.instance.resolveLoginFlow(), LoginFlow.otp);
      expect(calls, ['GET /api/auth/config', 'GET /api/auth/config']);
    });

    test('erreur réseau ou serveur : relancée, pas de choix par défaut',
        () async {
      serve({
        'GET /api/auth/config': () =>
            throw http.ClientException('Connexion impossible'),
      });
      await expectLater(AuthService.instance.resolveLoginFlow(),
          throwsA(isA<http.ClientException>()));

      serve({'GET /api/auth/config': () => apiError(500, 'SERVER_ERROR')});
      await expectLater(
        AuthService.instance.resolveLoginFlow(),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)),
      );
    });

    test('réglages gardés en mémoire quelques minutes', () async {
      var now = DateTime(2026, 12, 16, 10);
      AuthService.instance.clock = () => now;
      serve({'GET /api/auth/config': () => config(true)});
      final auth = AuthService.instance;

      expect((await auth.fetchAuthConfig()).phoneLoginWithoutOtp, isTrue);
      now = now.add(const Duration(minutes: 4));
      expect((await auth.fetchAuthConfig()).otpLength, 6);
      expect(calls, hasLength(1));

      now = now.add(const Duration(minutes: 2));
      await auth.fetchAuthConfig();
      expect(calls, hasLength(2));

      auth.clearAuthConfig();
      await auth.fetchAuthConfig();
      expect(calls, hasLength(3));
    });

    test('phoneLogin : contrat de /phone-login, session ouverte', () async {
      serve({'POST /api/auth/phone-login': () => session()});
      final user = await AuthService.instance.phoneLogin(
        phone,
        firstName: ' Awa ',
        lastName: '',
        referralCode: 'ABC123',
        acceptTerms: true,
      );
      expect(bodies['POST /api/auth/phone-login'], {
        'phoneNumber': phone,
        'acceptTerms': true,
        'firstName': 'Awa',
        'referralCode': 'ABC123',
      });
      expect(headers['POST /api/auth/phone-login']!['Authorization'], isNull);
      expect(user.id, 'u1');
      expect(AuthService.instance.currentUser?.id, 'u1');
      expect(ApiClient.instance.accessToken, 'access-1');
      expect(ApiClient.instance.refreshToken, 'refresh-1');
      // Connexion fraîche : l'AuthWrapper affichera « Numéro vérifié ».
      expect(AuthService.instance.consumeFreshLogin(), isTrue);
    });

    test('phoneLogin : compte sans nom complété comme après le code SMS',
        () async {
      serve({
        'POST /api/auth/phone-login': () => session(firstName: ''),
        'PATCH /api/users/me': () => success({
              'user': {'id': 'u1', 'phoneNumber': phone, 'firstName': 'Awa'},
            }),
      });
      final user =
          await AuthService.instance.phoneLogin(phone, firstName: 'Awa');
      expect(calls, ['POST /api/auth/phone-login', 'PATCH /api/users/me']);
      expect(bodies['PATCH /api/users/me'], {'firstName': 'Awa'});
      expect(headers['PATCH /api/users/me']!['Authorization'],
          'Bearer access-1');
      expect(user.firstName, 'Awa');
    });
  });

  group('écran de connexion', () {
    Future<void> pumpScreen(WidgetTester t,
        {Widget home = const Signorlogin()}) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: home));
      await t.pumpAndSettle();
    }

    /// Laisse passer les requêtes simulées (sans attendre la fin du compte à
    /// rebours de l'écran du code).
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> fillAndContinue(WidgetTester t,
        {String button = 'Continuer'}) async {
      await t.enterText(find.byType(TextField).last, '612345678');
      await t.tap(find.byType(Checkbox));
      await t.pump();
      await t.tap(find.text(button));
      await settle(t);
    }

    /// Ferme l'écran du code (et son compte à rebours).
    Future<void> closeScreens(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump();
    }

    testWidgets('réglage vrai : connexion directe, sans code SMS', (t) async {
      serve({
        'GET /api/auth/config': () => config(true),
        'POST /api/auth/phone-login': () => session(),
      });
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, ['GET /api/auth/config', 'POST /api/auth/phone-login']);
      expect(bodies['POST /api/auth/phone-login'],
          {'phoneNumber': phone, 'acceptTerms': true});
      expect(find.byType(Otpverification), findsNothing);
      expect(AuthService.instance.currentUser?.id, 'u1');
    });

    testWidgets('réglage faux : code SMS et écran du code', (t) async {
      serve({
        'GET /api/auth/config': () => config(false),
        'POST /api/auth/otp/send': () => otpSent(),
      });
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, ['GET /api/auth/config', 'POST /api/auth/otp/send']);
      expect(bodies['POST /api/auth/otp/send'], {'phoneNumber': phone});
      expect(find.byType(Otpverification), findsOneWidget);
      expect(AuthService.instance.currentUser, isNull);
      await closeScreens(t);
    });

    testWidgets('404 (API sans la route) : code SMS', (t) async {
      serve({'POST /api/auth/otp/send': () => otpSent()});
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, ['GET /api/auth/config', 'POST /api/auth/otp/send']);
      expect(find.byType(Otpverification), findsOneWidget);
      await closeScreens(t);
    });

    testWidgets('erreur réseau : message affiché, rien envoyé', (t) async {
      serve({
        'GET /api/auth/config': () =>
            throw http.ClientException('Connexion impossible'),
      });
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, ['GET /api/auth/config']);
      expect(find.text(networkMessage), findsOneWidget);
      expect(find.byType(Otpverification), findsNothing);
      expect(AuthService.instance.currentUser, isNull);
    });

    testWidgets(
        'inscription sans code : nom et parrainage envoyés, code refusé '
        'affiché sous son champ', (t) async {
      serve({
        'GET /api/auth/config': () => config(true),
        'POST /api/auth/phone-login': () => apiError(
            422, 'INVALID_REFERRAL_CODE', 'Code de parrainage invalide.'),
      });
      await pumpScreen(t);
      await t.tap(find.textContaining('Créer un compte'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), 'Awa');
      await t.enterText(fields.at(1), 'Mba');
      await t.enterText(fields.at(2), 'bad123');
      await fillAndContinue(t, button: 'Créer mon compte');

      expect(bodies['POST /api/auth/phone-login'], {
        'phoneNumber': phone,
        'acceptTerms': true,
        'firstName': 'Awa',
        'lastName': 'Mba',
        'referralCode': 'BAD123',
      });
      expect(calls, isNot(contains('POST /api/auth/otp/send')));
      expect(find.text('Code de parrainage invalide.'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(t.widget<TextField>(fields.at(2)).focusNode!.hasFocus, isTrue);
      expect(AuthService.instance.currentUser, isNull);
    });

    testWidgets('connexion sans code désactivée entre-temps : code SMS',
        (t) async {
      serve({
        'GET /api/auth/config': () => config(true),
        'POST /api/auth/phone-login': () =>
            apiError(403, 'PHONE_LOGIN_DISABLED'),
        'POST /api/auth/otp/send': () => otpSent(),
      });
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, [
        'GET /api/auth/config',
        'POST /api/auth/phone-login',
        'POST /api/auth/otp/send',
      ]);
      expect(find.byType(Otpverification), findsOneWidget);
      await closeScreens(t);
    });

    testWidgets('AuthWrapper : « Numéro de téléphone vérifié » après la '
        'connexion directe', (t) async {
      serve({
        'GET /api/auth/config': () => config(true),
        'POST /api/auth/phone-login': () => session(),
      });
      await pumpScreen(t, home: const AuthWrapper());
      expect(find.byType(Signorlogin), findsOneWidget);
      await fillAndContinue(t);

      expect(find.text('Numéro de téléphone vérifié'), findsOneWidget);
      expect(find.byType(Signorlogin), findsNothing);
      await closeScreens(t);
    });
  });
}
