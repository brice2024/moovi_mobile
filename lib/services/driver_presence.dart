import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../driversScreens/test/active_ride_page.dart';
import '../driversScreens/test/offers_page.dart';
import '../driversScreens/test/ride_details_page.dart';
import '../driversScreens/test/ride_offer.dart';
import '../widgets/in_app_notifications.dart';
import 'api_client.dart';
import 'driver_service.dart';
import 'local_notifications.dart';
import 'realtime_service.dart';
import 'session.dart';

/// Disponibilité du chauffeur dans TOUTE l'application.
///
/// Un chauffeur peut se mettre en ligne depuis la partie passager (profil,
/// bandeau de l'accueil) sans ouvrir l'espace chauffeur : la position est
/// partagée en arrière-plan, les nouvelles courses s'annoncent par un bandeau
/// (ou une notification système), et une offre acceptée ouvre la course
/// active où qu'il se trouve. Quitter l'espace chauffeur ne le met plus hors
/// ligne : seul l'interrupteur (ou le serveur) le fait.
class DriverPresence {
  DriverPresence._();
  static final instance = DriverPresence._();

  /// En ligne (disponible pour recevoir des courses).
  final online = ValueNotifier<bool>(false);
  final switching = ValueNotifier<bool>(false);

  /// L'espace chauffeur (liste des courses) est affiché : il gère lui-même
  /// l'affichage des nouvelles courses.
  bool offersPageVisible = false;

  /// Course active affichée (évite de l'ouvrir deux fois).
  static String? openActiveRideId;

  final List<StreamSubscription> _subs = [];
  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    _subs.add(AppSession.instance.changes.listen(_onSession));
    _onSession(AppSession.instance.currentUser);
    final rt = RealtimeService.instance;
    _subs.add(rt.on(const {'driver:offline', 'driver:availability_changed'}).listen(_onServerOffline));
    _subs.add(rt.on(const {'ride:accepted'}).listen(_onOfferAccepted));
    _subs.add(rt.on(const {'ride:new'}).listen(_onNewRide));
  }

  String get _myDriverId =>
      DriverService.instance.cachedDriver?['id']?.toString() ??
      AppSession.instance.currentUser?.driverId ??
      '';

  bool get isDriver => (AppSession.instance.currentUser?.isDriver ?? false) ||
      DriverService.instance.cachedDriver != null;

  /// Connexion / relance de l'application : reprend l'état réel du serveur
  /// (chauffeur resté en ligne pendant que l'application était fermée).
  Future<void> _onSession(AppUser? user) async {
    if (user == null) {
      online.value = false;
      return;
    }
    if (!user.isDriver) return;
    try {
      final driver = await DriverService.instance.getMyDriver();
      final available = driver?['isAvailable'] == true;
      if (available && !online.value) DriverService.instance.startLocationHeartbeat();
      online.value = available;
    } catch (_) {}
  }

  Future<({double lat, double lng})?> _position() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      final last = await Geolocator.getLastKnownPosition();
      final pos = last ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(timeLimit: Duration(seconds: 8)),
          );
      return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {
      return null;
    }
  }

  /// Passe en ligne / hors ligne et renvoie la réponse de l'API (`onRide:
  /// true` si le chauffeur est en course : il repassera en ligne à la fin).
  /// Lève [ApiException] si le serveur refuse (dossier non validé,
  /// portefeuille bloqué…). [latitude]/[longitude] : position déjà connue.
  Future<Map<String, dynamic>> setOnline(bool value,
      {double? latitude, double? longitude}) async {
    if (switching.value) return const {};
    switching.value = true;
    try {
      if (value) await LocalNotifications.instance.requestPermission();
      final pos = value && latitude == null ? await _position() : null;
      final result = await DriverService.instance.setAvailability(
        isOnline: value,
        latitude: latitude ?? pos?.lat,
        longitude: longitude ?? pos?.lng,
      );
      online.value = value;
      return result;
    } on ApiException {
      DriverService.instance.stopLocationHeartbeat();
      online.value = false;
      rethrow;
    } finally {
      switching.value = false;
    }
  }

  void _toast(String message, {Color? color, SnackBarAction? action}) {
    InAppNotifications.instance.messengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color, action: action,
          behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 6)),
    );
  }

  void _onServerOffline(RealtimeEvent e) {
    if (e.data['isAvailable'] != false || e.data['driverId']?.toString() != _myDriverId) return;
    // En course : indisponible mais pas « hors ligne ».
    if (e.data['reason'] == 'on_ride') return;
    if (!online.value || switching.value) return;
    DriverService.instance.stopLocationHeartbeat();
    online.value = false;
    if (offersPageVisible) return; // l'espace chauffeur affiche son propre message
    final blocked = e.data['reason'] == 'wallet_blocked';
    _toast(
      blocked
          ? 'Solde insuffisant : vous êtes hors ligne. Rechargez votre portefeuille.'
          : 'Vous avez été mis hors ligne (connexion perdue).',
      color: blocked ? Colors.red : null,
    );
  }

  /// Offre acceptée : ouvre la course active, depuis n'importe quel écran.
  void _onOfferAccepted(RealtimeEvent e) {
    final ride = e.data;
    final id = ride['id']?.toString();
    if (id == null || _myDriverId.isEmpty || ride['driverId']?.toString() != _myDriverId) return;
    if (RideDetailsPage.watchingRideId == id || openActiveRideId == id) return;
    final nav = InAppNotifications.instance.navigatorKey.currentState;
    if (nav == null) return;
    openActiveRideId = id;
    nav.push(MaterialPageRoute(
      builder: (_) => ActiveRidePage(
        offer: RideOffer.fromApi(ride),
        agreedPrice: asNum(ride['finalPrice'])?.toInt(),
        initialStatus: ride['status']?.toString(),
      ),
    ));
  }

  /// Nouvelle course pendant que le chauffeur est en ligne hors de l'espace
  /// chauffeur : bandeau « Voir » (l'arrière-plan est géré par LocalNotifications).
  void _onNewRide(RealtimeEvent e) {
    if (!online.value || offersPageVisible) return;
    final ride = e.data['ride'] is Map ? Map<String, dynamic>.from(e.data['ride'] as Map) : e.data;
    final price = asNum(ride['price'] ?? ride['finalPrice'])?.toInt();
    _toast(
      'Nouvelle course${price != null ? ' · $price' : ''} : '
      '${ride['departureAddress'] ?? 'Départ'} → ${ride['destinationAddress'] ?? 'Destination'}',
      action: SnackBarAction(label: 'Voir', onPressed: openDriverSpace),
    );
  }

  /// Ouvre l'espace chauffeur (liste des courses disponibles).
  void openDriverSpace() {
    if (offersPageVisible) return;
    InAppNotifications.instance.navigatorKey.currentState
        ?.push(MaterialPageRoute(builder: (_) => const OffersPage()));
  }
}
