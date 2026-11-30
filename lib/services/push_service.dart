import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';
import '../widgets/in_app_notifications.dart';
import 'api_client.dart';
import 'local_notifications.dart';
import 'realtime_service.dart';
import 'session.dart';

/// Message FCM reçu application en arrière-plan ou fermée (isolat séparé).
///
/// Un message avec un bloc `notification` est affiché par le système (canal
/// `moovi_events`, voir le manifeste) : rien à faire. Un message « data »
/// seul est affiché ici via les notifications locales.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (message.notification != null) return;
  if (message.data['title'] == null && message.data['body'] == null) return;
  await LocalNotifications.showInBackground(
      MooviNotification.fromPushData(message.data));
}

/// Notifications push (Firebase Cloud Messaging).
///
/// Firebase n'est utilisé que pour la messagerie : données et
/// authentification passent par l'API Moovi. Le jeton FCM est enregistré
/// auprès de l'API (`POST /api/users/me/device-token`) après la connexion et
/// à chaque renouvellement ; il est supprimé à la déconnexion (le prochain
/// compte connecté sur l'appareil obtiendra un nouveau jeton).
///
/// On garde volontairement le jeton d'enregistrement FCM classique
/// (`getToken` / `onTokenRefresh` / `deleteToken`, dépréciés depuis
/// firebase_messaging 17 au profit des FID) : c'est la cible attendue par
/// l'envoi FCM HTTP v1 / firebase-admin côté API (`message.token`).
class PushService {
  PushService._();
  static final instance = PushService._();

  bool _available = false;
  String? _token;

  /// `<id utilisateur>|<jeton>` déjà enregistré auprès de l'API.
  String? _registered;
  bool _registering = false;
  bool _registerAgain = false;
  bool _permissionAsked = false;

  StreamSubscription<AppUser?>? _sessionSub;
  final _subs = <StreamSubscription<dynamic>>[];

  /// Firebase initialisé (faux sur une plateforme non configurée).
  bool get available => _available;

  /// Jeton FCM courant de l'appareil (null tant qu'il n'est pas connu).
  String? get token => _token;

  /// À appeler dans `main()` avant `runApp`.
  Future<void> initFirebase() async {
    if (_available) return;
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      _available = true;
    } catch (e) {
      debugPrint('Push : Firebase indisponible ($e)');
    }
  }

  /// À appeler après la restauration de session et
  /// `LocalNotifications.init()`.
  void init() {
    if (_sessionSub != null) return;
    _sessionSub = AppSession.instance.changes.listen((user) {
      if (user != null) {
        unawaited(_onLogin());
      } else {
        unawaited(_onLogout());
      }
    });
    if (_available) {
      final messaging = FirebaseMessaging.instance;
      _subs
        ..add(FirebaseMessaging.onMessage.listen(_onForegroundMessage))
        ..add(FirebaseMessaging.onMessageOpenedApp.listen(_onOpened))
        // ignore: deprecated_member_use
        ..add(messaging.onTokenRefresh.listen((token) {
          _token = token;
          unawaited(_register());
        }))
        // Réseau / session de retour : nouvelle tentative si besoin.
        ..add(RealtimeService.instance
            .on(const {'realtime:connected'}).listen((_) => _register()));
      // Application lancée par un appui sur un push.
      unawaited(messaging.getInitialMessage().then((m) {
        if (m != null) _onOpened(m);
      }).catchError((_) {}));
    }
    if (AppSession.instance.currentUser != null) unawaited(_onLogin());
  }

  Future<void> _onLogin() async {
    if (!_permissionAsked) {
      _permissionAsked = true;
      try {
        // Android 13+ (POST_NOTIFICATIONS) et iOS : une seule demande système.
        if (_available) {
          await FirebaseMessaging.instance.requestPermission();
        } else {
          await LocalNotifications.instance.requestPermission();
        }
      } catch (e) {
        debugPrint('Push : autorisation non obtenue ($e)');
      }
    }
    await _register();
  }

  /// Enregistre le jeton auprès de l'API (une fois par utilisateur et jeton).
  Future<void> _register() async {
    if (!_available) return;
    if (_registering) {
      _registerAgain = true;
      return;
    }
    _registering = true;
    try {
      do {
        _registerAgain = false;
        final user = AppSession.instance.currentUser;
        if (user == null || ApiClient.instance.accessToken == null) return;
        // ignore: deprecated_member_use
        final token = _token ??= await FirebaseMessaging.instance.getToken();
        if (token == null) return;
        final key = '${user.id}|$token';
        if (_registered == key) continue;
        await ApiClient.instance.request(
          'POST',
          '/api/users/me/device-token',
          body: {'token': token, 'platform': _platform},
        );
        _registered = key;
      } while (_registerAgain);
    } catch (e) {
      // Hors ligne, APNs pas encore prêt (iOS)… : nouvel essai à la
      // prochaine reconnexion temps réel ou au prochain renouvellement.
      debugPrint('Push : enregistrement du jeton impossible ($e)');
    } finally {
      _registering = false;
    }
  }

  /// Déconnexion (volontaire ou session expirée) : le jeton est invalidé
  /// pour que l'appareil ne reçoive plus les push de l'ancien compte.
  Future<void> _onLogout() async {
    final hadToken = _token != null || _registered != null;
    _registered = null;
    _token = null;
    if (!_available || !hadToken) return;
    try {
      // ignore: deprecated_member_use
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('Push : suppression du jeton impossible ($e)');
    }
  }

  static String get _platform => switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'ios',
        _ => 'android',
      };

  MooviNotification _content(RemoteMessage m) => MooviNotification.fromPushData(
        m.data,
        title: m.notification?.title,
        body: m.notification?.body,
        tag: m.notification?.android?.tag,
      );

  /// Push reçu application ouverte : FCM ne l'affiche pas lui-même.
  void _onForegroundMessage(RemoteMessage m) {
    // Au premier plan avec Socket.IO connecté, le même événement arrive par
    // `notification:new` et s'affiche déjà en bandeau dans l'application.
    if (LocalNotifications.instance.isInForeground &&
        RealtimeService.instance.connected.value) {
      return;
    }
    unawaited(LocalNotifications.instance.show(_content(m)));
  }

  void _onOpened(RemoteMessage m) {
    final n = _content(m);
    InAppNotifications.instance
        .open(type: n.type, rideId: n.rideId, title: n.title);
  }
}
