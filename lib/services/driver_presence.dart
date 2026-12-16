import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../driversScreens/test/active_ride_page.dart';
import '../driversScreens/test/offers_page.dart';
import '../driversScreens/test/ride_details_page.dart';
import '../driversScreens/test/ride_offer.dart';
import '../functions.dart' show newRideTitle;
import '../theme/moovi_countries.dart';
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
///
/// À l'ouverture de session (lancement de l'application compris), une course
/// déjà attribuée au chauffeur est rouverte et sa position de nouveau
/// partagée. Toucher une notification de course (`offer_accepted`,
/// `ride_*`) ouvre aussi la course active.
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

  /// Utilisateur dont la session chauffeur a déjà été reprise.
  String? _resumedUserId;

  /// La reprise de course a échoué (réseau) : nouvel essai à la prochaine
  /// connexion temps réel.
  bool _resumePending = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    InAppNotifications.instance.rideRouteHandler = handleRideNotification;
    _subs.add(AppSession.instance.changes.listen(_onSession));
    _onSession(AppSession.instance.currentUser);
    final rt = RealtimeService.instance;
    // `driver:offline` arrive dans la room du chauffeur. Les diffusions
    // `driver:availability_changed` de la carte passagers ne servent pas ici :
    // leur `driverId` est un identifiant opaque (clé de marqueur seulement).
    _subs.add(rt.on(const {'driver:offline'}).listen(_onServerOffline));
    _subs.add(rt.on(const {
      'driver:verification_updated',
      'driver:vehicle_verification_updated',
    }).listen(_onVerificationUpdated));
    _subs.add(rt.on(const {'ride:accepted'}).listen(_onOfferAccepted));
    _subs.add(rt.on(const {'ride:new'}).listen(_onNewRide));
    _subs.add(rt.on(const {'realtime:connected'}).listen((_) {
      if (!_resumePending) return;
      unawaited(() async {
        await syncFromServer();
        await _resumeActiveRide();
      }());
    }));
  }

  String get _myDriverId =>
      DriverService.instance.cachedDriver?['id']?.toString() ??
      AppSession.instance.currentUser?.driverId ??
      '';

  bool get isDriver => (AppSession.instance.currentUser?.isDriver ?? false) ||
      DriverService.instance.cachedDriver != null;

  /// Une page de course active est ouverte.
  bool get rideOpen => openActiveRideId != null;

  /// Arrête le partage de position, sauf pendant une course ouverte : la
  /// position reste transmise au passager jusqu'à la fin de la course.
  void stopHeartbeatUnlessOnRide() {
    if (rideOpen) return;
    DriverService.instance.stopLocationHeartbeat();
  }

  void _ensureHeartbeat() {
    final driver = DriverService.instance;
    if (!driver.isSharingLocation) driver.startLocationHeartbeat();
  }

  /// Connexion / relance de l'application : reprend l'état réel du serveur
  /// (chauffeur resté en ligne pendant que l'application était fermée) et
  /// rouvre une course déjà attribuée.
  Future<void> _onSession(AppUser? user) async {
    if (user == null) {
      online.value = false;
      _resumedUserId = null;
      _resumePending = false;
      return;
    }
    if (!user.isDriver) return;
    // `setUser` est rappelé à chaque rafraîchissement du profil : la reprise
    // n'a lieu qu'une fois par session.
    if (_resumedUserId == user.id) return;
    _resumedUserId = user.id;
    try {
      final driver = await DriverService.instance.getMyDriver();
      final available = driver?['isAvailable'] == true;
      if (available) _ensureHeartbeat();
      online.value = available;
    } catch (_) {}
    await _resumeActiveRide();
  }

  /// Course attribuée au chauffeur (`GET /api/rides/active?role=driver`) :
  /// position de nouveau partagée et page de course ouverte.
  Future<void> _resumeActiveRide() async {
    final Map<String, dynamic>? ride;
    try {
      ride = await DriverService.instance.getActiveRide(role: 'driver');
      _resumePending = false;
    } catch (_) {
      _resumePending = AppSession.instance.currentUser != null;
      return;
    }
    if (ride == null || AppSession.instance.currentUser == null) return;
    _ensureHeartbeat();
    // Application lancée : on attend que l'accueil soit affiché pour ne pas
    // être recouvert par la navigation du splash.
    await InAppNotifications.instance.ready;
    if (AppSession.instance.currentUser == null) return;
    openActiveRide(ride);
  }

  /// Ouvre la page de course active de [ride], sauf si elle (ou le détail
  /// de cette course, qui s'en charge) est déjà affichée. Renvoie le Future
  /// de la page, null si rien n'a été ouvert.
  Future<void>? openActiveRide(Map<String, dynamic> ride) {
    final id = ride['id']?.toString();
    if (id == null || id.isEmpty) return null;
    if (openActiveRideId == id || RideDetailsPage.watchingRideId == id) {
      return null;
    }
    final nav = InAppNotifications.instance.navigatorKey.currentState;
    if (nav == null) return null;
    openActiveRideId = id;
    return nav.push(MaterialPageRoute(
      builder: (_) => ActiveRidePage(
        offer: RideOffer.fromApi(ride),
        agreedPrice:
            asNum(ride['finalPrice'] ?? ride['agreedPrice'])?.toInt(),
        initialStatus: ride['status']?.toString(),
      ),
    ));
  }

  /// [InAppNotifications.rideRouteHandler] : notification de course touchée
  /// (`offer_accepted`, `ride_*`). Pour un chauffeur, ouvre sa course active
  /// (chargée depuis l'API), sinon la liste des notifications. Renvoie false
  /// pour un passager (comportement par défaut).
  bool handleRideNotification(String? type, String? rideId) {
    if (type == null || rideId == null || rideId.isEmpty) return false;
    if (type != 'offer_accepted' && !type.startsWith('ride_')) return false;
    if (!isDriver) return false;
    if (openActiveRideId == rideId || RideDetailsPage.watchingRideId == rideId) {
      return true; // déjà à l'écran
    }
    unawaited(_openRideFromNotification(rideId));
    return true;
  }

  Future<void> _openRideFromNotification(String rideId) async {
    Map<String, dynamic>? ride;
    try {
      final data = await DriverService.instance.getRide(rideId);
      final raw = data['ride'] is Map ? data['ride'] as Map : data;
      ride = Map<String, dynamic>.from(raw);
    } catch (_) {}
    if (ride != null && isDriverActiveRide(ride, _myDriverId)) {
      _ensureHeartbeat();
      openActiveRide(ride);
      return;
    }
    // Course terminée, annulée, attribuée à un autre ou dont le chauffeur
    // était passager : la liste des notifications.
    InAppNotifications.instance.openNotificationsList();
  }

  /// Relit la disponibilité réelle (`GET /api/drivers/me`), par exemple à la
  /// fermeture d'une course (le serveur remet le chauffeur en ligne à la fin
  /// de la course) : met à jour [online] et le partage de position.
  Future<void> syncFromServer({String? offlineMessage}) async {
    if (!isDriver) return;
    bool available;
    try {
      available = (await DriverService.instance.getMyDriver())?['isAvailable'] ==
          true;
    } catch (_) {
      // Réseau : on garde l'état local.
      available = online.value;
    }
    if (available) {
      _ensureHeartbeat();
      online.value = true;
      return;
    }
    // En course : indisponible pour de nouvelles courses, pas « hors ligne ».
    if (rideOpen) return;
    stopHeartbeatUnlessOnRide();
    final wasOnline = online.value;
    online.value = false;
    if (wasOnline && offlineMessage != null && !offersPageVisible) {
      _toast(offlineMessage, color: Colors.red);
    }
  }

  /// Fermeture de la page de course active : le partage de position
  /// s'arrête si le chauffeur n'est pas (ou plus) en ligne.
  void onActiveRideClosed() {
    if (!online.value) stopHeartbeatUnlessOnRide();
    // Le serveur a pu le remettre disponible à la fin de la course.
    unawaited(syncFromServer());
  }

  Future<({double lat, double lng})?> _position() async {
    final known = DriverService.instance.position.value;
    if (known != null &&
        DateTime.now().difference(known.timestamp) <
            const Duration(minutes: 2)) {
      return (lat: known.latitude, lng: known.longitude);
    }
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
      DriverService.instance.rememberPosition(pos);
      return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {
      // Pas de fix GPS : la disponibilité part sans coordonnées.
      return null;
    }
  }

  /// Passe en ligne / hors ligne et renvoie la réponse de l'API (`onRide:
  /// true` si le chauffeur est en course : il repassera en ligne à la fin).
  ///
  /// Renvoie null, sans rien changer, si un basculement est déjà en cours :
  /// l'appelant n'affiche alors aucun message. Lève [ApiException] si le
  /// serveur refuse (dossier non validé, portefeuille bloqué, pays fermé…).
  /// [latitude]/[longitude] : position déjà connue ; sans fix GPS, la
  /// disponibilité est envoyée sans coordonnées (jamais une position
  /// inventée).
  Future<Map<String, dynamic>?> setOnline(bool value,
      {double? latitude, double? longitude}) async {
    if (switching.value) return null;
    switching.value = true;
    try {
      if (value) await LocalNotifications.instance.requestPermission();
      final pos = value && latitude == null ? await _position() : null;
      final result = await DriverService.instance.setAvailability(
        isOnline: value,
        latitude: latitude ?? pos?.lat,
        longitude: longitude ?? pos?.lng,
        manageHeartbeat: false,
      );
      if (value) {
        _ensureHeartbeat();
      } else {
        stopHeartbeatUnlessOnRide();
      }
      online.value = value;
      return result;
    } on ApiException {
      // Passage en ligne refusé : hors ligne (la course ouverte garde sa
      // position partagée). Un passage hors ligne refusé ne change rien.
      if (value) {
        stopHeartbeatUnlessOnRide();
        online.value = false;
      }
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
    if (e.data['isAvailable'] == true) return;
    final id = e.data['driverId']?.toString();
    if (id != null && _myDriverId.isNotEmpty && id != _myDriverId) return;
    // En course : indisponible mais pas « hors ligne ».
    if (e.data['reason'] == 'on_ride') return;
    if (!online.value || switching.value) return;
    online.value = false;
    // Course ouverte : la position reste partagée avec le passager, et la
    // page de course affiche ses propres messages.
    if (rideOpen) return;
    DriverService.instance.stopLocationHeartbeat();
    if (offersPageVisible) return; // l'espace chauffeur affiche son propre message
    final blocked = e.data['reason'] == 'wallet_blocked';
    _toast(
      blocked
          ? 'Solde insuffisant : vous êtes hors ligne. Rechargez votre portefeuille.'
          : 'Vous avez été mis hors ligne (connexion perdue).',
      color: blocked ? Colors.red : null,
    );
  }

  /// Dossier ou véhicule réexaminé : si le dossier n'est plus validé, le
  /// serveur a pu mettre le chauffeur hors ligne (sans `driver:offline`).
  void _onVerificationUpdated(RealtimeEvent e) {
    final status = e.data['verificationStatus']?.toString();
    if (status == null || status == 'approved' || !online.value) return;
    unawaited(syncFromServer(
        offlineMessage: 'Votre dossier chauffeur doit être validé : '
            'vous êtes hors ligne.'));
  }

  /// Offre acceptée : ouvre la course active, depuis n'importe quel écran.
  void _onOfferAccepted(RealtimeEvent e) {
    final ride = e.data;
    if (ride['id'] == null || !rideAssignedToMe(ride, _myDriverId)) return;
    openActiveRide(ride);
  }

  /// Nouvelle course pendant que le chauffeur est en ligne hors de l'espace
  /// chauffeur : bandeau « Voir » (l'arrière-plan est géré par LocalNotifications).
  void _onNewRide(RealtimeEvent e) {
    if (!online.value || offersPageVisible) return;
    final ride = e.data['ride'] is Map ? Map<String, dynamic>.from(e.data['ride'] as Map) : e.data;
    final price = asNum(ride['price'] ?? ride['finalPrice']);
    final currency = ride['currency']?.toString();
    final priceText = price == null
        ? ''
        : ' · ${formatMoney(price, currency: currency == null || currency.isEmpty ? null : currency)}';
    _toast(
      '${newRideTitle(ride['rideType'])}$priceText : '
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
