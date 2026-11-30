import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/realtime_service.dart';
import '../services/session.dart';
import 'notifications_page.dart';

/// Affiche un bandeau dans l'application à chaque `notification:new` reçu
/// par Socket.IO (nouvelle offre, message, paiement, document validé…), et
/// centralise l'ouverture d'une notification (bandeau, notification locale,
/// push FCM) via [open].
class InAppNotifications {
  InAppNotifications._();
  static final instance = InAppNotifications._();

  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<RealtimeEvent>? _sub;

  /// Point d'extension pour les écrans de course (suivi passager, course
  /// active chauffeur…) : renvoie `true` si la notification a été prise en
  /// charge (navigation faite), sinon la liste des notifications s'ouvre.
  bool Function(String? type, String? rideId)? rideRouteHandler;

  /// Vrai une fois l'`AuthWrapper` affiché (après le splash) : avant, une
  /// ouverture demandée (application lancée par une notification) est mise
  /// en attente pour ne pas être recouverte par la navigation du splash.
  bool _ready = false;
  _PendingOpen? _pending;

  void init() {
    _sub ??= RealtimeService.instance
        .on(const {'notification:new'}).listen(_show);
  }

  /// Appelé par l'AuthWrapper après sa première image.
  void markReady() {
    _ready = true;
    final pending = _pending;
    _pending = null;
    if (pending != null) {
      open(type: pending.type, rideId: pending.rideId, title: pending.title);
    }
  }

  /// Ouvre l'écran correspondant à une notification.
  void open({String? type, String? rideId, String? title}) {
    if (!_ready) {
      _pending = _PendingOpen(type, rideId, title);
      return;
    }
    // Déconnecté : l'écran de connexion reste affiché.
    if (AppSession.instance.currentUser == null) return;
    // Nouvelle course (chauffeur) : l'application revient simplement au
    // premier plan, sur la liste des courses déjà affichée.
    if (type == 'ride_new') return;
    if (rideRouteHandler?.call(type, rideId) ?? false) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
  }

  void _show(RealtimeEvent e) {
    final payload = e.data['payload'];
    final rideId = payload is Map ? payload['rideId']?.toString() : null;
    final type = e.data['type']?.toString();
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    final title = e.data['title']?.toString() ?? 'Moovi';
    final body = e.data['body']?.toString() ?? '';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (body.isNotEmpty)
              Text(body, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ),
        action: SnackBarAction(
          label: 'Voir',
          onPressed: () => open(type: type, rideId: rideId, title: title),
        ),
      ));
  }
}

class _PendingOpen {
  final String? type;
  final String? rideId;
  final String? title;
  const _PendingOpen(this.type, this.rideId, this.title);
}
