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
import '../widgets/driver_offers_sheet.dart';
import 'ride_cards.dart';
import 'ride_completed_page.dart';
import 'ride_style.dart';
import 'vehicle_markers.dart';

/// Résultat renvoyé à la carte d'accueil quand le suivi se ferme.
enum RideTrackingResult { finished, cancelled, kept }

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

/// Suivi de la course côté client (maquettes 13, 14 et 15) :
/// chauffeur en route (`accepted`), arrivé (`driver_arrived`), course en
/// cours (`in_progress`), puis fin de course (`completed`, maquette 16).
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
  final Completer<GoogleMapController> _map = Completer();
  final DirectionsService _directions = DirectionsService();

  StreamSubscription<Map<String, dynamic>>? _rideSub;
  Timer? _ticker;

  String _status = RideStatus.accepted;
  Map<String, dynamic> _ride = const {};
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

  // Valeurs de référence pour la barre d'avancement.
  int? _initialEtaSeconds;
  int? _tripMeters;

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
      WidgetsBinding.instance.addPostFrameCallback((_) => _react());
    }
    _rideSub = DriverService.instance.streamRide(widget.rideId).listen(
          _onRide,
          onError: _onRideError,
        );
    // Rafraîchit l'estimation affichée (minutes restantes).
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _rideSub?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Données de la course (API)
  // ---------------------------------------------------------------------------

  void _apply(Map<String, dynamic> data) {
    _ride = data;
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

  /// Navigation selon le statut, puis mise à jour de l'itinéraire.
  void _react() {
    if (!mounted || _leaving) return;
    switch (_status) {
      case RideStatus.completed:
        _openCompleted();
        return;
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
      _leaving = true;
      _rideSub?.cancel();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cette course n\'est plus disponible.'),
      ));
      Navigator.of(context).pop(RideTrackingResult.cancelled);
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
  /// destination ; sinon départ ➜ destination.
  (LatLng, LatLng)? get _leg {
    // Course planifiée lointaine : on montre simplement le trajet prévu.
    if (_awaitingSchedule) return (widget.pickup, widget.destination);
    switch (_status) {
      case RideStatus.accepted:
        final d = _driverPos;
        return d == null ? null : (d, widget.pickup);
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
      _fitCamera();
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
    final stale = DateTime.now().difference(_routeAt) > const Duration(seconds: 45);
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
        if (key == RideStatus.accepted) {
          _initialEtaSeconds ??= info.duration.inSeconds;
        } else if (key == RideStatus.inProgress) {
          _tripMeters ??= info.distanceMeters;
        }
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
    final pts = <LatLng>[
      if (_driverPos != null) _driverPos!,
      if (_status != RideStatus.inProgress) widget.pickup,
      if (_status != RideStatus.accepted || _driverPos == null) widget.destination,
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
        70,
      ));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Valeurs affichées
  // ---------------------------------------------------------------------------

  int get _price =>
      (asNum(_ride['finalPrice']) ??
              asNum(_ride['agreedPrice']) ??
              _offer?.price ??
              asNum(_ride['price']) ??
              0)
          .round();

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
    final left =
        Geolocator.distanceBetween(d.latitude, d.longitude, t.latitude, t.longitude);
    return (left / total).clamp(0.0, 1.0);
  }

  /// Minutes avant l'arrivée du chauffeur (en route) ou à destination.
  int get _etaMinutes {
    switch (_status) {
      case RideStatus.driverArrived:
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
        final seconds = asNum(_ride['durationSeconds'])?.toInt();
        if (seconds != null && seconds > 0) return (seconds / 60).ceil();
        return _parseMinutes(widget.durationText) ?? 0;
    }
  }

  int? _parseMinutes(String text) {
    final h = RegExp(r'(\d+)\s*h').firstMatch(text);
    final m = RegExp(r'(\d+)\s*min').firstMatch(text);
    if (h == null && m == null) return null;
    return (int.tryParse(h?.group(1) ?? '0') ?? 0) * 60 +
        (int.tryParse(m?.group(1) ?? '0') ?? 0);
  }

  double get _progress {
    switch (_status) {
      case RideStatus.accepted:
        final initial = _initialEtaSeconds;
        if (initial == null || initial == 0 || _routeSeconds == null) {
          final announced = (_offer?.arrivalMinutes ?? 5).clamp(1, 600);
          return (1 - _etaMinutes / announced).clamp(0.05, 1.0);
        }
        final left = _routeSeconds! * _remainingRatio;
        return (1 - left / initial).clamp(0.05, 1.0);
      case RideStatus.driverArrived:
        return 1;
      case RideStatus.inProgress:
        final total = _tripMeters;
        if (total == null || total == 0 || _routeMeters == null) return 0.05;
        final left = _routeMeters! * _remainingRatio;
        return (1 - left / total).clamp(0.05, 1.0);
      default:
        return 1;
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

  String get _bannerText {
    if (_awaitingSchedule) {
      return 'Chauffeur confirmé · ${scheduledBadgeLabel(_scheduledAt!)}';
    }
    switch (_status) {
      case RideStatus.driverArrived:
        return 'Votre chauffeur est arrivé';
      case RideStatus.inProgress:
        return 'Course en cours · arrivée dans $_etaMinutes min';
      default:
        return 'Chauffeur en route · arrive dans $_etaMinutes min';
    }
  }

  String get _chipText {
    if (_awaitingSchedule) return 'Course planifiée';
    switch (_status) {
      case RideStatus.driverArrived:
        return 'Chauffeur arrivé';
      case RideStatus.inProgress:
        return 'Course démarrée';
      default:
        return 'Chauffeur en route';
    }
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  Future<void> _openCompleted() async {
    if (_leaving) return;
    _leaving = true;
    _rideSub?.cancel();
    final navigator = Navigator.of(context);
    await navigator.pushReplacement(
      MaterialPageRoute(
        builder: (_) => RideCompletedPage(
          rideId: widget.rideId,
          amount: (asNum(_ride['amountDue']) ?? _price).round(),
          from: widget.from,
          to: widget.to,
          distanceText: _distanceText,
          durationText: _durationText,
          initialRide: _ride,
        ),
      ),
      result: RideTrackingResult.finished,
    );
  }

  void _close(RideTrackingResult result) {
    if (_leaving) return;
    _leaving = true;
    _rideSub?.cancel();
    if (result == RideTrackingResult.cancelled) {
      final by = _ride['cancelledBy']?.toString();
      final message = _status == RideStatus.expired
          ? 'La course a expiré.'
          : by == 'driver'
              ? 'Votre chauffeur a annulé la course. Vous pouvez relancer une recherche.'
              : by == 'admin'
                  ? 'La course a été annulée par le support Moovi.'
                  : 'Votre course a été annulée.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
    Navigator.of(context).pop(result);
  }

  /// Course planifiée : revenir à l'accueil sans annuler, ou annuler.
  Future<void> _onBackScheduled() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Course planifiée'),
        content: Text(
          'Votre chauffeur est confirmé pour le ${formatScheduleLong(_scheduledAt!)}. '
          'Vous pouvez revenir à l\'accueil : la course reste prévue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Annuler la course', style: TextStyle(color: Colors.red)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'home'),
            child: const Text('Accueil'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'home') {
      _leaving = true;
      _rideSub?.cancel();
      Navigator.of(context).pop(RideTrackingResult.kept);
      return;
    }
    await _cancel();
  }

  Future<void> _onBack() async {
    if (_leaving || _cancelling) return;
    if (_status == RideStatus.inProgress) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('La course est en cours : elle ne peut plus être annulée.'),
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
        title: const Text('Annuler la course ?'),
        content: const Text('Votre chauffeur sera prévenu de l\'annulation.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Non'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Oui, annuler'),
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

  Set<Marker> _markers() {
    final kind = vehicleKindForRideType(_ride['rideType']?.toString() ?? widget.rideType);
    return {
      if (_status != RideStatus.inProgress)
        Marker(
          markerId: const MarkerId('pickup'),
          position: widget.pickup,
          icon: VehicleMarkerIcons.pickup,
          anchor: const Offset(0.5, 0.5),
          infoWindow: const InfoWindow(title: 'Votre position'),
        ),
      if (_status != RideStatus.accepted)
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
          icon: VehicleMarkerIcons.forKind(kind),
          anchor: const Offset(0.5, 0.5),
          flat: true,
          rotation: kind == VehicleKind.voiture ? _driverHeading : 0,
          zIndexInt: 2,
          infoWindow: InfoWindow(title: _offer?.name ?? 'Votre chauffeur'),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving) _onBack();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF242120),
        body: Stack(
          children: [
            Positioned.fill(
              child: GoogleMap(
                padding: EdgeInsets.only(top: top + 50, bottom: 300),
                initialCameraPosition: CameraPosition(
                  target: _driverPos ?? widget.pickup,
                  zoom: 15,
                ),
                style: kMooviDarkMapStyle,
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
                      color: RideColors.orange,
                      width: 5,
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
              ),
            ),
            Positioned(
              top: top + 2,
              left: 0,
              right: 0,
              child: const IgnorePointer(
                child: Text(
                  'MOOVI',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
            ),
            Positioned(
              top: top + 22,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Material(
                    color: RideColors.orange,
                    shape: const CircleBorder(),
                    elevation: 4,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _onBack,
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: _cancelling
                            ? const Padding(
                                padding: EdgeInsets.all(9),
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.arrow_back_rounded,
                                color: Colors.white, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: RideColors.bannerBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _bannerText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: RideColors.bannerText,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 46),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _buildPanel(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final offer = _offer;
    final name = offer?.name ?? _ride['driverName']?.toString() ?? 'Votre chauffeur';
    final car = offer?.car ?? _ride['driverCar']?.toString() ?? 'Véhicule';
    final plate = offer?.plate ?? _ride['driverPlate']?.toString() ?? '';
    final photo = offer?.photoUrl ?? _ride['driverPhotoUrl']?.toString();
    final level = offer?.level ?? DriverLevel.or;
    final rating = offer?.rating ?? asNum(_ride['driverRating'])?.toDouble() ?? 0;
    final phone = _ride['driverPhone']?.toString();
    final eta = _etaMinutes;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 26, 20, 16 + bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ItineraryCard(
            from: widget.from,
            to: widget.to,
            minutesText: _awaitingSchedule
                ? formatHour(_scheduledAt!)
                : '${eta.toString().padLeft(2, '0')} min',
            distanceText: _distanceText,
            progress: _awaitingSchedule ? 0 : _progress,
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DriverPhoto(
                photoUrl: photo,
                badgeColor: level.color,
                badgeIcon: level.icon,
                size: 64,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: RideColors.brown,
                        ),
                      ),
                      Row(
                        children: [
                          const Icon(Icons.star_rounded, size: 17, color: RideColors.star),
                          const SizedBox(width: 3),
                          Text(
                            rating > 0 ? rating.toStringAsFixed(1) : 'Nouveau',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: RideColors.brown,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              level.label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12.5, color: RideColors.brownLabel),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(
                          text: formatFcfa(_price),
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                        const TextSpan(
                          text: ' FCFA',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ]),
                      style: const TextStyle(color: RideColors.brown),
                    ),
                    Text(
                      _awaitingSchedule
                          ? scheduledBadgeLabel(_scheduledAt!)
                          : _status == RideStatus.accepted
                          ? 'Arrivée : $eta min'
                          : _status == RideStatus.driverArrived
                              ? 'Sur place'
                              : 'Destination : $eta min',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: RideColors.brownMid,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.directions_car_outlined, size: 18, color: RideColors.brown),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  plate.isEmpty ? car : '$car •\n$plate',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, height: 1.25, color: RideColors.brown),
                ),
              ),
              const SizedBox(width: 6),
              if (phone != null && phone.isNotEmpty) ...[
                Material(
                  color: RideColors.cream,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => ContactService.call(context, phone),
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(Icons.call_rounded, color: RideColors.brownMid, size: 20),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: RideColors.dark,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.local_taxi_outlined, color: Colors.white, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      _chipText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
