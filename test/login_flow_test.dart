import 'dart:async';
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
import 'package:moovi/services/install_referrer.dart';
import 'package:moovi/services/session.dart';
import 'package:moovi/theme/moovi_countries.dart';

/// Connexion et inscription par code SMS, toujours exigé : « Continuer »
/// envoie le code (`POST /api/auth/otp/send`) puis ouvre l'écran du code,
/// dont la vérification (`POST /api/auth/otp/verify`) ouvre la session. La
/// connexion par numéro seul (test fermé Play Store) a été retirée : plus
/// aucun appel à `/api/auth/config` ni à `/api/auth/phone-login`.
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

  /// Réponse de `/api/auth/otp/verify` : jetons et utilisateur.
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

  http.Response otpSent(
          {String channel = 'sms', List<String> channels = const ['sms']}) =>
      success({
        'phoneNumber': phone,
        'expiresInSeconds': 300,
        'resendCooldownSeconds': 30,
        'channel': channel,
        'channels': channels,
      });

  // API simulée : une réponse par « MÉTHODE /chemin », 404 sinon.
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
    AuthService.instance
      ..consumeFreshLogin()
      ..otpChannel = 'sms'
      ..otpChannels = const ['sms'];
    AppSession.instance.setUser(null);
    // Numéros de test marocains : pays deviné à l'écran de connexion.
    Signorlogin.detectCountry = () async => kMaroc;
    // Installation sans lien d'invitation (sauf mention contraire).
    InstallReferrer.instance
      ..readReferrer = (() async => null)
      ..reset();
    ApiClient.instance
      ..accessToken = null
      ..refreshToken = null;
  });

  group('AuthService', () {
    test('sendOTP : renvoi du code au plus toutes les 60 s', () async {
      final auth = AuthService.instance;
      var cooldown = 30;
      serve({
        'POST /api/auth/otp/send': () => success({
              'phoneNumber': phone,
              'expiresInSeconds': 300,
              'resendCooldownSeconds': cooldown,
            }),
      });

      // Délai plus court venant d'une ancienne API : relevé à 60 s.
      await auth.sendOTP(phone);
      expect(auth.resendCooldownSeconds, 60);

      // Délai plus long fixé par le serveur : respecté.
      cooldown = 120;
      await auth.sendOTP(phone);
      expect(auth.resendCooldownSeconds, 120);

      // Champ absent : 60 s.
      serve({
        'POST /api/auth/otp/send': () => success({'phoneNumber': phone})
      });
      await auth.sendOTP(phone);
      expect(auth.resendCooldownSeconds, 60);
    });

    test('verifyOTPOrThrow : contrat de /otp/verify, session ouverte',
        () async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => session(),
      });
      final auth = AuthService.instance;
      await auth.sendOTP(phone);
      // Un ancien jeton n'est pas envoyé : la vérification est publique.
      ApiClient.instance.accessToken = 'ancien-jeton';
      final user = await auth.verifyOTPOrThrow(
        '123456',
        acceptTerms: true,
        referralCode: 'ABC123',
      );

      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'referralCode': 'ABC123',
      });
      expect(headers['POST /api/auth/otp/verify']!['Authorization'], isNull);
      expect(user.id, 'u1');
      expect(auth.currentUser?.id, 'u1');
      expect(ApiClient.instance.accessToken, 'access-1');
      expect(ApiClient.instance.refreshToken, 'refresh-1');
      // Connexion fraîche : l'AuthWrapper affichera « Numéro vérifié ».
      expect(auth.consumeFreshLogin(), isTrue);
    });

    test('verifyOTPOrThrow : nom saisi envoyé avec le code (sans espaces)',
        () async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => session(),
      });
      final auth = AuthService.instance;
      await auth.sendOTP(phone);
      final user = await auth.verifyOTPOrThrow('123456',
          acceptTerms: true, firstName: ' Awa ', lastName: ' Mba ');

      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
        'lastName': 'Mba',
      });
      // Nom enregistré par l'API à la création du compte : pas de PATCH.
      expect(calls, ['POST /api/auth/otp/send', 'POST /api/auth/otp/verify']);
      expect(user.firstName, 'Awa');
    });

    test('verifyOTPOrThrow : nom absent de la réponse, enregistré ensuite',
        () async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => session(firstName: ''),
        'PATCH /api/users/me': () => success({
              'user': {'id': 'u1', 'phoneNumber': phone, 'firstName': 'Awa'},
            }),
      });
      final auth = AuthService.instance;
      await auth.sendOTP(phone);
      final user = await auth.verifyOTPOrThrow('123456',
          acceptTerms: true, firstName: 'Awa', lastName: '  ');

      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
      });
      expect(calls, [
        'POST /api/auth/otp/send',
        'POST /api/auth/otp/verify',
        'PATCH /api/users/me',
      ]);
      expect(bodies['PATCH /api/users/me'], {'firstName': 'Awa'});
      expect(
          headers['PATCH /api/users/me']!['Authorization'], 'Bearer access-1');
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

    /// Laisse passer les requêtes simulées et les transitions (sans
    /// attendre la fin du compte à rebours de l'écran du code).
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    const config = 'GET /api/auth/config';
    final whatsappButton = find.byKey(const ValueKey('otp-channel-whatsapp'));
    final smsButton = find.byKey(const ValueKey('otp-channel-sms'));

    /// API qui propose WhatsApp (`GET /api/auth/config`).
    http.Response whatsappOffered() => success({
          'otpLength': 6,
          'otpChannels': ['whatsapp', 'sms']
        });

    Future<void> fillAndContinue(WidgetTester t,
        {String button = 'Recevoir le code par SMS'}) async {
      await t.enterText(find.byType(TextField).last, '612345678');
      await t.tap(find.byType(Checkbox));
      await t.pump();
      await t.tap(find.text(button));
      await settle(t);
    }

    /// Saisit le code reçu par SMS dans la 1re case de l'écran du code
    /// (validation automatique au 6e chiffre).
    Future<void> enterSmsCode(WidgetTester t) async {
      final boxes = find.descendant(
          of: find.byType(Otpverification), matching: find.byType(TextField));
      await t.enterText(boxes.first, '123456');
      await settle(t);
      await settle(t);
    }

    /// Ferme l'écran du code (et son compte à rebours).
    Future<void> closeScreens(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump();
    }

    testWidgets(
        'WhatsApp non proposé : « Recevoir le code par SMS » seul, puis '
        'écran du code', (t) async {
      serve({'POST /api/auth/otp/send': () => otpSent()});
      await pumpScreen(t);
      expect(whatsappButton, findsNothing);
      expect(smsButton, findsOneWidget);
      await fillAndContinue(t);

      // Pas de /api/auth/phone-login : le code est exigé.
      expect(calls, [config, 'POST /api/auth/otp/send']);
      expect(bodies['POST /api/auth/otp/send'],
          {'phoneNumber': phone, 'channel': 'sms'});
      expect(find.byType(Otpverification), findsOneWidget);
      expect(AuthService.instance.currentUser, isNull);
      expect(ApiClient.instance.accessToken, isNull);
      // Compte à rebours du renvoi : 60 s même si l'API en annonce 30.
      expect(AuthService.instance.resendCooldownSeconds, 60);
      await closeScreens(t);
    });

    testWidgets('erreur réseau : message affiché, pas d\'écran du code',
        (t) async {
      serve({
        'POST /api/auth/otp/send': () =>
            throw http.ClientException('Connexion impossible'),
      });
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, [config, 'POST /api/auth/otp/send']);
      expect(find.text(networkMessage), findsOneWidget);
      expect(find.byType(Otpverification), findsNothing);
      expect(AuthService.instance.currentUser, isNull);
    });

    for (final (typed, label) in [
      ('074585887', 'format national à 9 chiffres : 0 retiré'),
      ('74585887', '8 chiffres'),
    ]) {
      testWidgets('Gabon, $label : code envoyé au +241 suivi de 8 chiffres',
          (t) async {
        serve({'POST /api/auth/otp/send': () => otpSent()});
        await pumpScreen(t);
        await t.tap(find.bySemanticsLabel(RegExp(r'^Indicatif ')));
        await t.pumpAndSettle();
        await t.tap(find.text('Gabon'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, typed);
        await t.tap(find.byType(Checkbox));
        await t.pump();
        await t.tap(find.text('Recevoir le code par SMS'));
        await settle(t);

        expect(bodies['POST /api/auth/otp/send'],
            {'phoneNumber': '+24174585887', 'channel': 'sms'});
        final otp = t.widget<Otpverification>(find.byType(Otpverification));
        expect((otp.countryCode, otp.phoneNumber), ('+241', '74585887'));
        await closeScreens(t);
      });
    }

    testWidgets('Gabon, 8 chiffres commençant par 0 : aucun code envoyé',
        (t) async {
      serve({'POST /api/auth/otp/send': () => otpSent()});
      await pumpScreen(t);
      await t.tap(find.bySemanticsLabel(RegExp(r'^Indicatif ')));
      await t.pumpAndSettle();
      await t.tap(find.text('Gabon'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '07458587');
      await t.tap(find.byType(Checkbox));
      await t.pump();
      await t.tap(find.text('Recevoir le code par SMS'));
      await settle(t);

      expect(calls, [config]);
      expect(find.byType(Otpverification), findsNothing);
    });

    testWidgets(
        'numéro marocain saisi avec +241 proposé : signalé, aucun code '
        'envoyé (il partirait chez un inconnu au Gabon)', (t) async {
      serve({'POST /api/auth/otp/send': () => otpSent()});
      Signorlogin.detectCountry = () async => null; // Gabon proposé
      await pumpScreen(t);
      await t.enterText(find.byType(TextField).last, '0661234567');
      await t.tap(find.byType(Checkbox));
      await t.pump();
      await t.tap(find.text('Recevoir le code par SMS'));
      await settle(t);

      expect(
          find.text('Ce numéro est trop long pour le Gabon (+241). '
              'Vérifiez le pays.'),
          findsOneWidget);
      expect(calls, [config]);
      expect(find.byType(Otpverification), findsNothing);
    });

    /// API dont seuls les codes de parrainage de [valid] sont acceptés.
    http.Response verifyWithReferrals(Set<String> valid) {
      final code = bodies['POST /api/auth/otp/verify']?['referralCode'];
      if (code != null && !valid.contains(code)) {
        return apiError(
            422, 'INVALID_REFERRAL_CODE', 'Code de parrainage invalide.');
      }
      return session();
    }

    final referralFix = find.byKey(const ValueKey('referral-fix-field'));

    testWidgets(
        'inscription : nom et parrainage vérifiés avec le code SMS, code '
        'refusé corrigé sur l\'écran du code (même SMS)', (t) async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => verifyWithReferrals({'GOOD12'}),
      });
      await pumpScreen(t);
      await t.tap(find.textContaining('Créer un compte'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), 'Awa');
      await t.enterText(fields.at(1), 'Mba');
      await t.enterText(fields.at(2), 'bad123');
      await fillAndContinue(t);

      expect(calls, [config, 'POST /api/auth/otp/send']);
      final otp = t.widget<Otpverification>(find.byType(Otpverification));
      expect(otp.firstName, 'Awa');
      expect(otp.lastName, 'Mba');
      expect(otp.referralCode, 'BAD123');

      await enterSmsCode(t);
      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
        'lastName': 'Mba',
        'referralCode': 'BAD123',
      });
      // Refus : correction sur place, code refusé prérempli.
      expect(find.byType(Otpverification), findsOneWidget);
      expect(
          find.textContaining('Code de parrainage invalide.'), findsOneWidget);
      expect(t.widget<TextField>(referralFix).controller!.text, 'BAD123');
      await t.enterText(referralFix, 'good12');
      await t.pump();
      await t.tap(find.text('Valider le code'));
      await settle(t);
      await settle(t);

      // Même code SMS, aucun nouvel envoi ; session ouverte.
      expect(calls, [
        config,
        'POST /api/auth/otp/send',
        'POST /api/auth/otp/verify',
        'POST /api/auth/otp/verify',
      ]);
      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
        'lastName': 'Mba',
        'referralCode': 'GOOD12',
      });
      expect(AuthService.instance.currentUser?.id, 'u1');
      expect(find.byType(Otpverification), findsNothing);
      // Le formulaire reflète le code corrigé.
      expect(t.widget<TextField>(fields.at(2)).controller!.text, 'GOOD12');
      await closeScreens(t);
    });

    testWidgets(
        'code de parrainage refusé deux fois : nouvelle correction, puis '
        'inscription sans code', (t) async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => verifyWithReferrals(const {}),
      });
      await pumpScreen(t);
      await t.tap(find.textContaining('Créer un compte'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), 'Awa');
      await t.enterText(fields.at(2), 'BAD123');
      await fillAndContinue(t);
      await enterSmsCode(t);

      await t.enterText(referralFix, 'still1');
      await t.pump();
      await t.tap(find.text('Valider le code'));
      await settle(t);
      await settle(t);
      // Nouveau refus : la fenêtre revient avec le dernier code essayé.
      expect(bodies['POST /api/auth/otp/verify']!['referralCode'], 'STILL1');
      expect(t.widget<TextField>(referralFix).controller!.text, 'STILL1');

      await t.tap(find.text('Continuer sans code de parrainage'));
      await settle(t);
      await settle(t);
      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
      });
      expect(calls.where((c) => c == 'POST /api/auth/otp/send'), hasLength(1));
      expect(AuthService.instance.currentUser?.id, 'u1');
      expect(t.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
      await closeScreens(t);
    });

    testWidgets(
        'installation depuis un lien d\'invitation : inscription proposée, '
        'code du parrain prérempli et envoyé', (t) async {
      InstallReferrer.instance.readReferrer = () async =>
          'utm_source=moovi_invite&utm_campaign=invite_friends&utm_content=PAUL1234';
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => session(),
      });
      await pumpScreen(t);

      expect(find.text('Créer un compte'), findsOneWidget);
      final fields = find.byType(TextField);
      expect(t.widget<TextField>(fields.at(2)).controller!.text, 'PAUL1234');
      await t.enterText(fields.at(0), 'Awa');
      await fillAndContinue(t);
      await enterSmsCode(t);

      expect(bodies['POST /api/auth/otp/verify'], {
        'phoneNumber': phone,
        'code': '123456',
        'acceptTerms': true,
        'firstName': 'Awa',
        'referralCode': 'PAUL1234',
      });
      expect(AuthService.instance.currentUser?.id, 'u1');
      // Après une déconnexion, la connexion n'impose plus l'inscription.
      expect(await InstallReferrer.instance.wasUsed(), isTrue);
      await closeScreens(t);
    });

    testWidgets(
        'lien d\'invitation déjà utilisé sur l\'appareil : écran de '
        'connexion habituel', (t) async {
      FlutterSecureStorage.setMockInitialValues(
          {'moovi_invite_link_used': '1'});
      InstallReferrer.instance.readReferrer =
          () async => 'utm_source=moovi_invite&utm_content=PAUL1234';
      serve({});
      await pumpScreen(t);
      expect(find.text('Entrez votre numéro'), findsOneWidget);
      expect(find.text('Créer un compte'), findsNothing);
      expect(calls, [config]);
    });

    testWidgets(
        'lien d\'invitation lu tard : le mode choisi par l\'utilisateur '
        'est gardé', (t) async {
      final referrer = Completer<String?>();
      InstallReferrer.instance.readReferrer = () => referrer.future;
      serve({});
      await pumpScreen(t);
      await t.tap(find.textContaining('Créer un compte'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Se connecter'));
      await t.pumpAndSettle();
      referrer.complete('utm_source=moovi_invite&utm_content=PAUL1234');
      await t.pumpAndSettle();
      expect(find.text('Entrez votre numéro'), findsOneWidget);
    });

    testWidgets(
        'AuthWrapper : « Numéro de téléphone vérifié » après la '
        'vérification du code', (t) async {
      serve({
        'POST /api/auth/otp/send': () => otpSent(),
        'POST /api/auth/otp/verify': () => session(),
      });
      await pumpScreen(t, home: const AuthWrapper());
      expect(find.byType(Signorlogin), findsOneWidget);
      await fillAndContinue(t);
      expect(find.byType(Otpverification), findsOneWidget);
      await enterSmsCode(t);

      expect(find.text('Numéro de téléphone vérifié'), findsOneWidget);
      expect(find.byType(Signorlogin), findsNothing);
      expect(find.byType(Otpverification), findsNothing);
      await closeScreens(t);
    });

    String sentVia(WidgetTester t) =>
        t.widget<Text>(find.byKey(const ValueKey('otp-sent-via'))).data!;

    final smsFallback = find.byKey(const ValueKey('otp-sms-fallback'));

    /// 1er envoi sur WhatsApp ; « channel: sms » : code par SMS.
    http.Response sendByChannel() =>
        bodies['POST /api/auth/otp/send']?['channel'] == 'sms'
            ? otpSent(channels: ['whatsapp', 'sms'])
            : otpSent(channel: 'whatsapp', channels: ['whatsapp', 'sms']);

    testWidgets(
        'WhatsApp proposé : deux choix, WhatsApp en premier ; code reçu '
        'sur WhatsApp puis « Recevoir plutôt le code par SMS »', (t) async {
      serve(
          {config: whatsappOffered, 'POST /api/auth/otp/send': sendByChannel});
      await pumpScreen(t);
      expect(find.text('Recevoir le code par WhatsApp'), findsOneWidget);
      expect(find.text('Recevoir le code par SMS'), findsOneWidget);
      expect(t.getTopLeft(whatsappButton).dy,
          lessThan(t.getTopLeft(smsButton).dy));

      await fillAndContinue(t, button: 'Recevoir le code par WhatsApp');
      expect(bodies['POST /api/auth/otp/send'],
          {'phoneNumber': phone, 'channel': 'whatsapp'});
      expect(find.byType(Otpverification), findsOneWidget);
      expect(sentVia(t), contains('sur WhatsApp'));
      expect(find.text('Recevoir plutôt le code par SMS'), findsOneWidget);

      await t.ensureVisible(smsFallback);
      await t.tap(smsFallback);
      await settle(t);

      expect(calls,
          [config, 'POST /api/auth/otp/send', 'POST /api/auth/otp/send']);
      expect(bodies['POST /api/auth/otp/send'],
          {'phoneNumber': phone, 'channel': 'sms'});
      expect(sentVia(t), contains('par SMS'));
      expect(smsFallback, findsNothing);
      expect(find.text('Un nouveau code vous a été envoyé par SMS.'),
          findsOneWidget);
      await closeScreens(t);
    });

    testWidgets(
        'WhatsApp proposé : « Recevoir le code par SMS » envoie le code par '
        'SMS', (t) async {
      serve(
          {config: whatsappOffered, 'POST /api/auth/otp/send': sendByChannel});
      await pumpScreen(t);
      await fillAndContinue(t);

      expect(calls, [config, 'POST /api/auth/otp/send']);
      expect(bodies['POST /api/auth/otp/send'],
          {'phoneNumber': phone, 'channel': 'sms'});
      expect(find.byType(Otpverification), findsOneWidget);
      expect(sentVia(t), contains('par SMS'));
      expect(smsFallback, findsNothing);
      await closeScreens(t);
    });

    testWidgets(
        'WhatsApp choisi mais refusé par l\'API : code par SMS, indiqué '
        'sur l\'écran du code', (t) async {
      serve({
        config: whatsappOffered,
        'POST /api/auth/otp/send': () => otpSent(channels: ['whatsapp', 'sms']),
      });
      await pumpScreen(t);
      await fillAndContinue(t, button: 'Recevoir le code par WhatsApp');

      expect(bodies['POST /api/auth/otp/send']!['channel'], 'whatsapp');
      expect(sentVia(t), contains('par SMS'));
      expect(smsFallback, findsNothing);
      await closeScreens(t);
    });

    testWidgets(
        'passage au SMS refusé : le code WhatsApp reste, message affiché',
        (t) async {
      serve({
        config: whatsappOffered,
        'POST /api/auth/otp/send': () =>
            bodies['POST /api/auth/otp/send']?['channel'] == 'sms'
                ? apiError(502, 'OTP_DELIVERY_FAILED',
                    "Impossible d'envoyer le code pour le moment.")
                : otpSent(channel: 'whatsapp', channels: ['whatsapp', 'sms']),
      });
      await pumpScreen(t);
      await fillAndContinue(t, button: 'Recevoir le code par WhatsApp');

      await t.ensureVisible(smsFallback);
      await t.tap(smsFallback);
      await settle(t);

      expect(sentVia(t), contains('sur WhatsApp'));
      expect(smsFallback, findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      await closeScreens(t);
    });
  });
}
