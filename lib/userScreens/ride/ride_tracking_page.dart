import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../services/contact_service.dart';
import '../../services/driver_service.dart';
import '../../services/itinéraire/directions_service.dart';
import '../../services/messaging_service.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/ride_chat_page.dart';
import '../widgets/driver_offers_sheet.dart';
import 'ride_cards.dart';
import 'ride_completed_page.dart';
import 'ride_style.dart';
import 'vehicle_markers.dart';

/// Résultat renvoyé à la carte d'accueil quand le suivi se ferme.
/// [searching] : le chauffeur a annulé avant la prise en charge, la course
/// est de nouveau en recherche (retour aux propositions).
enum RideTrackingResult { finished, cancelled, kept, searching }

/// Statuts de course renvoyés par l'API.
class RideStatus {
  static const searching = 'searching';
  static const accepted = 'accepted';
  static const driverArrived = 'driver_arrived';
  static const inProgress = 'in_progress';
  static const completed = 'completed';
  static const cancelled = 'cancelled';
  static const expired = 'expired';
}

/// Position du chauffeur dans une course renvoyée par l'API
/// (`driverLocation`, mise à jour en direct par `ride:driver_location`).
LatLng? driverPositionOf(Map<String, dynamic> ride) {
  final loc = ride['driverLocation'];
  if (loc is! Map) return null;
  final lat = asNum(loc['latitude']);
  final lng = asNum(loc['longitude']);
  if (lat == null || lng == null) return null;
  return LatLng(lat.toDouble(), lng.toDouble());
}

/// Suivi de la course côté client (maquettes 81 à 87 et 95 à 101) :
/// chauffeur en route (`accepted`), arrivé (`driver_arrived`), course
/// démarrée (`in_progress`), fin de course (`completed`) puis « Paiement »
/// qui ouvre la fin de course (maquette 88) par-dessus la carte.
///
/// Les données viennent de `DriverService.streamRide` : rechargées à chaque
/// événement de statut, position du chauffeur appliquée en direct depuis
/// `ride:driver_location`.
class RideTrackingPage extends StatefulWidget {
  const RideTrackingPage({
    super.key,
    required this.rideId,
    required this.pickup,
    required this.destination,
    required this.from,
    required this.to,
    this.offer,
    this.rideType = 'voiture',
    this.distanceText = '',
    this.durationText = '',
    this.initialRide,
  });

  final String rideId;
  final LatLng pickup;
  final LatLng destination;
  final String from;
  final String to;
  final DriverOffer? offer;
  final String rideType;
  final String distanceText;
  final String durationText;

  /// Dernier état connu de la course (réponse de l'acceptation, reprise).
  final Map<String, dynamic>? initialRide;

  @override
  State<RideTrackingPage> createState() => _RideTrackingPageState();
}

class _RideTrackingPageState extends State<RideTrackingPage> {
  /// Durée d'affichage de « Fin de course » avant le bouton « Paiement ».
  static const _endOfRidePause = Duration(milliseconds: 2500);

  final Completer<GoogleMapController> _map = Completer();
  final DirectionsService _directions = DirectionsService();

  StreamSubscription<Map<String, dynamic>>? _rideSub;
  StreamSubscription<RideChatMessage>? _messagesSub;
  Timer? _ticker;
  Timer? _paymentTimer;

  String _status = RideStatus.accepted;
  Map<String, dynamic> _ride = const {};

  /// Dernier état de la course, partagé avec la feuille de fin de course.
  final ValueNotifier<Map<String, dynamic>> _rideUpdates = ValueNotifier({});
  DriverOffer? _offer;
  LatLng? _driverPos;
  double _driverHeading = 0;

  // Itinéraire affiché + infos associées.
  List<LatLng> _route = const [];
  int? _routeSeconds;
  int? _routeMeters;
  String? _routeKey;
  LatLng? _routeFrom;
  DateTime _routeAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _routing = false;

  /// Longueur du trajet départ → destination (barre d'avancement).
  int? _tripMeters;

  /// « Fin de course » affichée : la pilule devient « Paiement ».
  bool _paymentReady = false;
  bool _paymentOpen = false;

  /// Messages du chauffeur reçus hors de la discussion.
  int _unread = 0;
  bool _chatOpen = false;

  /// Hauteur du panneau du bas (marge de la carte).
  double _panelHeight = 380;

  bool _leaving = false;
  bool _cancelling = false;
  bool _streamErrorShown = false;

  @override
  void initState() {
    super.initState();
    _offer = widget.offer;
    VehicleMarkerIcons.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    final initial = widget.initialRide;
    if (initial != null) {
      _apply(initial);
      // Reprise d'une course déjà terminée : « Paiement » tout de suite.
      if (_status == RideStatus.completed) _paymentReady = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _react());
    }
    _rideSub = DriverService.instance.streamRide(widget.rideId).listen(
          _onRide,
          onError: _onRideError,
        );
    _messagesSub =
        MessagingService.instance.incomingMessages(widget.rideId).listen((_) {
      if (mounted && !_chatOpen) setState(() => _unread++);
    }, onError: (_) {});
    // Rafraîchit l'estimation affichée (minutes restantes).
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _rideSub?.cancel();
    _messagesSub?.cancel();
    _ticker?.cancel();
    _paymentTimer?.cancel();
    _rideUpdates.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Données de la course (API)
  // ---------------------------------------------------------------------------

  void _apply(Map<String, dynamic> data) {
    _ride = data;
    _rideUpdates.value = data;
    _status = data['status']?.toString() ?? _status;
    final pos = driverPositionOf(data);
    if (pos != null) _driverPos = pos;
    final loc = data['driverLocation'];
    if (loc is Map) {
      _driverHeading = asNum(loc['heading'])?.toDouble() ?? _driverHeading;
    }
    if (_offer == null && data['driverId'] != null) {
      _offer = DriverOffer.fromRide(data);
    }
  }

  void _onRide(Map<String, dynamic> data) {
    if (!mounted || _leaving) return;
    if (data['id']?.toString() != widget.rideId &&
        data['rideId']?.toString() != widget.rideId) {
      return;
    }
    _streamErrorShown = false;
    setState(() => _apply(data));
    _react();
  }

  /// Réaction au statut, puis mise à jour de l'itinéraire. La fin de course
  /// ne quitte pas l'écran : « Fin de course », puis bouton « Paiement ».
  /// Annulation du chauffeur avant la prise en charge : la course repasse en
  /// `searching` et l'accueil réaffiche les propositions.
  void _react() {
    if (!mounted || _leaving) return;
    switch (_status) {
      case RideStatus.searching:
        _leave(RideTrackingResult.searching);
        return;
      case RideStatus.completed:
        if (!_paymentReady && _paymentTimer == null) {
          _paymentTimer = Timer(_endOfRidePause, () {
            if (mounted) setState(() => _paymentReady = true);
          });
        }
      case RideStatus.cancelled:
      case RideStatus.expired:
        _close(RideTrackingResult.cancelled);
        return;
    }
    _refreshRoute();
  }

  void _onRideError(Object e) {
    if (!mounted || _leaving) return;
    if (e is ApiException && (e.statusCode == 403 || e.statusCode == 404)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cette course n\'est plus disponible.'),
      ));
      _leave(RideTrackingResult.cancelled);
      return;
    }
    // Erreur passagère (réseau) : le flux réessaie tout seul, on le dit une fois.
    if (_streamErrorShown) return;
    _streamErrorShown = true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Suivi momentanément interrompu : ${errorMessage(e)}'),
    ));
  }

  // ---------------------------------------------------------------------------
  // Itinéraire
  // ---------------------------------------------------------------------------

  /// Tronçon à afficher selon le statut :
  /// en route → chauffeur ➜ point de départ ; en course → chauffeur ➜
  /// destination ; terminée → aucun ; sinon départ ➜ destination.
  (LatLng, LatLng)? get _leg {
    // Course planifiée lointaine : on montre simplement le trajet prévu.
    if (_awaitingSchedule) return (widget.pickup, widget.destination);
    switch (_status) {
      case RideStatus.accepted:
        final d = _driverPos;
        return d == null ? null : (d, widget.pickup);
      case RideStatus.driverArrived:
      case RideStatus.completed:
        return null;
      case RideStatus.inProgress:
        return (_driverPos ?? widget.pickup, widget.destination);
      default:
        return (widget.pickup, widget.destination);
    }
  }

  LatLng get _target =>
      _status == RideStatus.accepted ? widget.pickup : widget.destination;

  /// Recalcule l'itinéraire (API `/api/maps/routes/compute`) au changement
  /// d'étape, ou si le chauffeur s'est écarté de plus de 300 m depuis le
  /// dernier calcul (au plus toutes les 45 s). Entre deux calculs, la
  /// durée restante est estimée localement.
  Future<void> _refreshRoute() async {
    final leg = _leg;
    if (leg == null) {
      // En route sans position du chauffeur : on attend sa position.
      if (_status == RideStatus.accepted) {
        _fitCamera();
        return;
      }
      // Chauffeur arrivé / course terminée : plus de tracé.
      if (_routeKey != _status) {
        _routeKey = _status;
        setState(() => _route = const []);
        _fitCamera();
      }
      return;
    }
    final (from, to) = leg;
    final key = _awaitingSchedule ? 'scheduled' : _status;
    final moved = _routeFrom == null ||
        Geolocator.distanceBetween(
              from.latitude,
              from.longitude,
              _routeFrom!.latitude,
              _routeFrom!.longitude,
            ) >
            300;
    final stale =
        DateTime.now().difference(_routeAt) > const Duration(seconds: 45);
    if (key == _routeKey && !(moved && stale)) return;
    if (_routing) return;

    final firstForLeg = key != _routeKey;
    _routing = true;
    _routeKey = key;
    _routeFrom = from;
    _routeAt = DateTime.now();
    try {
      final info = await _directions.getRoute(from, to);
      if (!mounted || _routeKey != key) return;
      setState(() {
        _route = info.points;
        _routeSeconds = info.duration.inSeconds;
        _routeMeters = info.distanceMeters;
        if (key == RideStatus.inProgress) _tripMeters ??= info.distanceMeters;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _route = [from, to];
        _routeSeconds = null;
        _routeMeters = null;
      });
    } finally {
      _routing = false;
    }
    if (firstForLeg) _fitCamera();
  }

  Future<void> _fitCamera() async {
    if (!_map.isCompleted) return;
    final c = await _map.future;
    final done = _status == RideStatus.completed;
    final pts = <LatLng>[
      if (_driverPos != null) _driverPos!,
      if (!done && _status != RideStatus.inProgress) widget.pickup,
      if (done ||
          _status == RideStatus.inProgress ||
          _awaitingSchedule ||
          _driverPos == null)
        widget.destination,
      ..._route,
    ];
    if (pts.isEmpty) return;
    var minLat = pts.first.latitude, maxLat = minLat;
    var minLng = pts.first.longitude, maxLng = minLng;
    for (final p in pts) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    try {
      if (maxLat - minLat < 0.002 && maxLng - minLng < 0.002) {
        await c.animateCamera(CameraUpdate.newLatLngZoom(pts.first, 16));
        return;
      }
      await c.animateCamera(CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        60,
      ));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Valeurs affichées
  // ---------------------------------------------------------------------------

  int get _price => (asNum(_ride['finalPrice']) ??
          asNum(_ride['agreedPrice']) ??
          _offer?.price ??
          asNum(_ride['price']) ??
          0)
      .round();

  /// Monnaie de la course (null : monnaie de l'utilisateur).
  String? get _currency => _ride['currency']?.toString();

  bool get _beforePickup =>
      _status == RideStatus.accepted || _status == RideStatus.driverArrived;

  /// Part du tronçon restant, estimée à vol d'oiseau depuis le dernier calcul
  /// d'itinéraire (évite de solliciter l'API à chaque position).
  double get _remainingRatio {
    final d = _driverPos;
    final start = _routeFrom;
    if (d == null || start == null) return 1;
    final t = _target;
    final total = Geolocator.distanceBetween(
        start.latitude, start.longitude, t.latitude, t.longitude);
    if (total < 30) return 1;
    final left = Geolocator.distanceBetween(
        d.latitude, d.longitude, t.latitude, t.longitude);
    return (left / total).clamp(0.0, 1.0);
  }

  /// Minutes avant l'arrivée du chauffeur (en route) ou à destination.
  int get _etaMinutes {
    switch (_status) {
      case RideStatus.driverArrived:
      case RideStatus.completed:
        return 0;
      case RideStatus.accepted:
        final d = _driverPos;
        if (_routeSeconds != null && d != null) {
          return math.max(1, (_routeSeconds! * _remainingRatio / 60).ceil());
        }
        if (d != null) {
          return ContactService.etaMinutes(d.latitude, d.longitude,
              widget.pickup.latitude, widget.pickup.longitude);
        }
        // Secours : délai annoncé dans l'offre moins le temps écoulé.
        final announced = _offer?.arrivalMinutes ?? 5;
        final acceptedAt = asDate(_ride['acceptedAt']);
        if (acceptedAt == null) return announced;
        final elapsed = DateTime.now().difference(acceptedAt).inMinutes;
        return (announced - elapsed).clamp(1, math.max(1, announced));
      default:
        if (_routeSeconds != null) {
          final ratio = _driverPos == null ? 1.0 : _remainingRatio;
          return math.max(1, (_routeSeconds! * ratio / 60).ceil());
        }
        return _tripTotalMinutes ?? 0;
    }
  }

  /// Durée totale prévue du trajet départ → destination.
  int? get _tripTotalMinutes {
    final seconds = asNum(_ride['durationSeconds'])?.toInt();
    if (seconds != null && seconds > 0) return (seconds / 60).ceil();
    return _parseMinutes(_durationText);
  }

  int? _parseMinutes(String text) {
    final h = RegExp(r'(\d+)\s*h').firstMatch(text);
    final m = RegExp(r'(\d+)\s*min').firstMatch(text);
    if (h == null && m == null) return null;
    return (int.tryParse(h?.group(1) ?? '0') ?? 0) * 60 +
        (int.tryParse(m?.group(1) ?? '0') ?? 0);
  }

  /// Avancement du TRAJET (0 avant la prise en charge).
  double get _tripProgress {
    switch (_status) {
      case RideStatus.inProgress:
        final total = _tripMeters;
        if (total == null || total == 0 || _routeMeters == null) return 0.03;
        final left = _routeMeters! * _remainingRatio;
        return (1 - left / total).clamp(0.03, 1.0);
      case RideStatus.completed:
        return 1;
      default:
        return 0;
    }
  }

  /// Minutes de la carte ITINÉRAIRE : durée du trajet avant la prise en
  /// charge, temps restant pendant la course.
  String get _tripMinutesText {
    if (_awaitingSchedule) return formatHour(_scheduledAt!);
    switch (_status) {
      case RideStatus.inProgress:
        return '$_etaMinutes min';
      case RideStatus.completed:
        return '00 min';
      default:
        final m = _tripTotalMinutes;
        return m == null ? '—' : '$m min';
    }
  }

  String get _distanceText {
    if (widget.distanceText.isNotEmpty) return widget.distanceText;
    return _ride['distance']?.toString() ?? '';
  }

  String get _durationText {
    if (widget.durationText.isNotEmpty) return widget.durationText;
    return _ride['duration']?.toString() ?? '';
  }

  /// Prise en charge planifiée (heure locale), null pour une course immédiate.
  DateTime? get _scheduledAt => rideScheduledAt(_ride);

  /// Course planifiée acceptée dont la prise en charge est encore lointaine :
  /// pas d'estimation d'arrivée, le passager peut revenir à l'accueil.
  bool get _awaitingSchedule {
    final at = _scheduledAt;
    return _status == RideStatus.accepted &&
        at != null &&
        at.isAfter(DateTime.now().add(const Duration(minutes: 20)));
  }

  /// Bandeau noir du haut, avant la prise en charge seulement.
  String? get _bannerText {
    if (_awaitingSchedule) {
      return 'Chauffeur confirmé · ${scheduledBadgeLabel(_scheduledAt!)}';
    }
    switch (_status) {
      case RideStatus.accepted:
        return 'Votre chauffeur arrive dans $_etaMinutes min.';
      case RideStatus.driverArrived:
        return 'Votre chauffeur est arrivé';
      default:
        return null;
    }
  }

  /// Ligne sous le prix.
  String get _arrivalLine {
    if (_awaitingSchedule) return scheduledBadgeLabel(_scheduledAt!);
    switch (_status) {
      case RideStatus.accepted:
        return 'Arrivée : $_etaMinutes min';
      case RideStatus.driverArrived:
        return 'Arrivée : 0 min';
      case RideStatus.inProgress:
        return 'Course démarrée';
      case RideStatus.completed:
        return 'Fin de course';
      default:
        return '';
    }
  }

  /// Pilule noire d'état.
  String get _pillText {
    if (_awaitingSchedule) return 'Course planifiée';
    switch (_status) {
      case RideStatus.driverArrived:
        return 'Chauffeur arrivé';
      case RideStatus.inProgress:
        return 'Course démarrée';
      case RideStatus.completed:
        return _paymentReady ? 'Paiement' : 'Fin de course';
      default:
        return 'Chauffeur en route';
    }
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  String get _driverName =>
      _offer?.name ?? _ride['driverName']?.toString() ?? 'Votre chauffeur';
  String? get _driverPhoto =>
      _offer?.photoUrl ?? _ride['driverPhotoUrl']?.toString();
  String? get _driverPhone => _ride['driverPhone']?.toString();

  Future<void> _openChat() async {
    setState(() {
      _chatOpen = true;
      _unread = 0;
    });
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RideChatPage(
        rideId: widget.rideId,
        otherName: _driverName,
        otherPhotoUrl: _driverPhoto,
        otherUserId: _ride['driverUserId']?.toString(),
        otherPhone: _driverPhone,
      ),
    ));
    if (!mounted) return;
    setState(() {
      _chatOpen = false;
      _unread = 0;
    });
  }

  /// Fin de course (maquette 88) par-dessus la carte ; « Accueil » ferme le
  /// suivi.
  Future<void> _openPayment() async {
    if (_paymentOpen || _leaving) return;
    _paymentOpen = true;
    final home = await showRideCompletedSheet(
      context,
      rideId: widget.rideId,
      amount: (asNum(_ride['amountDue']) ?? _price).round(),
      currency: _currency,
      from: widget.from,
      to: widget.to,
      distanceText: _distanceText,
      durationText: _durationText,
      initialRide: _ride,
      rideUpdates: _rideUpdates,
    );
    _paymentOpen = false;
    if (!mounted) return;
    if (home == true) _leave(RideTrackingResult.finished);
  }

  /// Ferme le suivi (et ce qui est ouvert par-dessus : discussion, dialogue).
  void _leave(RideTrackingResult result) {
    if (_leaving) return;
    _leaving = true;
    _rideSub?.cancel();
    _messagesSub?.cancel();
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      navigator.popUntil((r) => r == route);
    }
    navigator.pop(result);
  }

  void _close(RideTrackingResult result) {
    if (_leaving) return;
    if (result == RideTrackingResult.cancelled) {
      final by = _ride['cancelledBy']?.toString();
      final message = _status == RideStatus.expired
          ? 'La course a expiré.'
          : by == 'driver'
              ? 'Votre chauffeur a annulé la course. Vous pouvez relancer une recherche.'
              : by == 'admin'
                  ? 'La course a été annulée par le support Moovi.'
                  : 'Votre course a été annulée.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
    _leave(result);
  }

  /// Course planifiée : revenir à l'accueil sans annuler, ou annuler.
  Future<void> _onBackScheduled() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Course planifiée', style: MooviText.heading),
        content: Text(
          'Votre chauffeur est confirmé pour le ${formatScheduleLong(_scheduledAt!)}. '
          'Vous pouvez revenir à l\'accueil : la course reste prévue.',
          style: MooviText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Annuler la course',
                style: TextStyle(color: MooviColors2.danger)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'home'),
            child: const Text('Accueil',
                style: TextStyle(color: MooviColors2.action)),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'home') {
      _leave(RideTrackingResult.kept);
      return;
    }
    await _cancel();
  }

  /// Moovi Free Ride : course sponsorisée que le passager n'a pas encore
  /// confirmée (condition du versement au chauffeur par Moovi), même si le
  /// chauffeur l'a déjà clôturée (`isPaid`).
  bool get _sponsoredUnconfirmed =>
      _ride['sponsored'] == true && _ride['sponsoredConfirmed'] != true;

  /// Retour après la fin de course : payer (ou confirmer la course
  /// sponsorisée) d'abord, ou revenir à l'accueil.
  Future<void> _onBackCompleted() async {
    final sponsored = _sponsoredUnconfirmed;
    if (!sponsored && _ride['isPaid'] == true) {
      _leave(RideTrackingResult.finished);
      return;
    }
    // Course offerte (rien à payer) : seul le chauffeur doit confirmer.
    final offered = !sponsored && (asNum(_ride['amountDue']) ?? _price) <= 0;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
            sponsored ? 'Course non confirmée' : 'Paiement non confirmé',
            style: MooviText.heading),
        content: Text(
          sponsored
              ? 'Confirmez votre course : sans votre confirmation, Moovi ne '
                  'peut pas payer votre chauffeur. Revenir quand même à '
                  'l\'accueil ?'
              : offered
                  ? 'Course offerte par Moovi : rien à payer. Le chauffeur '
                      'n\'a pas encore confirmé la fin de la course. Revenir '
                      'quand même à l\'accueil ?'
                  : 'Réglez votre chauffeur depuis « Paiement ». '
                      'Revenir quand même à l\'accueil ?',
          style: MooviText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'home'),
            child: const Text('Accueil',
                style: TextStyle(color: MooviColors2.textGrey)),
          ),
          TextButton(
            key: const ValueKey('completed-back-open'),
            onPressed: () => Navigator.pop(ctx, 'pay'),
            child: Text(
                sponsored
                    ? 'Confirmer'
                    : offered
                        ? 'Détails'
                        : 'Paiement',
                style: const TextStyle(
                    color: MooviColors2.action, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'home') {
      _leave(RideTrackingResult.finished);
    } else {
      _openPayment();
    }
  }

  Future<void> _onBack() async {
    if (_leaving || _cancelling) return;
    if (_status == RideStatus.completed) {
      await _onBackCompleted();
      return;
    }
    if (_status == RideStatus.inProgress) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('La course est en cours : elle ne peut plus être annulée.'),
      ));
      return;
    }
    if (_awaitingSchedule) {
      await _onBackScheduled();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Annuler la course ?', style: MooviText.heading),
        content: const Text('Votre chauffeur sera prévenu de l\'annulation.',
            style: MooviText.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Non',
                style: TextStyle(color: MooviColors2.textGrey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Oui, annuler',
                style: TextStyle(
                    color: MooviColors2.danger, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _cancel();
  }

  Future<void> _cancel() async {
    if (_cancelling || _leaving) return;
    setState(() => _cancelling = true);
    try {
      final ride = await DriverService.instance
          .cancelRide(widget.rideId, reason: 'Annulée par le passager');
      if (!mounted) return;
      setState(() {
        _apply({...ride, 'cancelledBy': ride['cancelledBy'] ?? 'passenger'});
        _status = RideStatus.cancelled;
      });
      _close(RideTrackingResult.cancelled);
    } catch (e) {
      if (!mounted) return;
      setState(() => _cancelling = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Annulation impossible : ${errorMessage(e)}'),
      ));
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  VehicleKind get _kind =>
      vehicleKindForRideType(_ride['rideType']?.toString() ?? widget.rideType);

  /// Course Confort : libellé « CONFORT » au-dessus du véhicule (la
  /// silhouette est celle de la voiture).
  bool get _isConfort =>
      RideType.tryParse(_ride['rideType'] ?? widget.rideType) ==
      RideType.confort;

  /// Marque, modèle et plaque du véhicule, précédés de « ★ CONFORT » pour
  /// une course Confort.
  Widget _vehicleDetails(String text,
      {required double fontSize, required double lineHeight}) {
    final details = Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        fontWeight: FontWeight.w500,
        color: MooviColors2.brown,
      ),
    );
    if (!_isConfort) return details;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.star_rounded,
                size: 14, color: RideTypeIcon.badgeColor),
            const SizedBox(width: 4),
            Text(
              RideType.confort.label.toUpperCase(),
              style: MooviText.mono(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: MooviColors2.action,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        details,
      ],
    );
  }

  Set<Marker> _markers() {
    final kind = _kind;
    final inTrip =
        _status == RideStatus.inProgress || _status == RideStatus.completed;
    return {
      if (!inTrip)
        Marker(
          markerId: const MarkerId('pickup'),
          position: widget.pickup,
          icon: VehicleMarkerIcons.pickup,
          anchor: const Offset(0.5, 0.5),
          infoWindow: const InfoWindow(title: 'Votre position'),
        ),
      if (_status == RideStatus.inProgress || _awaitingSchedule)
        Marker(
          markerId: const MarkerId('destination'),
          position: widget.destination,
          icon: VehicleMarkerIcons.destination,
          anchor: const Offset(0.5, 0.5),
          infoWindow: const InfoWindow(title: 'Votre destination'),
        ),
      if (_driverPos != null)
        Marker(
          markerId: const MarkerId('driver'),
          position: _driverPos!,
          icon: VehicleMarkerIcons.driverForKind(kind),
          anchor: const Offset(0.5, 0.5),
          flat: true,
          rotation: _driverHeading,
          zIndexInt: 2,
          infoWindow: InfoWindow(title: _driverName),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top = media.padding.top;
    final banner = _bannerText;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving) _onBack();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Stack(
          children: [
            Positioned.fill(
              child: GoogleMap(
                padding: EdgeInsets.only(
                  top: top + (banner == null ? 16 : 64),
                  bottom: _panelHeight,
                ),
                initialCameraPosition: CameraPosition(
                  target: _driverPos ?? widget.pickup,
                  zoom: 15,
                ),
                style: kMooviLightMapStyle,
                onMapCreated: (c) {
                  if (!_map.isCompleted) _map.complete(c);
                  _fitCamera();
                },
                markers: _markers(),
                polylines: {
                  if (_route.length >= 2)
                    Polyline(
                      polylineId: const PolylineId('track'),
                      points: _route,
                      color: MooviColors2.action,
                      width: 4,
                      startCap: Cap.roundCap,
                      endCap: Cap.roundCap,
                      jointType: JointType.round,
                    ),
                },
                myLocationEnabled: false,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                rotateGesturesEnabled: false,
                tiltGesturesEnabled: false,
                buildingsEnabled: false,
              ),
            ),
            if (banner != null)
              Positioned(
                top: top + 14,
                left: 24,
                right: 24,
                child: Center(child: _Banner(text: banner)),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: MeasureSize(
                onChange: (size) {
                  if (mounted && (size.height - _panelHeight).abs() > 1) {
                    setState(() => _panelHeight = size.height);
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: RoundBackButton(
                        onTap: _onBack,
                        loading: _cancelling,
                        tooltip: _status == RideStatus.completed
                            ? 'Accueil'
                            : 'Annuler la course',
                      ),
                    ),
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxHeight: media.size.height * 0.7),
                      child: _buildPanel(context),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// « Appeler » / « Message » (badge des messages non lus).
  Widget _contactRow({bool compact = false}) {
    return Row(
      children: [
        Expanded(
          child: _ContactButton(
            icon: Icons.call_outlined,
            label: 'Appeler',
            compact: compact,
            onTap: () => ContactService.call(context, _driverPhone),
          ),
        ),
        SizedBox(width: compact ? 12 : 14),
        Expanded(
          child: _ContactButton(
            icon: Icons.chat_outlined,
            label: 'Message',
            badge: _unread,
            compact: compact,
            onTap: _openChat,
          ),
        ),
      ],
    );
  }

  Widget _buildPanel(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final offer = _offer;
    final car = offer?.car ?? _ride['driverCar']?.toString() ?? 'Véhicule';
    final plate = offer?.plate ?? _ride['driverPlate']?.toString() ?? '';
    final level = offer?.level ??
        DriverLevel.fromString(_ride['driverLevel']?.toString());
    final rating =
        offer?.rating ?? asNum(_ride['driverRating'])?.toDouble() ?? 0;
    final vehicleText = plate.isEmpty ? car : '$car •\n$plate';
    final payAction =
        _status == RideStatus.completed && _paymentReady ? _openPayment : null;

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
              color: Color(0x1F000000), blurRadius: 20, offset: Offset(0, -4)),
        ],
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 24, 20, 14 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ItineraryCard(
              from: widget.from,
              to: widget.to,
              minutesText: _tripMinutesText,
              distanceText: _distanceText,
              progress: _tripProgress,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                DriverPhoto(
                  photoUrl: _driverPhoto,
                  badgeColor: level.color,
                  badgeIcon: level.icon,
                  badgeIconColor: level.iconColor,
                  size: 62,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _driverName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: MooviColors2.brown,
                        ),
                      ),
                      Row(
                        children: [
                          const Icon(Icons.star_rounded,
                              size: 17, color: kRideStarColor),
                          const SizedBox(width: 3),
                          Text(
                            rating > 0 ? rating.toStringAsFixed(1) : 'Nouveau',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: MooviColors2.brown,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              level.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color:
                                    MooviColors2.brown.withValues(alpha: 0.75),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    MoneyText(
                        amount: _price, currency: _currency, fontSize: 24),
                    Text(
                      _arrivalLine,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: MooviColors2.action,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_beforePickup) ...[
              _contactRow(),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(vehicleTopAsset(_kind), height: 46),
                  const SizedBox(width: 12),
                  Flexible(
                    child: _vehicleDetails(vehicleText,
                        fontSize: 14, lineHeight: 1.2),
                  ),
                ],
              ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(vehicleTopAsset(_kind), height: 88),
                  const SizedBox(width: 16),
                  Flexible(
                    child: _vehicleDetails(vehicleText,
                        fontSize: 26, lineHeight: 1.15),
                  ),
                ],
              ),
              // La discussion reste ouverte pendant la course (in_progress) :
              // Appeler / Message restent accessibles, en version compacte.
              if (_status == RideStatus.inProgress) ...[
                const SizedBox(height: 14),
                _contactRow(compact: true),
              ],
            ],
            const SizedBox(height: 14),
            Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: StatusPill(
                  key: ValueKey(_pillText),
                  label: _pillText,
                  icon: payAction != null
                      ? Icons.payments_outlined
                      : Icons.airport_shuttle_outlined,
                  onTap: payAction,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bandeau noir du haut : « Votre chauffeur arrive dans 6 min. ».
class _Banner extends StatelessWidget {
  const _Banner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: MooviColors2.pill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Grand bouton gris « Appeler » / « Message » (maquettes 98 à 100) ;
/// [compact] : version réduite affichée pendant la course.
class _ContactButton extends StatelessWidget {
  const _ContactButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge = 0,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF0F0F0),
      borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
        child: SizedBox(
          height: compact ? 46 : 56,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, color: MooviColors2.ink, size: compact ? 20 : 23),
                  if (badge > 0)
                    Positioned(
                      top: -6,
                      right: -8,
                      child: Container(
                        constraints:
                            const BoxConstraints(minWidth: 17, minHeight: 17),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: MooviColors2.action,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          badge > 9 ? '9+' : '$badge',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(width: compact ? 8 : 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 15 : 17,
                  fontWeight: FontWeight.w500,
                  color: MooviColors2.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
