// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

import 'package:moovi/authScreens/sign_or_login.dart';
import 'package:moovi/theme/moovi_countries.dart';

/// Champ du numéro à l'écran de connexion : pays présélectionné (deviné,
/// sinon Gabon), longueur du pays choisi, « 0 » national marocain et
/// gabonais toléré, indicatif collé retiré, numéro trop long signalé.
void main() {
  // Pays non deviné (sauf mention contraire) : Gabon.
  setUp(() => Signorlogin.detectCountry = () async => null);

  Future<void> pumpLogin(WidgetTester t) async {
    await t.pumpWidget(const MaterialApp(home: Signorlogin()));
    await t.pumpAndSettle();
  }

  final phone = find.byType(TextField);
  String tooLong(String country, String dialCode) =>
      'Ce numéro est trop long pour le $country ($dialCode). Vérifiez le pays.';
  String text(WidgetTester t) => t.widget<TextField>(phone).controller!.text;

  Future<void> chooseCountry(WidgetTester t, String name) async {
    await t.tap(find.bySemanticsLabel(RegExp(r'^Indicatif ')));
    await t.pumpAndSettle();
    await t.tap(find.text(name));
    await t.pumpAndSettle();
  }

  Finder dialCode(String code) =>
      find.bySemanticsLabel('Indicatif $code, changer de pays');

  testWidgets('pays non deviné : Gabon proposé par défaut', (t) async {
    await pumpLogin(t);
    expect(dialCode('+241'), findsOneWidget);
  });

  testWidgets('pays deviné : présélectionné', (t) async {
    Signorlogin.detectCountry = () async => kSenegal;
    await pumpLogin(t);
    expect(dialCode('+221'), findsOneWidget);
  });

  testWidgets('pays deviné trop tard : le choix ou la saisie restent',
      (t) async {
    final pending = Completer<MooviCountry?>();
    Signorlogin.detectCountry = () => pending.future;
    await pumpLogin(t);
    await t.enterText(phone, '74585887');
    pending.complete(kTogo);
    await t.pumpAndSettle();
    expect(dialCode('+241'), findsOneWidget);
    expect(text(t), '74585887');

    // Pays choisi à la main avant la détection : conservé.
    await t.pumpWidget(const SizedBox());
    final later = Completer<MooviCountry?>();
    Signorlogin.detectCountry = () => later.future;
    await pumpLogin(t);
    await chooseCountry(t, 'Maroc');
    later.complete(kTogo);
    await t.pumpAndSettle();
    expect(dialCode('+212'), findsOneWidget);
  });

  testWidgets('Maroc : 9 chiffres, 10 avec le 0 initial', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Maroc');
    for (final ok in ['612345678', '0612345678']) {
      await t.enterText(phone, ok);
      expect(text(t), ok);
      expect(find.textContaining('trop long'), findsNothing, reason: ok);
    }

    // Un chiffre de plus : gardé, numéro trop long signalé.
    for (final typed in ['6123456789', '06123456789']) {
      await t.enterText(phone, typed);
      await t.pump();
      expect(text(t), typed);
      expect(find.text(tooLong('Maroc', '+212')), findsOneWidget,
          reason: typed);
    }
  });

  testWidgets('Gabon : 8 chiffres, 9 avec le 0 initial', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Gabon');
    await t.enterText(phone, '74585887');
    expect(text(t), '74585887');
    // 9 chiffres sans 0 initial : gardés, numéro trop long signalé.
    await t.enterText(phone, '745858871');
    await t.pump();
    expect(text(t), '745858871');
    expect(find.text(tooLong('Gabon', '+241')), findsOneWidget);

    await t.enterText(phone, '');
    await t.enterText(phone, '074585887');
    expect(text(t), '074585887');

    // Indicatif collé, avec ou sans le 0 national.
    await t.enterText(phone, '+241 74 58 58 87');
    expect(text(t), '74585887');
    await t.enterText(phone, '+241 074 58 58 87');
    expect(text(t), '074585887');
  });

  testWidgets('Gabon : numéro incomplet signalé en quittant le champ',
      (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Gabon');
    await t.tap(phone);
    await t.enterText(phone, '0745858');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(
        find.text('Le numéro doit comporter 8 chiffres (9 avec le 0 initial).'),
        findsOneWidget);
  });

  testWidgets(
      'Gabon : 8 chiffres commençant par 0 refusés (chiffre oublié, ancien '
      'numéro)', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Gabon');
    await t.tap(phone);
    await t.enterText(phone, '07458587');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(
        find.text('Le numéro doit comporter 8 chiffres (9 avec le 0 initial).'),
        findsOneWidget);

    // Complété (9 chiffres avec le 0) ou sans le 0 : accepté.
    for (final ok in ['074585887', '74585887']) {
      await t.enterText(phone, ok);
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump();
      expect(find.textContaining('Le numéro doit comporter'), findsNothing,
          reason: ok);
    }
  });

  testWidgets(
      'Maroc : 9 chiffres commençant par 0 refusés (numéro gabonais saisi '
      'avec +212)', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Maroc');
    await t.tap(phone);
    await t.enterText(phone, '074676741');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(
        find.text(
            'Le numéro doit comporter 9 chiffres (10 avec le 0 initial).'),
        findsOneWidget);

    for (final ok in ['0612345678', '612345678']) {
      await t.enterText(phone, ok);
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump();
      expect(find.textContaining('Le numéro doit comporter'), findsNothing,
          reason: ok);
    }
  });

  testWidgets('chiffres en trop : signalés dès la frappe, jamais coupés',
      (t) async {
    await pumpLogin(t); // Gabon proposé
    // Numéros marocain (06…) et sénégalais (77…) saisis avec +241 : coupés,
    // ils désigneraient un numéro gabonais existant (+241 66…, +241 77…).
    for (final typed in ['0661234567', '771234567']) {
      await t.tap(phone);
      await t.enterText(phone, typed);
      await t.pump();
      expect(text(t), typed);
      expect(find.text(tooLong('Gabon', '+241')), findsOneWidget,
          reason: typed);
    }

    // Au plus 15 chiffres, longueur maximale d'un numéro international.
    await t.enterText(phone, '1234567890123456789');
    expect(text(t), '123456789012345');
  });

  testWidgets('numéro collé avec son indicatif', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Maroc');
    await t.enterText(phone, '+212 6 12 34 56 78');
    expect(text(t), '612345678');
    await t.enterText(phone, '00212612345678');
    expect(text(t), '612345678');
  });

  testWidgets('changer de pays garde le numéro déjà saisi', (t) async {
    await pumpLogin(t);
    // Numéro sénégalais collé avec son indicatif alors que +241 est
    // proposé : trop long, puis valide une fois le Sénégal choisi.
    await t.enterText(phone, '+221 77 123 45 67');
    await t.pump();
    expect(text(t), '221771234567');
    expect(find.text(tooLong('Gabon', '+241')), findsOneWidget);
    await chooseCountry(t, 'Sénégal');
    expect(text(t), '771234567');
    expect(find.textContaining('trop long'), findsNothing);

    // Numéro marocain, trop long pour le Togo : gardé et signalé.
    await chooseCountry(t, 'Maroc');
    await t.enterText(phone, '0612345678');
    await chooseCountry(t, 'Togo');
    expect(text(t), '0612345678');
    expect(find.text(tooLong('Togo', '+228')), findsOneWidget);

    // Togo : 8 chiffres, pas de 0 national toléré.
    await t.enterText(phone, '090123456');
    await t.pump();
    expect(find.text(tooLong('Togo', '+228')), findsOneWidget);
  });

  testWidgets('seuls les pays Moovi sont proposés', (t) async {
    await pumpLogin(t);
    await t.tap(find.bySemanticsLabel(RegExp(r'^Indicatif ')));
    await t.pumpAndSettle();
    for (final name in ['Togo', 'Gabon', 'Sénégal', 'Maroc']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.byType(ListTile), findsNWidgets(4));
  });
}
