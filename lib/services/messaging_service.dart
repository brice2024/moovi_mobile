import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'realtime_service.dart';
import 'session.dart';

/// Notifications de l'utilisateur, via l'API Moovi + Socket.IO.
///
/// (La messagerie de course a été retirée de l'application.)
class MessagingService {
  MessagingService._();
  static final instance = MessagingService._();

  final _api = ApiClient.instance;

  // ───────────────────────────────────────────────────────────────────────
  // NOTIFICATIONS (`/api/notifications`, événement `notification:new`)
  // ───────────────────────────────────────────────────────────────────────

  /// Nombre de notifications non lues, tenu à jour en temps réel.
  final ValueNotifier<int> unreadCount = ValueNotifier(0);

  StreamSubscription<RealtimeEvent>? _notifSub;
  StreamSubscription<AppUser?>? _sessionSub;

  /// À appeler au démarrage : suit le compteur de non-lues.
  void init() {
    _notifSub ??= RealtimeService.instance
        .on(const {'notification:new', 'realtime:connected'}).listen((e) {
      if (e.name == 'notification:new') {
        unreadCount.value = unreadCount.value + 1;
      } else {
        refreshUnreadCount();
      }
    });
    _sessionSub ??= AppSession.instance.changes.listen((user) {
      if (user == null) {
        unreadCount.value = 0;
      } else {
        refreshUnreadCount();
      }
    });
    if (AppSession.instance.currentUser != null) refreshUnreadCount();
  }

  Future<void> refreshUnreadCount() async {
    try {
      final data = await _api.request('GET', '/api/notifications',
          query: {'perPage': 1, 'unreadOnly': 'true'});
      unreadCount.value = asNum(data['unreadCount'])?.toInt() ?? 0;
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getNotifications({int perPage = 50}) async {
    final data = await _api
        .request('GET', '/api/notifications', query: {'perPage': perPage});
    unreadCount.value = asNum(data['unreadCount'])?.toInt() ?? unreadCount.value;
    return _list(data['notifications']);
  }

  /// Liste des notifications : une nouvelle notification apparaît en tête
  /// dès sa réception.
  Stream<List<Map<String, dynamic>>> notificationsStream() =>
      liveApi<List<Map<String, dynamic>>>(
        getNotifications,
        events: const {'notification:new'},
        onEvent: (e, last) {
          final id = e.data['id']?.toString();
          final list = last ?? const <Map<String, dynamic>>[];
          if (list.any((n) => n['id']?.toString() == id)) return list;
          return [e.data, ...list];
        },
        fallback: const Duration(seconds: 15),
        safety: const Duration(seconds: 90),
      );

  Future<void> markRead(dynamic notificationId) async {
    await _api.request('POST', '/api/notifications/$notificationId/read');
    if (unreadCount.value > 0) unreadCount.value = unreadCount.value - 1;
  }

  Future<void> markAllRead() async {
    await _api.request('POST', '/api/notifications/read-all');
    unreadCount.value = 0;
  }

  List<Map<String, dynamic>> _list(dynamic value) => (value as List? ?? const [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
}
