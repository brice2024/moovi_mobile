import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'auth.dart';
import 'api_client.dart';
import 'realtime_service.dart';

/// Les 5 pièces du dossier chauffeur (voiture, confort et moto), dans l'ordre
/// d'affichage : `POST /api/drivers/me/documents/<type>`.
const List<String> kDriverDocumentTypes = [
  'vehicle',
  'plate',
  'registration',
  'license',
  'id_card',
];

/// Courses disponibles (`GET /api/rides/available`) : la liste elle-même,
/// plus [locationRequired] quand l'API ne connaît pas la position du
/// chauffeur (liste vide) et le [message] éventuel de l'API.
class AvailableRides extends ListBase<Map<String, dynamic>> {
  AvailableRides(this._rides, {this.locationRequired = false, this.message});

  factory AvailableRides.fromApi(Map<String, dynamic> data) => AvailableRides(
        [
          for (final r in (data['rides'] as List? ?? const []))
            if (r is Map) Map<String, dynamic>.from(r),
        ],
        locationRequired: data['locationRequired'] == true,
        message: data['message']?.toString(),
      );

  final List<Map<String, dynamic>> _rides;

  /// Position du chauffeur inconnue : activer la localisation.
  final bool locationRequired;
  final String? message;

  @override
  int get length => _rides.length;

  @override
  set length(int value) => _rides.length = value;

  @override
  Map<String, dynamic> operator [](int index) => _rides[index];

  @override
  void operator []=(int index, Map<String, dynamic> value) =>
      _rides[index] = value;
}

/// Accès chauffeur & courses via l'API Moovi (remplace Firestore).
///
/// Les anciens `snapshots()` Firestore sont remplacés par des flux temps réel
/// ([liveApi]) : rechargés à chaque événement Socket.IO de l'API, avec une
/// interrogation périodique de secours si le socket est coupé. La logique métier
/// sensible (commission Moovi, crédit du portefeuille, attribution atomique
/// d'une course) est exécutée par le serveur.
class DriverService {
  DriverService._();
  static final DriverService instance = DriverService._();

  final _api = ApiClient.instance;

  /// Dernier profil chauffeur connu (`GET /api/drivers/me`).
  Map<String, dynamic>? cachedDriver;

  // ───────────────────────────────────────────────────────────────────────
  // PROFIL CHAUFFEUR
  // ───────────────────────────────────────────────────────────────────────

  /// Profil chauffeur de l'utilisateur connecté, ou null s'il n'est pas inscrit.
  Future<Map<String, dynamic>?> getMyDriver() async {
    try {
      final data = await _api.request('GET', '/api/drivers/me');
      cachedDriver = data;
      return data;
    } on ApiException catch (e) {
      if (e.code == 'DRIVER_NOT_REGISTERED') {
        cachedDriver = null;
        return null;
      }
      rethrow;
    }
  }

  /// Vérifie si l'utilisateur connecté est déjà inscrit en tant que chauffeur.
  Future<bool> isDriverRegistered() async {
    final driver = await getMyDriver();
    return driver != null;
  }

  /// Inscription / mise à jour du véhicule (`POST /api/drivers/register`) :
  /// type (voiture | confort | moto), marque, modèle, couleur et plaque.
  /// Sert aussi à changer de véhicule : l'API met alors le chauffeur hors
  /// ligne et repasse son dossier en validation. Les pièces du
  /// dossier sont envoyées ensuite, une par une, depuis l'écran
  /// « Vérification Chauffeur » ([uploadDocument]) ; [documents] reste
  /// optionnel.
  Future<Map<String, dynamic>> registerVehicle({
    required String vehicleType,
    required String brand,
    required String model,
    required String color,
    required String plate,
    List<UploadFile> documents = const [],
    void Function(double progress)? onProgress,
  }) async {
    final data = await _api.upload(
      '/api/drivers/register',
      fields: {
        'vehicleType': vehicleType,
        'brand': brand,
        'model': model,
        'color': color,
        'plate': plate,
      },
      files: documents,
      onProgress: onProgress,
    );
    cachedDriver = data;
    // Le rôle passe à « driver » côté serveur : on rafraîchit la session.
    AuthService.instance.refreshProfile().then((_) {}, onError: (_) {});
    return data;
  }

  /// Documents du chauffeur (`GET /api/drivers/me/documents`).
  Future<Map<String, dynamic>> getDocuments() =>
      _api.request('GET', '/api/drivers/me/documents');

  Stream<Map<String, dynamic>> streamDocuments() => liveApi(
        getDocuments,
        events: const {
          'driver:verification_updated',
          'driver:vehicle_verification_updated',
          'notification:new',
        },
        where: (e) =>
            e.name != 'notification:new' ||
            const {'document_reviewed', 'driver_verification'}
                .contains(e.data['type']),
        fallback: const Duration(seconds: 15),
      );

  /// (Ré)envoi d'un document (`POST /api/drivers/me/documents/{type}`).
  /// Réponse : `{document, documentsSummary, verificationStatus}` ; le
  /// serveur remet `submittedAt` à null (dossier à soumettre de nouveau).
  Future<Map<String, dynamic>> uploadDocument(
          String docType, List<int> bytes, String filename) =>
      _api.upload('/api/drivers/me/documents/$docType',
          files: [UploadFile('file', bytes, filename)]);

  /// Soumet le dossier complet à l'examen
  /// (`POST /api/drivers/me/documents/submit`) : même contenu que
  /// [getDocuments], avec `submittedAt` renseigné. Lève [ApiException]
  /// `DOCUMENTS_INCOMPLETE` (422, `details.missing` / `details.rejected`).
  Future<Map<String, dynamic>> submitDocuments() =>
      _api.request('POST', '/api/drivers/me/documents/submit');

  // ───────────────────────────────────────────────────────────────────────
  // DISPONIBILITÉ & POSITION
  // ───────────────────────────────────────────────────────────────────────

  Timer? _heartbeat;

  /// Dernière position GPS du chauffeur (flux de position du mode chauffeur
  /// ou dernier envoi du heartbeat), null tant qu'aucun fix n'est connu.
  /// Écoutée par l'espace chauffeur (distances, tri, zones d'affluence).
  final position = ValueNotifier<Position?>(null);

  /// Vrai tant que la position est partagée (heartbeat actif).
  bool get isSharingLocation => _heartbeat != null;

  /// Passe le chauffeur en ligne / hors ligne (`PUT /api/drivers/me/availability`).
  /// Sans fix GPS, [latitude] / [longitude] restent null : l'API accepte une
  /// disponibilité sans coordonnées (jamais une position inventée).
  /// Lève [ApiException] (ex. `WALLET_BLOCKED`, `DRIVER_NOT_VERIFIED`,
  /// `COUNTRY_CLOSED`).
  ///
  /// [manageHeartbeat] : démarre / arrête aussi le partage de position
  /// (false quand l'appelant le gère, ex. [DriverPresence] qui ne l'arrête
  /// jamais pendant une course).
  Future<Map<String, dynamic>> setAvailability({
    required bool isOnline,
    double? latitude,
    double? longitude,
    bool manageHeartbeat = true,
  }) async {
    final data = await _api.request('PUT', '/api/drivers/me/availability', body: {
      'isAvailable': isOnline,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });
    if (manageHeartbeat) {
      if (isOnline) {
        startLocationHeartbeat();
      } else {
        stopLocationHeartbeat();
      }
    }
    return data;
  }

  /// Envoie la position GPS : par le socket s'il est connecté
  /// (`driver:location_update`), sinon par `PUT /api/drivers/me/location`.
  Future<void> updateLocation(double latitude, double longitude,
      {double? heading}) async {
    final sent = RealtimeService.instance.emit('driver:location_update', {
      'latitude': latitude,
      'longitude': longitude,
      if (heading != null) 'heading': heading,
    });
    if (sent) return;
    await _api.request('PUT', '/api/drivers/me/location', body: {
      'latitude': latitude,
      'longitude': longitude,
      if (heading != null) 'heading': heading,
    });
  }

  /// Envoie la position toutes les 10 s : l'API remet hors ligne un chauffeur
  /// sans signal depuis `DRIVER_DISCONNECT_GRACE_SECONDS` (30 s) et transmet
  /// la position au passager pendant une course.
  ///
  /// Un flux de position en service de premier plan (notification permanente
  /// sur Android, indicateur bleu sur iOS) garde l'application active quand le
  /// chauffeur passe sur une autre application (GPS, appel) : la position et
  /// la connexion temps réel continuent, et les courses restent reçues.
  void startLocationHeartbeat(
      {Duration interval = const Duration(seconds: 10)}) {
    _heartbeat?.cancel();
    _startBackgroundPositionStream();
    Future<void> beat() async {
      try {
        final last = _lastPosition;
        final fresh = last != null &&
            DateTime.now().difference(last.timestamp) < const Duration(seconds: 15);
        final pos = fresh
            ? last
            : await Geolocator.getCurrentPosition()
                .timeout(const Duration(seconds: 8));
        if (!fresh) _setPosition(pos);
        await updateLocation(pos.latitude, pos.longitude, heading: pos.heading);
      } catch (e) {
        debugPrint('Position chauffeur non envoyée : $e');
      }
    }

    beat();
    _heartbeat = Timer.periodic(interval, (_) => beat());
  }

  Position? _lastPosition;
  StreamSubscription<Position>? _positionSub;

  void _setPosition(Position pos) {
    _lastPosition = pos;
    position.value = pos;
  }

  void _startBackgroundPositionStream() {
    if (_positionSub != null) return;
    final LocationSettings settings;
    if (Platform.isAndroid) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        intervalDuration: const Duration(seconds: 5),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Moovi chauffeur en ligne',
          notificationText:
              'Votre position est partagée pour recevoir des courses.',
          notificationChannelName: 'Mode chauffeur',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    } else if (Platform.isIOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    } else {
      return;
    }
    _positionSub = Geolocator.getPositionStream(locationSettings: settings).listen(
      _setPosition,
      onError: (Object e) {
        debugPrint('Flux de position interrompu : $e');
        _positionSub?.cancel();
        _positionSub = null;
      },
    );
  }

  void stopLocationHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _positionSub?.cancel();
    _positionSub = null;
    _lastPosition = null;
    // [position] garde la dernière valeur connue : utile à l'affichage
    // (carte, zones) même hors ligne.
  }

  /// Mémorise une position obtenue ailleurs (ex. espace chauffeur).
  void rememberPosition(Position pos) {
    final current = position.value;
    if (current == null || !pos.timestamp.isBefore(current.timestamp)) {
      position.value = pos;
    }
  }

  // ───────────────────────────────────────────────────────────────────────
  // COURSES
  // ───────────────────────────────────────────────────────────────────────

  /// Courses en recherche à proximité, filtrées selon le véhicule du chauffeur.
  /// Sans position connue de l'API, la liste est vide et
  /// [AvailableRides.locationRequired] vaut true.
  Future<AvailableRides> getAvailableRides(
      {double? latitude, double? longitude}) async {
    final data = await _api.request('GET', '/api/rides/available', query: {
      'lat': latitude,
      'lng': longitude,
    });
    return AvailableRides.fromApi(data);
  }

  /// Nouvelles courses (`ride:new`) et courses retirées (prises, annulées,
  /// expirées) en temps réel. [latitude] / [longitude] sont relues à chaque
  /// chargement (position la plus récente) ; [refresh] force un rechargement
  /// (ex. le chauffeur s'est déplacé).
  Stream<AvailableRides> availableRidesStream(
          {double? Function()? latitude,
          double? Function()? longitude,
          LiveRefresh? refresh}) =>
      liveApi(
        () => getAvailableRides(
            latitude: latitude?.call(), longitude: longitude?.call()),
        refresh: refresh,
        events: const {
          'ride:new',
          'ride:taken',
          'ride:expired',
          'ride:cancelled',
          'ride:accepted',
          'driver:offline',
          'driver:verification_updated',
        },
        // Interrogation rapide uniquement socket coupé (limites de débit).
        fallback: const Duration(seconds: 6),
        safety: const Duration(seconds: 30),
      );

  Future<Map<String, dynamic>> getRide(String rideId) =>
      _api.request('GET', '/api/rides/$rideId');

  /// Écoute une course spécifique (statut, paiement, position du chauffeur).
  /// Statut, paiement et annulation sont rechargés à chaque événement ; la
  /// position du chauffeur (`ride:driver_location`) est appliquée directement.
  /// [interval] : interrogation de secours tant que le socket est coupé
  /// (au moins 6 s, limites de débit de l'API).
  Stream<Map<String, dynamic>> streamRide(String rideId,
          {Duration interval = const Duration(seconds: 6)}) =>
      liveApi(
        () => getRide(rideId),
        rideId: rideId,
        events: const {
          'ride:accepted',
          'ride:status_changed',
          'ride:cancelled',
          'ride:expired',
          'ride:paid',
          'ride:taken',
          'ride:driver_location',
        },
        where: (e) => e.rideId == rideId,
        onEvent: (e, last) {
          if (e.name != 'ride:driver_location' || last == null) return null;
          return {
            ...last,
            'driverLocation': {
              'latitude': e.data['latitude'],
              'longitude': e.data['longitude'],
              'heading': e.data['heading'],
              'updatedAt': e.data['timestamp'],
            },
          };
        },
        fallback: interval < const Duration(seconds: 6)
            ? const Duration(seconds: 6)
            : interval,
        safety: const Duration(seconds: 30),
      );

  /// Course active de l'utilisateur (`role` : passenger | driver). Une course
  /// programmée dont l'heure n'approche pas encore n'en fait pas partie.
  Future<Map<String, dynamic>?> getActiveRide({String? role}) async =>
      (await getActiveAndScheduledRide(role: role)).ride;

  /// `GET /api/rides/active` : `ride` = course en cours (immédiate, ou
  /// programmée dont l'heure approche, ou terminée non réglée) ;
  /// `scheduledRide` = prochaine course programmée à venir (sinon null).
  Future<({Map<String, dynamic>? ride, Map<String, dynamic>? scheduledRide})>
      getActiveAndScheduledRide({String? role}) async {
    final data =
        await _api.request('GET', '/api/rides/active', query: {'role': role});
    Map<String, dynamic>? asMap(Object? v) =>
        v is Map ? Map<String, dynamic>.from(v) : null;
    return (ride: asMap(data['ride']), scheduledRide: asMap(data['scheduledRide']));
  }

  /// Propositions des chauffeurs pour une course donnée.
  Future<List<Map<String, dynamic>>> getRideOffers(String rideId,
      {String sortBy = 'price'}) async {
    final data = await _api.request('GET', '/api/rides/$rideId/offers',
        query: {'sortBy': sortBy});
    return _list(data['offers']);
  }

  Stream<List<Map<String, dynamic>>> streamRideOffers(String rideId) => liveApi(
        () => getRideOffers(rideId),
        rideId: rideId,
        events: const {
          'ride:offer_received',
          'ride:offer_withdrawn',
          'ride:accepted',
          'ride:cancelled',
          'ride:expired',
        },
        where: (e) => e.rideId == rideId,
        fallback: const Duration(seconds: 6),
        safety: const Duration(seconds: 30),
      );

  /// Envoie ou met à jour l'offre du chauffeur connecté. Le nom, le véhicule,
  /// la note et la photo sont renseignés par le serveur depuis le profil.
  /// Course à prix fixe (`priceType` = fixed) : un autre prix que celui de la
  /// course lève [ApiException] `FIXED_PRICE` (422).
  Future<Map<String, dynamic>> sendDriverOffer({
    required String rideId,
    required int price,
    int? arrivalMinutes,
    String? message,
  }) =>
      _api.request('POST', '/api/rides/$rideId/offers', body: {
        'price': price,
        if (arrivalMinutes != null) 'arrivalMinutes': arrivalMinutes,
        if (message != null && message.isNotEmpty) 'message': message,
      });

  /// Le passager accepte l'offre d'un chauffeur (attribution atomique côté API).
  Future<Map<String, dynamic>> acceptDriverOffer({
    required String rideId,
    required String offerId,
  }) =>
      _api.request('POST', '/api/rides/$rideId/offers/$offerId/accept');

  /// Avancement de la course par le chauffeur :
  /// 'driver_arrived', 'in_progress', 'completed' ou 'cancelled'.
  Future<Map<String, dynamic>> updateRideStatus({
    required String rideId,
    required String newStatus,
    String? reason,
  }) {
    switch (newStatus) {
      case 'driver_arrived':
        return _api.request('POST', '/api/rides/$rideId/arrived');
      case 'in_progress':
        return _api.request('POST', '/api/rides/$rideId/start');
      case 'completed':
        return _api.request('POST', '/api/rides/$rideId/complete');
      case 'cancelled':
        return cancelRide(rideId, reason: reason);
      default:
        throw ArgumentError('Statut de course inconnu : $newStatus');
    }
  }

  /// Annulation par le passager ou le chauffeur assigné. Annulée par le
  /// chauffeur avant la prise en charge, la course repasse en recherche
  /// (« searching ») pour les autres chauffeurs.
  Future<Map<String, dynamic>> cancelRide(String rideId, {String? reason}) =>
      _api.request('POST', '/api/rides/$rideId/cancel',
          body: {if (reason != null) 'reason': reason});

  /// Note la course terminée (1 à 5).
  Future<Map<String, dynamic>> rateRide(String rideId,
          {required int score, String? comment}) =>
      _api.request('POST', '/api/rides/$rideId/rate', body: {
        'score': score,
        if (comment != null && comment.isNotEmpty) 'comment': comment,
      });

  /// Le chauffeur confirme l'encaissement en espèces. L'API marque la course
  /// payée et prélève atomiquement la commission Moovi du portefeuille.
  Future<Map<String, dynamic>> confirmCashPayment(String rideId) =>
      _api.request('POST', '/api/rides/$rideId/pay/cash');

  // ───────────────────────────────────────────────────────────────────────
  // PORTEFEUILLE CHAUFFEUR & COMMISSIONS MOOVI
  // ───────────────────────────────────────────────────────────────────────

  /// Solde, état de blocage, paramètres du wallet et transactions
  /// (`GET /api/wallet`), du plus récent au plus ancien. L'API limite
  /// [perPage] à 50.
  ///
  /// Champs du wallet : `walletBalance`, `currency`, `isWalletBlocked`,
  /// `commissionRate`, `walletMinBalance` (seuil de blocage, 0 par défaut :
  /// solde ≤ seuil = plus de nouvelles courses), `lowBalanceAlert`,
  /// `rechargeLimits` {min, max}, `rechargeFee`, `totalRecharged`,
  /// `totalCommissions`, `bonus` {threshold, amount, monthRides, todayRides,
  /// remaining} (prime journalière), `driverCode` (ex. TG-1A2B), `country`
  /// (ex. TGO), `mobileMoneyEnabled`, `mobileMoney` {phoneNumber,
  /// operatorCode}, `serviceActive`.
  ///
  /// [type] : all | deposit | ride | commission | bonus ; [month] : AAAA-MM.
  Future<Map<String, dynamic>> getWallet({
    int perPage = 30,
    int page = 1,
    String? type,
    String? month,
  }) =>
      _api.request('GET', '/api/wallet', query: {
        'perPage': perPage,
        if (page > 1) 'page': page,
        if (type != null && type != 'all') 'type': type,
        if (month != null && month.isNotEmpty) 'month': month,
      });

  /// Portefeuille avec toutes les transactions depuis [since] (pages
  /// successives, au plus [maxPages] requêtes).
  Future<Map<String, dynamic>> getWalletSince(DateTime since,
      {int maxPages = 6}) async {
    final first = await getWallet(perPage: 50);
    final transactions = _list(first['transactions']);
    final pagination = first['pagination'];
    final pages =
        (pagination is Map ? asNum(pagination['pages']) : null)?.toInt() ?? 1;
    var page = 1;
    while (page < pages && page < maxPages && transactions.isNotEmpty) {
      final oldest = asDate(transactions.last['createdAt']);
      if (oldest == null || oldest.isBefore(since)) break;
      page++;
      final more = _list((await getWallet(perPage: 50, page: page))['transactions']);
      if (more.isEmpty) break;
      transactions.addAll(more);
    }
    return {...first, 'transactions': transactions};
  }

  /// Écoute le portefeuille du chauffeur connecté ([perPage] dernières
  /// transactions). Avec [since], charge toutes les transactions depuis cette
  /// date ([getWalletSince]).
  Stream<Map<String, dynamic>> streamDriverWallet(
          {DateTime? since, LiveRefresh? refresh, int perPage = 30}) =>
      liveApi(
        since == null
            ? () => getWallet(perPage: perPage)
            : () => getWalletSince(since),
        refresh: refresh,
        events: const {'wallet:updated', 'ride:paid'},
        fallback: const Duration(seconds: 10),
        safety: const Duration(seconds: 60),
      );

  /// Enregistre le numéro Mobile Money du chauffeur
  /// (`PUT /api/drivers/me/mobile-money`), relu ensuite dans `mobileMoney`
  /// {phoneNumber, operatorCode} de `GET /api/drivers/me` et `GET /api/wallet`.
  Future<Map<String, dynamic>> setMobileMoney({
    required String phoneNumber,
    required String operatorCode,
  }) async {
    final data = await _api.request('PUT', '/api/drivers/me/mobile-money', body: {
      'phoneNumber': phoneNumber,
      'operatorCode': operatorCode,
    });
    final mm = data['mobileMoney'] is Map
        ? Map<String, dynamic>.from(data['mobileMoney'] as Map)
        : {'phoneNumber': phoneNumber, 'operatorCode': operatorCode};
    final cached = cachedDriver;
    if (cached != null) cachedDriver = {...cached, 'mobileMoney': mm};
    return mm;
  }

  /// Historique des courses du chauffeur et revenus (`statistics` : today,
  /// thisWeek, thisMonth → ridesCount, grossRevenue, commission, netRevenue).
  Future<Map<String, dynamic>> getMyDriverRides(
          {int perPage = 20, int page = 1, String? status}) =>
      _api.request('GET', '/api/drivers/me/rides', query: {
        'perPage': perPage,
        if (page > 1) 'page': page,
        if (status != null) 'status': status,
      });

  List<Map<String, dynamic>> _list(dynamic value) => (value as List? ?? const [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
}
