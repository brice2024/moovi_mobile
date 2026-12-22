import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/driver_presence.dart';
import '../services/realtime_service.dart';
import '../services/session.dart';
import 'notifications_page.dart';
import 'referral_page.dart';
import 'ride_chat_page.dart';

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

  /// Point d'extension pour les écrans de course : renvoie `true` si la
  /// notification a été prise en charge (navigation faite ou lancée), sinon
  /// la liste des notifications s'ouvre. Affecté au démarrage par
  /// `DriverPresence.init` (course active du chauffeur).
  bool Function(String? type, String? rideId)? rideRouteHandler;

  /// Vrai une fois l'`AuthWrapper` affiché (après le splash) : avant, une
  /// ouverture demandée (application lancée par une notification) est mise
  /// en attente pour ne pas être recouverte par la navigation du splash.
  bool _ready = false;
  _PendingOpen? _pending;
  final _readyCompleter = Completer<void>();

  /// Se termine quand l'`AuthWrapper` est affiché ([markReady]) : un écran
  /// ouvert avant serait recouvert par la navigation du splash.
  Future<void> get ready => _readyCompleter.future;

  void init() {
    _sub ??=
        RealtimeService.instance.on(const {'notification:new'}).listen(_show);
  }

  /// Appelé par l'AuthWrapper après sa première image.
  void markReady() {
    _ready = true;
    if (!_readyCompleter.isCompleted) _readyCompleter.complete();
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
    // Zone d'affluence : l'espace chauffeur montre la zone et « Y aller ».
    if (type == 'demand_zone') {
      DriverPresence.instance.openDriverSpace();
      return;
    }
    // Nouveau message : ouvrir directement la discussion de la course.
    if (type == 'ride_message' && rideId != null) {
      unawaited(_openChat(rideId));
      return;
    }
    // Parrainage : page « Parraine tes amis » (progression, course gratuite).
    if (referralNotificationTypes.contains(type)) {
      navigatorKey.currentState
          ?.push(MaterialPageRoute(builder: (_) => const ReferralPage()));
      return;
    }
    if (rideRouteHandler?.call(type, rideId) ?? false) return;
    openNotificationsList();
  }

  /// Ouvre la liste des notifications.
  void openNotificationsList() {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
  }

  /// Ouvre la discussion d'une course depuis une notification `ride_message`.
  /// L'interlocuteur est le chauffeur pour le passager, et le passager pour
  /// le chauffeur. En cas d'échec (course introuvable, réseau), la liste des
  /// notifications s'ouvre à la place.
  Future<void> _openChat(String rideId) async {
    Map<String, dynamic> ride;
    try {
      final data =
          await ApiClient.instance.request('GET', '/api/rides/$rideId');
      final raw = data['ride'] is Map ? data['ride'] : data;
      ride = Map<String, dynamic>.from(raw as Map);
    } catch (_) {
      openNotificationsList();
      return;
    }
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    final me = AppSession.instance.currentUser?.id;
    final iAmDriver = me != null && ride['driverUserId']?.toString() == me;
    String? field(String key) => ride[key]?.toString();
    nav.push(MaterialPageRoute(
      builder: (_) => iAmDriver
          ? RideChatPage(
              rideId: rideId,
              otherName: field('clientName') ?? 'Passager',
              otherPhotoUrl: field('clientPhotoUrl'),
              otherUserId: field('clientUserId'),
              otherPhone: field('clientPhone'),
            )
          : RideChatPage(
              rideId: rideId,
              otherName: field('driverName') ?? 'Votre chauffeur',
              otherPhotoUrl: field('driverPhotoUrl'),
              otherUserId: field('driverUserId'),
              otherPhone: field('driverPhone'),
            ),
    ));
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
