import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'driver_service.dart';
import 'install_referrer.dart';
import 'push_service.dart';
import 'session.dart';

/// Parcours de connexion annoncé par l'API ([AuthService.resolveLoginFlow]).
enum LoginFlow {
  /// Code de vérification envoyé par SMS (`/api/auth/otp/*`).
  otp,

  /// TEMPORAIRE (test fermé Play Store) : numéro seul, sans code SMS
  /// (`POST /api/auth/phone-login`).
  withoutOtp,
}

/// Réglages publics de la connexion (`GET /api/auth/config`).
class AuthConfig {
  const AuthConfig({required this.phoneLoginWithoutOtp, this.otpLength = 6});

  factory AuthConfig.fromJson(Map<String, dynamic> json) => AuthConfig(
        phoneLoginWithoutOtp: json['phoneLoginWithoutOtp'] == true,
        otpLength: asNum(json['otpLength'])?.toInt() ?? 6,
      );

  /// Connexion par numéro seul, sans code SMS (`PHONE_LOGIN_WITHOUT_OTP`
  /// côté API, temporaire).
  final bool phoneLoginWithoutOtp;

  /// Nombre de chiffres du code SMS.
  final int otpLength;
}

/// Authentification via l'API Moovi : numéro de téléphone + code OTP
/// reçu par SMS (ou, temporairement, numéro seul si l'API l'annonce), puis
/// jetons JWT (accès + rafraîchissement).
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

  /// Vrai quand la session vient d'une connexion lancée depuis les écrans
  /// d'authentification ([verifyOTPOrThrow], [phoneLogin]) et non d'une
  /// restauration (ex. `refreshProfile` tardif de [restoreSession]).
  bool _freshLogin = false;

  /// Durée pendant laquelle [fetchAuthConfig] garde les réglages en mémoire.
  static const authConfigMaxAge = Duration(minutes: 5);

  AuthConfig? _authConfig;
  DateTime? _authConfigAt;

  /// Horloge de [fetchAuthConfig] (remplaçable dans les tests).
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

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

  /// Réglages publics de la connexion (`GET /api/auth/config`, sans
  /// authentification), gardés en mémoire [authConfigMaxAge]. En cas
  /// d'échec, l'[ApiException] de l'API (404 : API antérieure à cette route)
  /// ou l'erreur réseau est relancée et rien n'est gardé en mémoire.
  Future<AuthConfig> fetchAuthConfig() async {
    final cached = _authConfig;
    final at = _authConfigAt;
    if (cached != null &&
        at != null &&
        clock().difference(at) < authConfigMaxAge) {
      return cached;
    }
    final data = await ApiClient.instance
        .request('GET', '/api/auth/config', authenticated: false);
    final config = AuthConfig.fromJson(data);
    _authConfig = config;
    _authConfigAt = clock();
    return config;
  }

  /// Oublie les réglages gardés en mémoire par [fetchAuthConfig] (ex.
  /// connexion sans code désactivée entre-temps sur le serveur).
  void clearAuthConfig() {
    _authConfig = null;
    _authConfigAt = null;
  }

  /// Parcours de connexion annoncé par l'API ([fetchAuthConfig]) :
  /// [LoginFlow.withoutOtp] si `phoneLoginWithoutOtp` vaut vrai, sinon
  /// [LoginFlow.otp]. Une API sans la route (404) garde le code SMS ; toute
  /// autre erreur (réseau, 5xx…) est relancée, l'écran l'affiche alors sans
  /// rien envoyer.
  Future<LoginFlow> resolveLoginFlow() async {
    try {
      final config = await fetchAuthConfig();
      return config.phoneLoginWithoutOtp ? LoginFlow.withoutOtp : LoginFlow.otp;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return LoginFlow.otp;
      rethrow;
    }
  }

  /// Demande l'envoi d'un code OTP par SMS (agrégateur Infobip côté API).
  Future<void> sendOTP(String phoneNumber) async {
    _pendingPhone = phoneNumber;
    final data = await ApiClient.instance.request('POST', '/api/auth/otp/send',
        authenticated: false, body: {'phoneNumber': phoneNumber});
    lastDebugOtp = data['debugOtp']?.toString();
    final fromApi = asNum(data['resendCooldownSeconds'])?.toInt() ?? 0;
    resendCooldownSeconds =
        fromApi > minResendCooldownSeconds ? fromApi : minResendCooldownSeconds;
  }

  /// Vérifie le code OTP. Lève une [ApiException] avec le message de l'API
  /// (code incorrect, expiré, trop de tentatives, `TERMS_REQUIRED` pour un
  /// nouveau compte qui n'a pas accepté les conditions…).
  ///
  /// [acceptTerms] : l'utilisateur a coché les conditions d'utilisation et la
  /// politique de confidentialité. [firstName] / [lastName] (inscription) :
  /// enregistrés juste après la vérification si le compte n'a pas encore de
  /// nom (`PATCH /api/users/me`), avant de publier la session.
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
    return _apply(
      await ApiClient.instance
          .request('POST', '/api/auth/otp/verify', authenticated: false, body: {
        'phoneNumber': _pendingPhone,
        'code': code,
        'acceptTerms': acceptTerms,
        // Code d'un parrain, pris en compte à la création du compte.
        if (referralCode != null && referralCode.isNotEmpty)
          'referralCode': referralCode,
      }),
      firstName: firstName,
      lastName: lastName,
    );
  }

  /// TEMPORAIRE (test fermé Play Store) : connexion par numéro seul, sans
  /// code de vérification (`POST /api/auth/phone-login`), quand l'API
  /// l'annonce ([resolveLoginFlow]). Refusée par l'API sinon (403
  /// `PHONE_LOGIN_DISABLED`).
  ///
  /// [acceptTerms] est obligatoire côté API pour créer un compte (sinon 422
  /// `TERMS_REQUIRED`). [firstName] / [lastName] (mode « Créer un compte »)
  /// et [referralCode] ne sont envoyés que s'ils sont renseignés (chaîne
  /// vide refusée) ; un code de parrainage inconnu donne 422
  /// `INVALID_REFERRAL_CODE`, sans création de compte. La suite est celle de
  /// [verifyOTPOrThrow] : jetons enregistrés, nom complété si besoin,
  /// session publiée et marquée comme connexion fraîche.
  Future<AppUser> phoneLogin(
    String phoneNumber, {
    String? firstName,
    String? lastName,
    String? referralCode,
    bool acceptTerms = false,
  }) async {
    final first = firstName?.trim() ?? '';
    final last = lastName?.trim() ?? '';
    final referral = referralCode?.trim() ?? '';
    return _apply(
      await ApiClient.instance.request('POST', '/api/auth/phone-login',
          authenticated: false,
          body: {
            'phoneNumber': phoneNumber,
            'acceptTerms': acceptTerms,
            if (first.isNotEmpty) 'firstName': first,
            if (last.isNotEmpty) 'lastName': last,
            if (referral.isNotEmpty) 'referralCode': referral,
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
