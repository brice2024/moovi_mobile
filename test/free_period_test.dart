// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/driversScreens/test/active_ride_page.dart';
import 'package:moovi/driversScreens/wallet/moovi_format.dart';
import 'package:moovi/driversScreens/wallet/wallet_widgets.dart';
import 'package:moovi/theme/moovi_countries.dart' show formatMoney;

/// Mois gratuit des chauffeurs (`freePeriod` de `GET /api/wallet`) : pas de
/// commission ni de blocage pour solde vide jusqu'au dernier jour gratuit,
/// fin annoncée quelques jours avant.
void main() {
  Map<String, dynamic> period({bool active = true, int daysLeft = 12}) => {
        'active': active,
        'endsOn': '2027-02-01',
        'lastFreeDay': '2027-01-31',
        'endsAt': '2027-01-31T23:00:00Z',
        'daysLeft': active ? daysLeft : 0,
        'noticeDays': 6,
      };

  WalletInfo wallet({
    num balance = 0,
    Map<String, dynamic>? freePeriod,
    bool blocked = false,
  }) =>
      WalletInfo({
        'walletBalance': balance,
        'currency': 'XAF',
        'country': 'GA',
        'commissionRate': 0.05,
        'walletMinBalance': 0,
        'lowBalanceAlert': 1000,
        'isWalletBlocked': blocked,
        if (freePeriod != null) 'freePeriod': freePeriod,
      });

  group('FreePeriod', () {
    test('période en cours : dates du pays, jours restants, préavis', () {
      final p = FreePeriod(period(daysLeft: 6));
      expect(p.active, isTrue);
      expect(p.endsOn, DateTime(2027, 2, 1));
      expect(p.lastFreeDay, DateTime(2027, 1, 31));
      expect(p.daysLeft, 6);
      expect(p.endingSoon, isTrue);
      expect(FreePeriod(period(daysLeft: 7)).endingSoon, isFalse);
    });

    test('absente ou terminée : inactive', () {
      expect(FreePeriod(null).active, isFalse);
      expect(FreePeriod({'active': false, 'endsOn': null}).endsOn, isNull);
      final ended = FreePeriod(period(active: false));
      expect(ended.active, isFalse);
      expect(ended.endingSoon, isFalse);
    });

    test('formatDayMonth : « 1er février », « 31 janvier »', () {
      expect(formatDayMonth(DateTime(2027, 2, 1)), '1er février');
      expect(formatDayMonth(DateTime(2027, 1, 31)), '31 janvier');
    });
  });

  group('WalletInfo', () {
    test('mois gratuit : solde vide ni bloquant ni « faible »', () {
      final w = wallet(balance: 0, freePeriod: period());
      expect(w.isBlocked, isFalse);
      expect(w.isLow, isFalse);
      expect(w.blockedAfterFreePeriod, isTrue);
      expect(wallet(balance: 500, freePeriod: period()).isLow, isFalse);
    });

    test('sans mois gratuit : solde vide bloquant, solde bas « faible »', () {
      expect(wallet(balance: 0).isBlocked, isTrue);
      expect(wallet(balance: 500).isLow, isTrue);
      expect(wallet(balance: 0, freePeriod: period(active: false)).isBlocked,
          isTrue);
      expect(wallet(balance: 0).blockedAfterFreePeriod, isFalse);
      // « Faible » strictement sous le seuil, comme la notification de l'API.
      expect(wallet(balance: 999).isLow, isTrue);
      expect(wallet(balance: 1000).isLow, isFalse);
    });

    test('blocage annoncé par l\'API : respecté même pendant le mois gratuit',
        () {
      final w = wallet(balance: 5000, freePeriod: period(), blocked: true);
      expect(w.isBlocked, isTrue);
    });
  });

  group('FreePeriodBanner', () {
    Future<void> pump(WidgetTester t, WalletInfo w,
        {VoidCallback? onRecharge}) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: FreePeriodBanner(wallet: w, onRecharge: onRecharge),
        ),
      ));
    }

    testWidgets('jours restants, dernier jour gratuit et taux ensuite',
        (t) async {
      await pump(t, wallet(balance: 0, freePeriod: period()),
          onRecharge: () {});
      expect(find.text('MOIS GRATUIT • PLUS QUE 12 JOURS'), findsOneWidget);
      expect(
        find.text("Aucune commission et aucune recharge nécessaire jusqu'au "
            '31 janvier inclus. À partir du 1er février, Moovi prend 5 % par '
            'course, payée depuis votre wallet.'),
        findsOneWidget,
      );
      // Fin encore lointaine : pas d'invitation à recharger.
      expect(find.text('Recharger'), findsNothing);
    });

    testWidgets('fin proche avec un solde vide : recharger avant la fin',
        (t) async {
      var tapped = 0;
      await pump(t, wallet(balance: 0, freePeriod: period(daysLeft: 3)),
          onRecharge: () => tapped++);
      expect(find.text('MOIS GRATUIT • PLUS QUE 3 JOURS'), findsOneWidget);
      expect(find.textContaining('Rechargez avant le 1er février'),
          findsOneWidget);
      await t.tap(find.text('Recharger'));
      expect(tapped, 1);
    });

    testWidgets('fin proche avec un solde suffisant : simple rappel',
        (t) async {
      await pump(t, wallet(balance: 3000, freePeriod: period(daysLeft: 1)),
          onRecharge: () {});
      expect(find.text('MOIS GRATUIT • DERNIER JOUR'), findsOneWidget);
      expect(find.textContaining('Rechargez'), findsNothing);
      expect(find.text('Recharger'), findsNothing);
    });

    testWidgets('pas de mois gratuit : rien affiché', (t) async {
      await pump(t, wallet(balance: 0, freePeriod: period(active: false)));
      expect(find.byType(Text), findsNothing);
      await pump(t, wallet(balance: 0));
      expect(find.byType(Text), findsNothing);
    });
  });

  group('course du chauffeur', () {
    test('fiche d\'encaissement : mention de la commission', () {
      String note({bool sponsored = false, bool free = false}) =>
          rideCommissionNote(
            sponsored: sponsored,
            commissionFree: free,
            commission: '125 FCFA',
            rate: 0.05,
          );
      expect(note(), 'Commission Moovi : 125 FCFA (5 %)');
      expect(note(free: true), 'Mois gratuit : sans commission Moovi');
      expect(note(sponsored: true, free: true), 'Sans commission Moovi');
    });

    test('encaissement confirmé : rien prélevé pendant le mois gratuit', () {
      String message({bool offered = false, bool free = false}) =>
          cashConfirmedMessage(
            blocked: false,
            offered: offered,
            sponsored: false,
            commissionFree: free,
            price: '2 500 FCFA',
            rate: 0.05,
          );
      expect(message(free: true),
          'Paiement en espèces confirmé. Mois gratuit : aucune commission prélevée.');
      expect(message(),
          'Paiement en espèces confirmé. Commission Moovi de 5 % prélevée sur votre wallet.');
      expect(message(offered: true, free: true),
          contains('(mois gratuit : sans commission)'));
      expect(message(offered: true),
          contains('(commission Moovi de 5 % déduite)'));
    });

    test(
        'course sponsorisée clôturée : versement après confirmation et '
        'validation par Moovi', () {
      expect(
        cashConfirmedMessage(
          blocked: false,
          offered: true,
          sponsored: true,
          commissionFree: false,
          price: '2 500 FCFA',
          rate: 0.05,
        ),
        'Course sponsorisée clôturée : Moovi vous versera 2 500 FCFA par '
        'Mobile Money, sans commission, après confirmation du passager et '
        'validation par Moovi.',
      );
    });
  });

  group('historique du wallet', () {
    WalletTx commission(num amount, double rate) => WalletTx({
          'id': 'tx-1',
          'type': 'commission',
          'amount': amount,
          'currency': 'XAF',
          'ridePrice': 2000,
          'rideId': 'abcd-ef12',
          'ridePaymentMethod': 'cash',
          'commissionRate': rate,
          'status': 'completed',
          'createdAt': '2027-01-10T10:00:00Z',
        });

    test('mois gratuit : course en espèces et commission offerte (0)', () {
      final entries = walletEntries([commission(0, 0)]);
      expect(entries.map((e) => e.title), ['Course #EF12', 'Commission Moovi']);
      expect(entries.first.caption, 'Payée en espèces — Hors wallet');
      expect(entries.first.amount,
          formatMoney(2000, currency: 'XAF', withSign: true));
      final free = entries.last;
      expect(free.detail, 'Mois gratuit • Course #EF12');
      expect(free.amount, formatMoney(0, currency: 'XAF'));
      expect(free.caption, 'Offerte');
    });

    test('après le mois gratuit : taux et montant prélevés', () {
      final charged = walletEntries([commission(-100, 0.05)]).last;
      expect(charged.detail, 'Taux 5 % • Course #EF12');
      expect(charged.amount, formatMoney(-100, currency: 'XAF'));
      expect(charged.caption, 'Prélevé');
      // Filtre « Commissions » : la ligne de course n'y figure pas.
      expect(
          walletEntries([commission(0, 0)], filter: WalletFilter.commission)
              .map((e) => e.title),
          ['Commission Moovi']);
    });
  });
}
