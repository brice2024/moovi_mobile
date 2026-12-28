// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/authScreens/sign_or_login.dart';

/// Champ du numéro à l'écran de connexion : longueur du pays choisi, « 0 »
/// national marocain et gabonais toléré, indicatif collé retiré.
void main() {
  Future<void> pumpLogin(WidgetTester t) async {
    await t.pumpWidget(const MaterialApp(home: Signorlogin()));
    await t.pumpAndSettle();
  }

  final phone = find.byType(TextField);
  String text(WidgetTester t) => t.widget<TextField>(phone).controller!.text;

  Future<void> chooseCountry(WidgetTester t, String name) async {
    await t.tap(find.bySemanticsLabel(RegExp(r'^Indicatif ')));
    await t.pumpAndSettle();
    await t.tap(find.text(name));
    await t.pumpAndSettle();
  }

  testWidgets('Maroc : 9 chiffres, 10 avec le 0 initial', (t) async {
    await pumpLogin(t);
    await t.enterText(phone, '6123456789');
    expect(text(t), '612345678');

    await t.enterText(phone, '06123456789');
    expect(text(t), '0612345678');
  });

  testWidgets('Gabon : 8 chiffres, 9 avec le 0 initial', (t) async {
    await pumpLogin(t);
    await chooseCountry(t, 'Gabon');
    await t.enterText(phone, '74585887');
    expect(text(t), '74585887');
    // 9 chiffres sans 0 initial : la frappe en trop est ignorée.
    await t.enterText(phone, '745858871');
    expect(text(t), '74585887');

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

  testWidgets('champ plein : la frappe en trop est ignorée', (t) async {
    await pumpLogin(t);
    await t.enterText(phone, '612345678');
    await t.enterText(phone, '6123456785');
    expect(text(t), '612345678');
  });

  testWidgets('numéro collé avec son indicatif', (t) async {
    await pumpLogin(t);
    await t.enterText(phone, '+212 6 12 34 56 78');
    expect(text(t), '612345678');
    await t.enterText(phone, '00212612345678');
    expect(text(t), '612345678');
  });

  testWidgets('changer de pays recoupe le numéro déjà saisi', (t) async {
    await pumpLogin(t);
    await t.enterText(phone, '0612345678');
    await chooseCountry(t, 'Togo');
    expect(text(t), '06123456');

    // Togo : 8 chiffres, pas de 0 national toléré.
    await t.enterText(phone, '');
    await t.enterText(phone, '090123456');
    expect(text(t), '09012345');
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
