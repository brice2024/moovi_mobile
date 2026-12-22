import 'package:flutter_test/flutter_test.dart';
import 'package:moovi/services/install_referrer.dart';

/// Code de parrainage relu dans le référent d'installation Google Play
/// (lien d'invitation `/i/CODE` de l'API).
void main() {
  group('parseInviteCode', () {
    test('référent du lien d\'invitation Moovi', () {
      expect(
          parseInviteCode('utm_source=moovi_invite&utm_campaign=invite_friends'
              '&utm_content=PAUL1234'),
          'PAUL1234');
    });

    test('référent resté encodé, code en minuscules', () {
      expect(
          parseInviteCode('utm_source%3Dmoovi_invite%26utm_content%3Dpaul1234'),
          'PAUL1234');
    });

    test('installation sans lien Moovi : aucun code', () {
      for (final referrer in [
        null,
        '',
        'utm_source=google-play&utm_medium=organic',
        'utm_source=moovi_invite',
        'utm_source=moovi_invite&utm_content=<script>',
        'utm_source=moovi_invite&utm_content=AB',
        '%E0%A4%A',
      ]) {
        expect(parseInviteCode(referrer), isNull, reason: '$referrer');
      }
    });
  });

  group('InstallReferrer', () {
    tearDown(() => InstallReferrer.instance.reset());

    test('lu une seule fois', () async {
      var reads = 0;
      InstallReferrer.instance
        ..reset()
        ..readReferrer = () async {
          reads++;
          return 'utm_source=moovi_invite&utm_content=EVE12345';
        };
      expect(await InstallReferrer.instance.inviteCode(), 'EVE12345');
      expect(await InstallReferrer.instance.inviteCode(), 'EVE12345');
      expect(reads, 1);
    });

    test('Play Store indisponible : aucun code, sans erreur', () async {
      InstallReferrer.instance
        ..reset()
        ..readReferrer = () async => throw Exception('TIMEOUT');
      expect(await InstallReferrer.instance.inviteCode(), isNull);
    });
  });
}
