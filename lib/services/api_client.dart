import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Fichier à envoyer dans une requête multipart.
class UploadFile {
  final String field;
  final List<int> bytes;
  final String filename;
  const UploadFile(this.field, this.bytes, this.filename);
}

/// Client unique de l'API Moovi.
///
/// Aucune clé de service tierce n'est embarquée dans l'application : Google
/// Maps (Places / Routes) et PawaPay sont appelés par l'API, qui
/// détient les clés dans son fichier `.env`. L'URL par défaut est celle de
/// l'API de production (HTTPS) ; Socket.IO utilise la même origine (wss).
/// En développement, elle reste surchargeable au build, par exemple
/// `--dart-define=MOOVI_API_URL=http://10.0.2.2:5000` (émulateur Android,
/// HTTP autorisé uniquement dans la variante debug).
class ApiClient {
  ApiClient._([http.Client? client]) : _http = client ?? http.Client();
  static final instance = ApiClient._();

  /// Client isolé pour les tests (requêtes simulées avec `MockClient`).
  @visibleForTesting
  factory ApiClient.forTesting(http.Client client) => ApiClient._(client);

  static const baseUrl = String.fromEnvironment('MOOVI_API_URL',
      defaultValue: 'https://api.mooviride.com');

  static const _accessKey = 'moovi_access_token';
  static const _refreshKey = 'moovi_refresh_token';
  static const _storage = FlutterSecureStorage();

  http.Client _http;

  /// Remplace le client HTTP, y compris celui de [instance] utilisé par les
  /// écrans (tests de widgets : requêtes simulées avec `MockClient`).
  @visibleForTesting
  set httpClient(http.Client client) => _http = client;

  String? accessToken;
  String? refreshToken;

  /// Appelé quand la session ne peut plus être rafraîchie (déconnexion forcée).
  void Function()? onSessionExpired;

  Future<TokenRefreshResult>? _refreshing;

  // ---------------------------------------------------------------------------
  // Jetons
  // ---------------------------------------------------------------------------

  Future<void> loadTokens() async {
    try {
      accessToken = await _storage.read(key: _accessKey);
      refreshToken = await _storage.read(key: _refreshKey);
    } catch (_) {
      accessToken = null;
      refreshToken = null;
    }
  }

  Future<void> saveTokens({String? access, String? refresh}) async {
    if (access != null) accessToken = access;
    if (refresh != null) refreshToken = refresh;
    try {
      if (accessToken != null) {
        await _storage.write(key: _accessKey, value: accessToken);
      }
      if (refreshToken != null) {
        await _storage.write(key: _refreshKey, value: refreshToken);
      }
    } catch (_) {
      // Le stockage sécurisé est optionnel : la session reste valable en mémoire.
    }
  }

  Future<void> clearTokens() async {
    accessToken = null;
    refreshToken = null;
    try {
      await _storage.delete(key: _accessKey);
      await _storage.delete(key: _refreshKey);
    } catch (_) {}
  }

  /// En-têtes d'authentification (ex. pour `Image.network` sur un fichier protégé).
  Map<String, String> get authHeaders =>
      accessToken == null ? const {} : {'Authorization': 'Bearer $accessToken'};

  Uri uri(String path, [Map<String, dynamic>? query]) {
    final cleanQuery = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) cleanQuery[k] = '$v';
    });
    return Uri.parse('${baseUrl.replaceFirst(RegExp(r'/$'), '')}$path')
        .replace(queryParameters: cleanQuery.isEmpty ? null : cleanQuery);
  }

  // ---------------------------------------------------------------------------
  // Requêtes JSON
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body,
      Map<String, dynamic>? query,
      bool authenticated = true}) {
    return _withRefresh(authenticated, () async {
      final request = http.Request(method, uri(path, query));
      request.headers['Accept'] = 'application/json';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      if (authenticated && accessToken != null) {
        request.headers['Authorization'] = 'Bearer $accessToken';
      }
      return _http.send(request).timeout(const Duration(seconds: 25));
    });
  }

  /// Envoi multipart (champs texte + fichiers), avec progression optionnelle.
  Future<Map<String, dynamic>> upload(
    String path, {
    Map<String, String> fields = const {},
    List<UploadFile> files = const [],
    String method = 'POST',
    void Function(double progress)? onProgress,
  }) {
    return _withRefresh(true, () async {
      final multipart = http.MultipartRequest(method, uri(path));
      multipart.fields.addAll(fields);
      for (final f in files) {
        multipart.files.add(
            http.MultipartFile.fromBytes(f.field, f.bytes, filename: f.filename));
      }
      final total = multipart.contentLength;
      var sent = 0;
      final byteStream = multipart.finalize().transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (chunk, sink) {
            sent += chunk.length;
            if (onProgress != null && total > 0) onProgress(sent / total);
            sink.add(chunk);
          },
        ),
      );
      final streamed = http.StreamedRequest(method, multipart.url)
        ..headers.addAll(multipart.headers)
        ..contentLength = total;
      streamed.headers['Accept'] = 'application/json';
      if (accessToken != null) {
        streamed.headers['Authorization'] = 'Bearer $accessToken';
      }
      final responseFuture = _http.send(streamed);
      await byteStream.pipe(streamed.sink);
      return responseFuture.timeout(const Duration(seconds: 120));
    });
  }

  // ---------------------------------------------------------------------------
  // Interne
  // ---------------------------------------------------------------------------

  /// Codes 401 qui justifient un renouvellement du jeton d'accès
  /// (`MISSING_TOKEN` : requête partie sans jeton, ex. pendant un
  /// renouvellement concurrent).
  static const _renewableCodes = {'TOKEN_EXPIRED', 'INVALID_TOKEN', 'MISSING_TOKEN'};

  /// Codes 401 d'une session fermée côté serveur (déconnexion, compte
  /// supprimé ou désactivé) : inutile de renouveler le jeton.
  static const _closedSessionCodes = {'TOKEN_REVOKED', 'UNAUTHORIZED'};

  Future<Map<String, dynamic>> _withRefresh(
    bool authenticated,
    Future<http.StreamedResponse> Function() send,
  ) async {
    final usedToken = accessToken;
    var response = await send();
    if (!authenticated || response.statusCode != 401) {
      return _parse(response.statusCode, await response.stream.bytesToString());
    }

    var raw = await response.stream.bytesToString();
    final code = _errorCode(raw);
    if (_renewableCodes.contains(code)) {
      final current = accessToken;
      if (current != null && current != usedToken) {
        // Jeton déjà renouvelé par une requête concurrente : on rejoue.
        response = await send();
      } else {
        switch (await refreshSession()) {
          case TokenRefreshResult.refreshed:
            response = await send();
          case TokenRefreshResult.rejected:
            onSessionExpired?.call();
            throw const ApiException(
                'Votre session a expiré. Veuillez vous reconnecter.',
                401,
                'SESSION_EXPIRED');
          case TokenRefreshResult.unavailable:
            // 429, 5xx ou réseau : la session reste ouverte (jetons gardés),
            // la requête d'origine n'est pas rejouée.
            throw const ApiException(
                'Impossible de renouveler votre session pour le moment. '
                    'Vérifiez votre connexion et réessayez.',
                503,
                'REFRESH_UNAVAILABLE');
        }
      }
      raw = await response.stream.bytesToString();
      if (response.statusCode != 401) return _parse(response.statusCode, raw);
    }
    final finalCode = _errorCode(raw);
    if (_closedSessionCodes.contains(finalCode) ||
        (finalCode == 'MISSING_TOKEN' && refreshToken == null)) {
      onSessionExpired?.call();
    }
    return _parse(401, raw);
  }

  String? _errorCode(String raw) {
    final json = _decode(raw);
    final error = json['error'];
    return (error is Map ? error['code'] : json['code'])?.toString();
  }

  /// Renouvelle le jeton d'accès (utilisé aussi par la connexion temps réel).
  /// Renvoie true seulement si un nouveau jeton a été obtenu.
  Future<bool> refreshAccessToken() async =>
      await refreshSession() == TokenRefreshResult.refreshed;

  /// Renouvelle la session (`POST /api/auth/refresh`, un seul appel à la fois).
  ///
  /// Les jetons ne sont effacés que si l'API refuse le jeton de
  /// rafraîchissement (401 ou 422) : [TokenRefreshResult.rejected]. Sur 429,
  /// 5xx, réponse inattendue ou erreur réseau, ils sont conservés :
  /// [TokenRefreshResult.unavailable], on réessaiera plus tard.
  Future<TokenRefreshResult> refreshSession() {
    if (refreshToken == null) return Future.value(TokenRefreshResult.rejected);
    final pending = _refreshing ??= _doRefresh();
    return pending.whenComplete(() {
      if (identical(_refreshing, pending)) _refreshing = null;
    });
  }

  Future<TokenRefreshResult> _doRefresh() async {
    final http.StreamedResponse response;
    final String raw;
    try {
      final request = http.Request('POST', uri('/api/auth/refresh'))
        ..headers['Accept'] = 'application/json'
        ..headers['Authorization'] = 'Bearer $refreshToken';
      response = await _http.send(request).timeout(const Duration(seconds: 20));
      raw = await response.stream.bytesToString();
    } catch (_) {
      // Réseau indisponible : on conserve les jetons pour réessayer plus tard.
      return TokenRefreshResult.unavailable;
    }
    final data = _decode(raw)['data'];
    if (response.statusCode == 200 &&
        data is Map &&
        data['accessToken'] != null) {
      // Le backend fait tourner le jeton de rafraîchissement : l'ancien est
      // révoqué, il faut impérativement conserver le nouveau.
      await saveTokens(
        access: data['accessToken'].toString(),
        refresh: data['refreshToken']?.toString(),
      );
      return TokenRefreshResult.refreshed;
    }
    if (response.statusCode == 401 || response.statusCode == 422) {
      // Jeton de rafraîchissement expiré, révoqué ou invalide.
      await clearTokens();
      return TokenRefreshResult.rejected;
    }
    return TokenRefreshResult.unavailable;
  }

  Map<String, dynamic> _decode(String raw) {
    if (raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Map<String, dynamic> _parse(int statusCode, String raw) {
    final json = _decode(raw);
    if (statusCode < 200 || statusCode >= 300 || json['success'] == false) {
      final error = json['error'];
      final message = (error is Map ? error['message'] : null) ??
          json['message'] ??
          'Erreur serveur ($statusCode)';
      final code = (error is Map ? error['code'] : null) ?? json['code'];
      final details = error is Map && error['details'] is Map
          ? Map<String, dynamic>.from(error['details'] as Map)
          : null;
      throw ApiException(
          message.toString(), statusCode, code?.toString(), details);
    }
    final data = json['data'];
    final result =
        data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    if (json['message'] != null && !result.containsKey('message')) {
      result['message'] = json['message'];
    }
    return result;
  }
}

/// Issue d'un renouvellement de session ([ApiClient.refreshSession]).
enum TokenRefreshResult {
  /// Nouveau jeton d'accès obtenu.
  refreshed,

  /// Jeton de rafraîchissement refusé (401 / 422) : jetons effacés, la
  /// session est terminée.
  rejected,

  /// Serveur ou réseau indisponible (429, 5xx, délai dépassé) : jetons
  /// conservés, nouvel essai plus tard.
  unavailable,
}

class ApiException implements Exception {
  final String message;
  final int statusCode;
  final String? code;
  final Map<String, dynamic>? details;
  const ApiException(this.message, this.statusCode, this.code, [this.details]);
  @override
  String toString() => message;
}

/// Flux qui interroge l'API à intervalle régulier (remplace les
/// `snapshots()` Firestore). L'interrogation s'arrête dès que plus personne
/// n'écoute le flux.
Stream<T> pollApi<T>(Future<T> Function() fetch,
    {Duration interval = const Duration(seconds: 4)}) {
  late StreamController<T> controller;
  Timer? timer;
  var busy = false;

  Future<void> tick() async {
    if (busy || controller.isClosed) return;
    busy = true;
    try {
      final value = await fetch();
      if (!controller.isClosed) controller.add(value);
    } catch (e, st) {
      if (!controller.isClosed) controller.addError(e, st);
    } finally {
      busy = false;
    }
  }

  controller = StreamController<T>(
    onListen: () {
      tick();
      timer = Timer.periodic(interval, (_) => tick());
    },
    onCancel: () {
      timer?.cancel();
      // Ne pas renvoyer ce Future : il n'aboutit qu'une fois l'annulation
      // terminée, et `await subscription.cancel()` ne rendrait jamais la main.
      unawaited(controller.close());
    },
  );
  return controller.stream;
}

/// Lit un nombre (int/double/chaîne) renvoyé par l'API.
num? asNum(dynamic value) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value);
  return null;
}

/// Lit une date ISO 8601 renvoyée par l'API (UTC sans fuseau côté serveur).
DateTime? asDate(dynamic value) {
  if (value is! String || value.isEmpty) return null;
  final hasZone =
      value.endsWith('Z') || RegExp(r'[+-]\d\d:\d\d$').hasMatch(value);
  return DateTime.tryParse(hasZone ? value : '${value}Z')?.toLocal();
}

/// Message lisible pour l'utilisateur à partir d'une erreur quelconque.
String errorMessage(Object error) {
  if (error is ApiException) return _apiErrorMessage(error);
  if (error is TimeoutException) {
    return 'Le serveur Moovi ne répond pas. Vérifiez votre connexion.';
  }
  return 'Connexion au serveur Moovi impossible. Vérifiez votre réseau.';
}

/// Messages en français des erreurs métier dont le libellé serveur manque de
/// contexte (date locale de la course, pays pris en charge).
String _apiErrorMessage(ApiException e) {
  final details = e.details;
  String two(int v) => v.toString().padLeft(2, '0');
  String? scheduled() {
    final at = asDate(details?['scheduledAt']);
    return at == null
        ? null
        : '${two(at.day)}/${two(at.month)} à ${two(at.hour)}:${two(at.minute)}';
  }

  switch (e.code) {
    case 'RIDE_NOT_DUE': // 409 : arrivée / démarrage trop tôt
      final at = scheduled();
      return '${at == null ? 'Course programmée' : 'Course prévue le $at'} : '
          'vous pourrez signaler votre arrivée et démarrer la course '
          'à l\'approche de l\'heure prévue.';
    case 'SCHEDULED_RIDE_EXISTS': // 409 : une seule course programmée
      final at = scheduled();
      return 'Vous avez déjà une course programmée'
          '${at == null ? '' : ' le $at'}. '
          'Annulez-la pour en programmer une autre.';
    case 'INVALID_PHONE': // 422, details.reason = UNSUPPORTED_COUNTRY
      if (details?['reason'] == 'UNSUPPORTED_COUNTRY') {
        final codes = details?['supportedDialCodes'];
        return 'Ce pays n\'est pas encore pris en charge par Moovi.'
            '${codes is List && codes.isNotEmpty ? ' Indicatifs acceptés : ${codes.join(', ')}.' : ''}';
      }
  }
  return e.message;
}
