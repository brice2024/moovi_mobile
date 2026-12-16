import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../functions.dart' show newRideTitle;
import '../theme/moovi_countries.dart';
import '../widgets/in_app_notifications.dart';
import 'realtime_service.dart';

/// Contenu d'une notification système Moovi (événement Socket.IO ou push FCM).
class MooviNotification {
  final String title;
  final String body;
  final String? type;
  final String? rideId;

  /// Étiquette Android : une notification locale et un push FCM portant la
  /// même étiquette se remplacent au lieu de s'afficher deux fois.
  final String? tag;

  const MooviNotification({
    required this.title,
    this.body = '',
    this.type,
    this.rideId,
    this.tag,
  });

  /// `moovi_notif_<id de la notification>` ou `moovi_ride_<id de la course>`
  /// pour une nouvelle course proposée au chauffeur.
  static String? tagFor({String? type, String? notificationId, String? rideId}) {
    if (type == 'ride_new' && rideId != null) return 'moovi_ride_$rideId';
    if (notificationId != null && notificationId.isNotEmpty) {
      return 'moovi_notif_$notificationId';
    }
    return null;
  }

  /// Données d'un push FCM (valeurs texte) : `type`, `rideId`,
  /// `notificationId`, `title`, `body`, éventuellement `payload` (JSON).
  factory MooviNotification.fromPushData(
    Map<String, dynamic> data, {
    String? title,
    String? body,
    String? tag,
  }) {
    var payload = data['payload'];
    if (payload is String) {
      try {
        payload = jsonDecode(payload);
      } catch (_) {
        payload = null;
      }
    }
    final p = payload is Map ? payload : const {};
    final type = data['type']?.toString();
    final rideId = (data['rideId'] ?? p['rideId'])?.toString();
    final notificationId = (data['notificationId'] ?? data['id'])?.toString();
    return MooviNotification(
      title: title ?? data['title']?.toString() ?? 'Moovi',
      body: body ?? data['body']?.toString() ?? '',
      type: type,
      rideId: rideId,
      tag: tag ??
          tagFor(type: type, notificationId: notificationId, rideId: rideId),
    );
  }

  Map<String, dynamic> get payload =>
      {'type': type, 'rideId': rideId, 'title': title};
}

/// Notifications système quand l'application est en arrière-plan.
///
/// Les événements arrivent par Socket.IO : la connexion reste ouverte tant que
/// le processus vit (en mode chauffeur, le service de position de premier plan
/// le maintient). Au premier plan, c'est le bandeau [InAppNotifications] qui
/// s'affiche à la place. Les push FCM (application fermée) passent par
/// `PushService` et utilisent le même canal Android.
class LocalNotifications with WidgetsBindingObserver {
  LocalNotifications._();
  static final instance = LocalNotifications._();

  /// Canal Android partagé avec FCM (meta-data
  /// `default_notification_channel_id` du manifeste).
  static const channelId = 'moovi_events';
  static const _channelName = 'Courses et messages';
  static const _channelDescription =
      'Nouvelles courses, offres, messages et paiements';

  static const _initSettings = InitializationSettings(
    android: AndroidInitializationSettings('@drawable/ic_notification'),
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  StreamSubscription<RealtimeEvent>? _sub;
  AppLifecycleState _state = AppLifecycleState.resumed;
  static int _nextId = 1;

  bool get isInForeground => _state == AppLifecycleState.resumed;

  Future<void> init() async {
    if (_sub != null) return;
    WidgetsBinding.instance.addObserver(this);
    try {
      await _plugin.initialize(
        _initSettings,
        onDidReceiveNotificationResponse: (r) => _open(r.payload),
      );
      await _createChannel(_plugin);
    } catch (e) {
      // Ne bloque jamais le démarrage de l'application.
      debugPrint('Notifications locales indisponibles ($e)');
    }
    _sub = RealtimeService.instance
        .on(const {'notification:new', 'ride:new'}).listen(_onEvent);
    // Application lancée par un appui sur une notification locale.
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _open(launch!.notificationResponse?.payload);
      }
    } catch (_) {}
  }

  /// Demande l'autorisation d'afficher des notifications (Android 13+, iOS).
  /// Utilisée seulement si Firebase Messaging est indisponible : sinon
  /// `PushService` la demande (même autorisation système).
  Future<void> requestPermission() async {
    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await _plugin
        .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _state = state;

  /// Affiche une notification système (push FCM reçu au premier plan…).
  Future<void> show(MooviNotification n) =>
      _showWith(_plugin, n).catchError((Object e) {
        debugPrint('Notification non affichée ($e)');
      });

  /// Affiche une notification depuis l'isolat d'arrière-plan de FCM
  /// (application fermée) : le plugin y est initialisé à part.
  static Future<void> showInBackground(MooviNotification n) async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(_initSettings);
    await _createChannel(plugin);
    await _showWith(plugin, n);
  }

  static Future<void> _createChannel(FlutterLocalNotificationsPlugin plugin) async {
    await plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(const AndroidNotificationChannel(
          channelId,
          _channelName,
          description: _channelDescription,
          // Sonore et en bannière, y compris app en arrière-plan ou fermée
          // (les push FCM du backend utilisent ce même canal).
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ));
  }

  static Future<void> _showWith(
      FlutterLocalNotificationsPlugin plugin, MooviNotification n) {
    // Avec une étiquette, l'identifiant 0 est celui qu'utilise FCM : la
    // notification locale et le push du même événement se remplacent.
    final id = n.tag != null ? 0 : _nextId++;
    return plugin.show(
      id,
      n.title,
      n.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          color: const Color(0xFFFF6B00),
          tag: n.tag,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentSound: true,
        ),
      ),
      payload: jsonEncode(n.payload),
    );
  }

  void _onEvent(RealtimeEvent e) {
    if (isInForeground) return;
    if (e.name == 'ride:new') {
      final ride = e.data['ride'] is Map
          ? Map<String, dynamic>.from(e.data['ride'] as Map)
          : e.data;
      final price =
          _price(ride['price'] ?? ride['finalPrice'], ride['currency']);
      final rideId = (ride['id'] ?? e.data['rideId'])?.toString();
      show(MooviNotification(
        title: '${newRideTitle(ride['rideType'])}'
            '${price != null ? ' · $price' : ''}',
        body: '${ride['departureAddress'] ?? 'Départ'} → '
            '${ride['destinationAddress'] ?? 'Destination'}',
        type: 'ride_new',
        rideId: rideId,
        tag: MooviNotification.tagFor(type: 'ride_new', rideId: rideId),
      ));
    } else {
      final p = e.data['payload'];
      final type = e.data['type']?.toString();
      final rideId = p is Map ? p['rideId']?.toString() : null;
      show(MooviNotification(
        title: e.data['title']?.toString() ?? 'Moovi',
        body: e.data['body']?.toString() ?? '',
        type: type,
        rideId: rideId,
        tag: MooviNotification.tagFor(
            type: type, notificationId: e.data['id']?.toString()),
      ));
    }
  }

  /// Prix de la course dans sa monnaie : `2 000 FCFA`, `45 MAD`.
  static String? _price(dynamic value, dynamic currency) {
    final amount = value is num
        ? value
        : (value is String ? num.tryParse(value) : null);
    if (amount == null) return null;
    final code = currency?.toString();
    return formatMoney(amount,
        currency: code == null || code.isEmpty ? null : code);
  }

  void _open(String? raw) {
    if (raw == null) return;
    try {
      final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      InAppNotifications.instance.open(
        type: data['type']?.toString(),
        rideId: data['rideId']?.toString(),
        title: data['title']?.toString(),
      );
    } catch (_) {}
  }
}
