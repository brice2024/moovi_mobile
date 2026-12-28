import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'driver_service.dart';
import 'install_referrer.dart';
import 'push_service.dart';
import 'session.dart';

/// Authentification via l'API Moovi : numéro de téléphone + code OTP
/// reçu sur WhatsApp ou par SMS, toujours exigé, puis jetons JWT (accès + rafraîchissement).
class AuthService {
  AuthService._() {
    ApiClient.instance.onSessionExpired = () {
      if (AppSession.instance.currentUser != null) _clearLocal();
    };
  }
  static final instance = AuthService._();

  static const _userKey = 'moovi_user';
  static const _storage = FlutterSecureStorage();

  AppUser? get currentUser => AppSession.instance.currentUser;
  String? _pendingPhone;

  /// Dernier code OTP renvoyé par l'API en mode développement
  /// (`OTP_DEBUG_RETURN_CODE=true`), sinon null.
  String? lastDebugOtp;

  /// Délai minimal avant de pouvoir redemander un code : 1 minute.
  static const int minResendCooldownSeconds = 60;

  /// Délai avant de pouvoir redemander un code : `resendCooldownSeconds`
  /// renvoyé par l'API au dernier envoi, jamais moins de
  /// [minResendCooldownSeconds].
  int resendCooldownSeconds = minResendCooldownSeconds;

  /// Canal du dernier code envoyé : `whatsapp` ou `sms` (API : `channel`).
  String otpChannel = 'sms';

  /// Canaux proposés par l'API, dans l'ordre de préférence (`channels`) :
  /// `['whatsapp', 'sms']` quand WhatsApp est configuré.
  List<String> otpChannels = const ['sms'];

  /// Le dernier code est parti sur WhatsApp et l'utilisateur peut demander à
  /// le recevoir par SMS (« Recevoir plutôt le code par SMS »).
  bool get canSwitchOtpToSms =>
      otpChannel == 'whatsapp' && otpChannels.contains('sms');

  /// Vrai quand la session vient d'une connexion lancée depuis les écrans
  /// d'authentification ([verifyOTPOrThrow]) et non d'une restauration
  /// (ex. `refreshProfile` tardif de [restoreSession]).
  bool _freshLogin = false;

  /// Indique (une seule fois) si la dernière session publiée vient d'une
  /// connexion depuis les écrans d'authentification. Lu par l'AuthWrapper
  /// pour afficher « Numéro de téléphone vérifié ».
  bool consumeFreshLogin() {
    final fresh = _freshLogin;
    _freshLogin = false;
    return fresh;
  }

  /// Restaure la session enregistrée au démarrage de l'application.
  Future<void> restoreSession() async {
    await ApiClient.instance.loadTokens();
    if (ApiClient.instance.accessToken == null) return;

    // Affiche immédiatement l'utilisateur mis en cache, puis le rafraîchit.
    try {
      final cached = await _storage.read(key: _userKey);
      if (cached != null) {
        AppSession.instance.setUser(AppUser.fromJson(
            Map<String, dynamic>.from(jsonDecode(cached) as Map)));
      }
    } catch (_) {}

    try {
      await refreshProfile().timeout(const Duration(seconds: 8));
    } on ApiException catch (e) {
      // Seul un vrai refus de session vide la session. Un renouvellement du
      // jeton impossible (réseau, 429, 5xx : `REFRESH_UNAVAILABLE`, 503)
      // garde l'utilisateur en cache et ses jetons.
      if (isInvalidSessionError(e)) await _clearLocal();
    } catch (_) {
      // Hors ligne : on garde l'utilisateur en cache.
    }
  }

  /// Codes d'un vrai refus de session par l'API (401).
  static const _invalidSessionCodes = {
    'SESSION_EXPIRED', // renouvellement du jeton refusé (401 / 422)
    'TOKEN_REVOKED',
    'UNAUTHORIZED',
    'MISSING_TOKEN',
    'INVALID_TOKEN',
    'TOKEN_EXPIRED',
  };

  /// Vrai si l'API a refusé la session : jeton révoqué, utilisateur
  /// introuvable ou désactivé, renouvellement refusé. Un 401 sans code de
  /// l'API (proxy, panne) ne ferme pas la session.
  static bool isInvalidSessionError(ApiException e) =>
      e.statusCode == 401 && _invalidSessionCodes.contains(e.code);

  /// Recharge le profil depuis `GET /api/auth/me`.
  Future<AppUser> refreshProfile() async {
    final data = await ApiClient.instance.request('GET', '/api/auth/me');
    return _setUser(data);
  }

  /// Met à jour l'utilisateur courant à partir d'une réponse de l'API.
  AppUser updateUserFromJson(Map<String, dynamic> json) => _setUser(json);

  /// Demande l'envoi d'un code OTP (Infobip côté API). [channel] (`whatsapp`
  /// ou `sms`) : canal voulu, WhatsApp par défaut ; l'API envoie par SMS si
  /// WhatsApp n'est pas configuré ou refuse le message. `sms` pour un code
  /// parti sur WhatsApp et encore valable : un nouveau code arrive par SMS
  /// sans attendre le délai de renvoi. Sans `channel` (anciennes versions),
  /// l'API envoie toujours par SMS.
  Future<void> sendOTP(String phoneNumber,
      {String channel = 'whatsapp'}) async {
    _pendingPhone = phoneNumber;
    final data = await ApiClient.instance
        .request('POST', '/api/auth/otp/send', authenticated: false, body: {
      'phoneNumber': phoneNumber,
      'channel': channel,
    });
    lastDebugOtp = data['debugOtp']?.toString();
    final fromApi = asNum(data['resendCooldownSeconds'])?.toInt() ?? 0;
    resendCooldownSeconds =
        fromApi > minResendCooldownSeconds ? fromApi : minResendCooldownSeconds;
    otpChannel = data['channel'] == 'whatsapp' ? 'whatsapp' : 'sms';
    otpChannels = _channelsFrom(data['channels']);
  }

  /// Canaux proposés par l'API (`GET /api/auth/config`, `otpChannels`) pour
  /// l'écran de connexion : `['whatsapp', 'sms']` quand WhatsApp est
  /// configuré. API ancienne ou injoignable : SMS seulement.
  Future<List<String>> loadOtpChannels() async {
    try {
      final data = await ApiClient.instance
          .request('GET', '/api/auth/config', authenticated: false);
      otpChannels = _channelsFrom(data['otpChannels']);
    } catch (_) {
      otpChannels = const ['sms'];
    }
    return otpChannels;
  }

  static List<String> _channelsFrom(Object? raw) {
    final channels = [
      if (raw is List)
        for (final c in raw)
          if (c == 'whatsapp' || c == 'sms') c as String
    ];
    return channels.contains('sms') ? channels : const ['sms'];
  }

  /// Vérifie le code OTP. Lève une [ApiException] avec le message de l'API
  /// (code incorrect, expiré, trop de tentatives, `TERMS_REQUIRED` pour un
  /// nouveau compte qui n'a pas accepté les conditions…).
  ///
  /// [acceptTerms] : l'utilisateur a coché les conditions d'utilisation et la
  /// politique de confidentialité. [firstName] / [lastName] (inscription) :
  /// envoyés avec le code (enregistrés par l'API à la création du compte, et
  /// donnés au parrain dans sa notification) ; en secours, enregistrés juste
  /// après la vérification si le compte n'a toujours pas de nom
  /// (`PATCH /api/users/me`), avant de publier la session.
  Future<AppUser> verifyOTPOrThrow(
    String code, {
    bool acceptTerms = false,
    String? firstName,
    String? lastName,
    String? referralCode,
  }) async {
    if (_pendingPhone == null) {
      throw const ApiException(
          'Aucun code demandé pour ce numéro.', 400, 'NO_PENDING_OTP');
    }
    final first = firstName?.trim() ?? '';
    final last = lastName?.trim() ?? '';
    return _apply(
      await ApiClient.instance
          .request('POST', '/api/auth/otp/verify', authenticated: false, body: {
        'phoneNumber': _pendingPhone,
        'code': code,
        'acceptTerms': acceptTerms,
        // Nom saisi à l'inscription : ignoré si le compte existe déjà.
        if (first.isNotEmpty) 'firstName': first,
        if (last.isNotEmpty) 'lastName': last,
        // Code d'un parrain, pris en compte à la création du compte.
        if (referralCode != null && referralCode.isNotEmpty)
          'referralCode': referralCode,
      }),
      firstName: firstName,
      lastName: lastName,
    );
  }

  Future<bool> verifyOTP(String code, {bool acceptTerms = false}) async {
    try {
      await verifyOTPOrThrow(code, acceptTerms: acceptTerms);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Enregistre le prénom (obligatoire) et le nom (facultatif) de
  /// l'utilisateur connecté (`PATCH /api/users/me`).
  Future<AppUser> updateName(
      {required String firstName, String? lastName}) async {
    final last = lastName?.trim() ?? '';
    final data =
        await ApiClient.instance.request('PATCH', '/api/users/me', body: {
      'firstName': firstName.trim(),
      // Le nom est facultatif : une chaîne vide est refusée par l'API (422).
      if (last.isNotEmpty) 'lastName': last,
    });
    final json = data['user'] is Map ? data['user'] as Map : data;
    return _setUser(Map<String, dynamic>.from(json));
  }

  Future<AppUser> _apply(
    Map<String, dynamic> data, {
    String? firstName,
    String? lastName,
  }) async {
    await ApiClient.instance.saveTokens(
      access: data['accessToken']?.toString(),
      refresh: data['refreshToken']?.toString(),
    );
    var json = Map<String, dynamic>.from(data['user'] as Map? ?? const {});
    // Inscription avec vérification OTP : le nom saisi est enregistré avant
    // de publier la session (sinon l'accueil demanderait le nom une 2e fois).
    final first = firstName?.trim() ?? '';
    final hasName = (json['firstName']?.toString().trim() ?? '').isNotEmpty;
    if (first.isNotEmpty && !hasName) {
      try {
        final last = lastName?.trim() ?? '';
        final res =
            await ApiClient.instance.request('PATCH', '/api/users/me', body: {
          'firstName': first,
          if (last.isNotEmpty) 'lastName': last,
        });
        final updated = res['user'] is Map ? res['user'] as Map : res;
        json = Map<String, dynamic>.from(updated);
      } catch (_) {
        // Le nom sera redemandé après la connexion (fenêtre « Bienvenue »).
      }
    }
    _freshLogin = true;
    // Lien d'invitation utilisé : la connexion ne proposera plus l'inscription.
    unawaited(InstallReferrer.instance.markUsed());
    return _setUser(json);
  }

  AppUser _setUser(Map<String, dynamic> json) {
    final user = AppUser.fromJson(json);
    AppSession.instance.setUser(user);
    _storage.write(key: _userKey, value: jsonEncode(json)).catchError((_) {});
    return user;
  }

  Future<void> logout() async {
    // Chauffeur : hors ligne AVANT de révoquer les jetons (après, la requête
    // ne serait plus authentifiée et il resterait « en ligne » côté serveur).
    final driver = DriverService.instance;
    driver.stopLocationHeartbeat();
    if (driver.cachedDriver != null) {
      try {
        await driver.setAvailability(isOnline: false);
      } catch (_) {}
    }
    try {
      final deviceToken = PushService.instance.token;
      await ApiClient.instance.request('POST', '/api/auth/logout', body: {
        'refreshToken': ApiClient.instance.refreshToken,
        // Permet à l'API d'oublier le jeton push de cet appareil.
        if (deviceToken != null) 'deviceToken': deviceToken,
      });
    } catch (_) {}
    await _clearLocal();
  }

  /// Désactive et anonymise le compte (`DELETE /api/users/me`).
  Future<void> deleteAccount() async {
    await ApiClient.instance.request('DELETE', '/api/users/me');
    await _clearLocal();
  }

  Future<void> _clearLocal() async {
    DriverService.instance.stopLocationHeartbeat();
    DriverService.instance.cachedDriver = null;
    await ApiClient.instance.clearTokens();
    try {
      await _storage.delete(key: _userKey);
    } catch (_) {}
    _freshLogin = false;
    AppSession.instance.setUser(null);
  }
}
