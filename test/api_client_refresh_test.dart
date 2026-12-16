import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/services/auth.dart';

/// Renouvellement du jeton (`POST /api/auth/refresh`) : les jetons ne sont
/// effacés que sur un refus (401 / 422), jamais sur 429, 5xx ou réseau.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  http.Response json(int status, Map<String, dynamic> body) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  http.Response apiError(int status, String code) => json(status, {
        'success': false,
        'error': {'code': code, 'message': 'Erreur $code'},
      });

  /// Client de test : `/api/auth/refresh` répond [refresh], les autres
  /// routes 401 [expiredCode] tant que le jeton d'accès vaut « old ».
  ({ApiClient api, List<String> calls, List<bool> expired}) setUp({
    required FutureOr<http.Response> Function() refresh,
    String expiredCode = 'TOKEN_EXPIRED',
  }) {
    final calls = <String>[];
    final expired = <bool>[];
    final client = MockClient((request) async {
      calls.add(request.url.path);
      if (request.url.path == '/api/auth/refresh') return refresh();
      final auth = request.headers['Authorization'];
      if (auth == 'Bearer new-access') {
        return json(200, {
          'success': true,
          'data': {'id': 'u1'},
        });
      }
      return apiError(401, expiredCode);
    });
    final api = ApiClient.forTesting(client)
      ..accessToken = 'old'
      ..refreshToken = 'refresh-1';
    api.onSessionExpired = () => expired.add(true);
    return (api: api, calls: calls, expired: expired);
  }

  test('jeton expiré : renouvelé puis requête rejouée', () async {
    final t = setUp(
      refresh: () => json(200, {
        'success': true,
        'data': {'accessToken': 'new-access', 'refreshToken': 'refresh-2'},
      }),
    );
    final data = await t.api.request('GET', '/api/auth/me');
    expect(data['id'], 'u1');
    expect(t.api.accessToken, 'new-access');
    expect(t.api.refreshToken, 'refresh-2');
    expect(t.calls, ['/api/auth/me', '/api/auth/refresh', '/api/auth/me']);
    expect(t.expired, isEmpty);
  });

  for (final status in [401, 422]) {
    test('refus du renouvellement ($status) : jetons effacés, session close',
        () async {
      final t = setUp(refresh: () => apiError(status, 'TOKEN_REVOKED'));
      await expectLater(
        t.api.request('GET', '/api/auth/me'),
        throwsA(isA<ApiException>()
            .having((e) => e.code, 'code', 'SESSION_EXPIRED')
            .having((e) => e.statusCode, 'statusCode', 401)),
      );
      expect(t.api.accessToken, isNull);
      expect(t.api.refreshToken, isNull);
      expect(t.expired, [true]);
    });
  }

  for (final status in [429, 500, 502, 503]) {
    test('serveur indisponible ($status) : jetons gardés, pas de rejeu',
        () async {
      final t = setUp(refresh: () => apiError(status, 'RATE_LIMITED'));
      await expectLater(
        t.api.request('GET', '/api/auth/me'),
        throwsA(isA<ApiException>()
            .having((e) => e.code, 'code', 'REFRESH_UNAVAILABLE')
            .having((e) => e.statusCode, 'statusCode', 503)),
      );
      expect(t.api.accessToken, 'old');
      expect(t.api.refreshToken, 'refresh-1');
      expect(t.expired, isEmpty);
      // La requête d'origine n'est pas relancée.
      expect(t.calls, ['/api/auth/me', '/api/auth/refresh']);
    });
  }

  test('erreur réseau : jetons gardés, refreshAccessToken renvoie false',
      () async {
    final t = setUp(
        refresh: () => throw http.ClientException('Connexion impossible'));
    expect(await t.api.refreshAccessToken(), isFalse);
    expect(await t.api.refreshSession(), TokenRefreshResult.unavailable);
    expect(t.api.accessToken, 'old');
    expect(t.api.refreshToken, 'refresh-1');
    expect(t.expired, isEmpty);
  });

  test('MISSING_TOKEN : traité comme une session à renouveler', () async {
    final t = setUp(
      expiredCode: 'MISSING_TOKEN',
      refresh: () => json(200, {
        'success': true,
        'data': {'accessToken': 'new-access', 'refreshToken': 'refresh-2'},
      }),
    );
    final data = await t.api.request('GET', '/api/auth/me');
    expect(data['id'], 'u1');
    expect(t.calls, contains('/api/auth/refresh'));
  });

  test('MISSING_TOKEN sans jeton de rafraîchissement : session expirée',
      () async {
    final t = setUp(
        expiredCode: 'MISSING_TOKEN',
        refresh: () => fail('aucun renouvellement attendu'));
    t.api.refreshToken = null;
    await expectLater(
      t.api.request('GET', '/api/auth/me'),
      throwsA(isA<ApiException>()
          .having((e) => e.code, 'code', 'SESSION_EXPIRED')),
    );
    expect(t.expired, [true]);
    expect(t.calls, ['/api/auth/me']);
  });

  test('session révoquée : pas de renouvellement, session close', () async {
    final t = setUp(
        expiredCode: 'TOKEN_REVOKED',
        refresh: () => fail('aucun renouvellement attendu'));
    await expectLater(
      t.api.request('GET', '/api/auth/me'),
      throwsA(isA<ApiException>()
          .having((e) => e.code, 'code', 'TOKEN_REVOKED')),
    );
    expect(t.expired, [true]);
  });

  test('requêtes simultanées : un seul renouvellement', () async {
    var refreshes = 0;
    final t = setUp(refresh: () async {
      refreshes++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return json(200, {
        'success': true,
        'data': {'accessToken': 'new-access', 'refreshToken': 'refresh-2'},
      });
    });
    final results = await Future.wait([
      t.api.request('GET', '/api/auth/me'),
      t.api.request('GET', '/api/auth/me'),
      t.api.request('GET', '/api/auth/me'),
    ]);
    expect(results.map((r) => r['id']), ['u1', 'u1', 'u1']);
    expect(refreshes, 1);
  });

  group('restauration de session', () {
    test('seul un vrai refus de session vide la session', () {
      bool invalid(int status, String? code) => AuthService
          .isInvalidSessionError(ApiException('x', status, code));
      expect(invalid(401, 'SESSION_EXPIRED'), isTrue);
      expect(invalid(401, 'TOKEN_REVOKED'), isTrue);
      expect(invalid(401, 'UNAUTHORIZED'), isTrue);
      expect(invalid(401, 'MISSING_TOKEN'), isTrue);
      // Renouvellement impossible (réseau, 429, 5xx) : session gardée.
      expect(invalid(503, 'REFRESH_UNAVAILABLE'), isFalse);
      expect(invalid(500, null), isFalse);
      // 401 sans code de l'API (proxy) : session gardée.
      expect(invalid(401, null), isFalse);
    });
  });
}
