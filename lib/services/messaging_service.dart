import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'realtime_service.dart';
import 'session.dart';

/// Notifications de l'utilisateur et discussion de course (passager ↔
/// chauffeur), via l'API Moovi + Socket.IO.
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

  Future<List<Map<String, dynamic>>> getNotifications(
      {int perPage = 50}) async {
    final data = await _api
        .request('GET', '/api/notifications', query: {'perPage': perPage});
    unreadCount.value =
        asNum(data['unreadCount'])?.toInt() ?? unreadCount.value;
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

  // ───────────────────────────────────────────────────────────────────────
  // DISCUSSION DE COURSE (`/api/rides/<id>/messages`, événement `ride:message`)
  // ───────────────────────────────────────────────────────────────────────

  /// Messages de la course, du plus ancien au plus récent.
  Future<List<RideChatMessage>> getMessages(String rideId) async {
    final data = await _api.request('GET', '/api/rides/$rideId/messages');
    return [
      for (final raw
          in (data['messages'] as List? ?? const []).whereType<Map>())
        RideChatMessage.fromJson(Map<String, dynamic>.from(raw),
            rideId: rideId),
    ];
  }

  /// Discussion en direct : chaque `ride:message` de la course est ajouté
  /// sans requête ; la liste est rechargée à la reconnexion du socket et,
  /// par sécurité, toutes les 30 s (6 s si le socket est coupé).
  Stream<List<RideChatMessage>> messagesStream(String rideId) =>
      liveApi<List<RideChatMessage>>(
        () => getMessages(rideId),
        rideId: rideId,
        events: const {'ride:message'},
        where: (e) => e.rideId == rideId,
        onEvent: (e, last) {
          final message = _chatMessageOf(e, rideId);
          if (message == null || last == null) return null;
          if (last.any((m) => m.id == message.id)) return last;
          return [...last, message];
        },
        fallback: const Duration(seconds: 6),
        safety: const Duration(seconds: 30),
      );

  /// Messages reçus de l'autre participant, en direct (badge « non lu »).
  Stream<RideChatMessage> incomingMessages(String rideId) {
    final rt = RealtimeService.instance;
    StreamSubscription<RealtimeEvent>? sub;
    late final StreamController<RideChatMessage> controller;
    controller = StreamController<RideChatMessage>(
      onListen: () {
        rt.joinRide(rideId);
        sub = rt.on(const {'ride:message'}).listen((e) {
          if (e.rideId != rideId) return;
          final message = _chatMessageOf(e, rideId);
          if (message != null && !message.isMine) controller.add(message);
        });
      },
      onCancel: () async {
        await sub?.cancel();
        rt.leaveRide(rideId);
      },
    );
    return controller.stream;
  }

  /// La discussion est-elle ouverte ? Suit le statut de la course (ouverte
  /// pendant `accepted`, `driver_arrived` et `in_progress`).
  Stream<bool> chatOpenStream(String rideId) => liveApi<bool>(
        () async {
          final ride = await _api.request('GET', '/api/rides/$rideId');
          return isRideChatOpen(ride['status']?.toString());
        },
        rideId: rideId,
        events: const {
          'ride:status_changed',
          'ride:cancelled',
          'ride:expired',
        },
        where: (e) => e.rideId == rideId,
        onEvent: (e, last) {
          final status = e.data['status']?.toString();
          return status == null ? null : isRideChatOpen(status);
        },
        fallback: const Duration(seconds: 15),
        safety: const Duration(seconds: 60),
      );

  /// Envoie un message (1 à [kRideChatMaxLength] caractères). Lève
  /// [ApiException] : 409 `CHAT_CLOSED` hors course en cours, 403 `BLOCKED`
  /// si l'un des deux a bloqué l'autre.
  Future<RideChatMessage> sendMessage(String rideId, String content) async {
    final text = content.trim();
    if (text.isEmpty || text.length > kRideChatMaxLength) {
      throw const ApiException(
          'Le message doit faire entre 1 et 1000 caractères.',
          422,
          'INVALID_MESSAGE');
    }
    final data = await _api.request('POST', '/api/rides/$rideId/messages',
        body: {'content': text});
    final raw = data['message'];
    if (raw is Map) {
      return RideChatMessage.fromJson(Map<String, dynamic>.from(raw),
          rideId: rideId);
    }
    return RideChatMessage(
      id: '',
      rideId: rideId,
      senderId: AppSession.instance.currentUser?.id ?? '',
      senderRole: '',
      content: text,
      createdAt: DateTime.now(),
    );
  }

  /// Signale un message de la discussion.
  Future<void> reportMessage(String rideId, String messageId,
      {required String reason}) async {
    await _api.request('POST', '/api/rides/$rideId/messages/$messageId/report',
        body: {'reason': reason});
  }

  /// Signale un utilisateur (éventuellement dans le cadre d'une course).
  Future<void> reportUser(String userId,
      {required String reason, String? rideId}) async {
    await _api.request('POST', '/api/users/$userId/report', body: {
      'reason': reason,
      if (rideId != null) 'rideId': rideId,
    });
  }

  /// Bloque un utilisateur : plus aucun message échangé avec lui.
  Future<void> blockUser(String userId) async {
    await _api.request('POST', '/api/users/$userId/block');
  }

  Future<void> unblockUser(String userId) async {
    await _api.request('DELETE', '/api/users/$userId/block');
  }

  /// Utilisateurs bloqués par l'utilisateur connecté.
  Future<List<Map<String, dynamic>>> getBlockedUsers() async {
    final data = await _api.request('GET', '/api/users/me/blocks');
    return _list(data['users']);
  }

  /// L'utilisateur [userId] fait-il partie des utilisateurs bloqués ?
  Future<bool> isBlocked(String userId) async {
    final users = await getBlockedUsers();
    return users.any((u) =>
        (u['id'] ?? u['userId'] ?? u['blockedUserId'])?.toString() == userId);
  }

  RideChatMessage? _chatMessageOf(RealtimeEvent e, String rideId) {
    final raw = e.data['message'];
    if (raw is! Map) return null;
    final message = RideChatMessage.fromJson(Map<String, dynamic>.from(raw),
        rideId: rideId);
    return message.id.isEmpty ? null : message;
  }

  List<Map<String, dynamic>> _list(dynamic value) =>
      (value as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
}

/// Longueur maximale d'un message de discussion.
const int kRideChatMaxLength = 1000;

/// Statuts de course pendant lesquels la discussion est ouverte.
const Set<String> kRideChatOpenStatuses = {
  'accepted',
  'driver_arrived',
  'in_progress',
};

bool isRideChatOpen(String? status) => kRideChatOpenStatuses.contains(status);

/// Message de la discussion d'une course.
class RideChatMessage {
  const RideChatMessage({
    required this.id,
    required this.rideId,
    required this.senderId,
    required this.senderRole,
    required this.content,
    this.createdAt,
  });

  final String id;
  final String rideId;

  /// Identifiant utilisateur de l'expéditeur.
  final String senderId;

  /// « passenger » ou « driver ».
  final String senderRole;
  final String content;
  final DateTime? createdAt;

  factory RideChatMessage.fromJson(Map<String, dynamic> json,
          {String? rideId}) =>
      RideChatMessage(
        id: json['id']?.toString() ?? '',
        rideId: json['rideId']?.toString() ?? rideId ?? '',
        senderId: json['senderId']?.toString() ?? '',
        senderRole: json['senderRole']?.toString() ?? '',
        content: json['content']?.toString() ?? '',
        createdAt: asDate(json['createdAt']),
      );

  /// Message envoyé par l'utilisateur connecté.
  bool get isMine {
    final me = AppSession.instance.currentUser?.id;
    return me != null && me.isNotEmpty && senderId == me;
  }
}
