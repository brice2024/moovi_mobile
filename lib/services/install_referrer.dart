import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:play_install_referrer/play_install_referrer.dart';

/// Code de parrainage transmis par un lien d'invitation Moovi (`/i/CODE`).
///
/// Le bouton Google Play de la page d'invitation ajoute à la fiche
/// `referrer=utm_source=moovi_invite&utm_campaign=invite_friends&utm_content=CODE`.
/// Après l'installation, Google Play rend ce référent à l'application
/// (Play Install Referrer, Android uniquement, pendant 90 jours) : le code
/// préremplit le champ « Code de parrainage ». Sur iOS, ou sans lien, rien.
class InstallReferrer {
  InstallReferrer._();
  static final instance = InstallReferrer._();

  /// Lecture du référent auprès de Google Play (remplaçable dans les tests).
  @visibleForTesting
  Future<String?> Function() readReferrer = _readFromPlay;

  static const _usedKey = 'moovi_invite_link_used';
  static const _storage = FlutterSecureStorage();

  Future<String?>? _code;

  /// Code du parrain, ou null (installation sans lien d'invitation, iOS,
  /// Play Store absent ou sans réponse). Lu une seule fois par lancement.
  Future<String?> inviteCode() => _code ??= _resolve();

  /// Une session a déjà été ouverte sur cet appareil depuis l'installation :
  /// l'écran de connexion n'impose plus l'inscription (après une
  /// déconnexion, par exemple).
  Future<bool> wasUsed() async {
    try {
      return await _storage.read(key: _usedKey) == '1';
    } catch (_) {
      return false;
    }
  }

  /// À la connexion ou à l'inscription réussie.
  Future<void> markUsed() async {
    try {
      await _storage.write(key: _usedKey, value: '1');
    } catch (_) {
      // Stockage indisponible : l'inscription restera proposée.
    }
  }

  /// Oublie le code lu (tests).
  @visibleForTesting
  void reset() => _code = null;

  Future<String?> _resolve() async {
    try {
      return parseInviteCode(await readReferrer());
    } catch (e) {
      // Play Store absent, délai de 10 s dépassé, plugin indisponible…
      debugPrint('Référent d\'installation indisponible ($e)');
      return null;
    }
  }

  static Future<String?> _readFromPlay() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return (await PlayInstallReferrer.installReferrer).installReferrer;
  }
}

final _codePattern = RegExp(r'^[A-Z0-9]{4,24}$');

/// Code de parrainage d'un référent Google Play, ou null s'il ne vient pas
/// d'un lien d'invitation Moovi :
/// « utm_source=moovi_invite&utm_campaign=invite_friends&utm_content=PAUL1234 »
/// → « PAUL1234 ». Un référent resté encodé (`utm_source%3D…`) est accepté.
String? parseInviteCode(String? referrer) {
  var raw = referrer?.trim() ?? '';
  if (raw.isEmpty) return null;
  try {
    if (!raw.contains('=') && raw.contains('%')) raw = Uri.decodeComponent(raw);
    final params = Uri.splitQueryString(raw);
    if (params['utm_source'] != 'moovi_invite') return null;
    final code = (params['utm_content'] ?? '').trim().toUpperCase();
    return _codePattern.hasMatch(code) ? code : null;
  } catch (_) {
    return null; // référent mal formé
  }
}
