import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../functions.dart';
import '../services/api_client.dart';
import '../services/driver_service.dart';
import '../services/itinéraire/directions_service.dart';
import '../services/saved_places_service.dart';
import '../widgets/user_bottom_nav_bar.dart';
import 'data_service.dart';
import 'place_search_controller.dart';
import 'places_service.dart';
import 'ride/home_widgets.dart';
import 'ride/ride_completed_page.dart';
import 'ride/ride_style.dart';
import 'ride/ride_tracking_page.dart';
import 'ride/schedule_picker.dart';
import 'ride/search_panel.dart';
import 'ride/vehicle_markers.dart';
import 'widgets/driver_offers_sheet.dart';
import 'widgets/ride_sheet_colors.dart';

/// Étapes de l'écran d'accueil client.
enum _Stage {
  /// Carte + pilule « Où allez-vous ? » (maquette 9).
  home,

  /// Recherche départ / destination (maquette 10).
  search,

  /// Choix d'un point sur la carte (viseur central).
  pickOnMap,

  /// « Votre offre » : type de véhicule et prix (maquette 11).
  quote,

  /// Propositions des chauffeurs (maquette 12).
  offers,
}

/// Écran principal du client : carte, recherche, offre, propositions des
/// chauffeurs. Le suivi de course (maquettes 13-15) et la fin de course
/// (maquette 16) sont des pages poussées par-dessus ([RideTrackingPage],
/// [RideCompletedPage]).
///
/// Toutes les données transitent par l'API Moovi : recherche de lieux et
/// itinéraires (proxy Google), chauffeurs à proximité, création de course,
/// offres (temps réel Socket.IO), acceptation, suivi et paiement.
class MapPage extends StatefulWidget {
  /// Appelé par le bouton profil (en haut à droite) : bascule sur l'onglet Profil.
  final VoidCallback? onProfileTap;

  const MapPage({super.key, this.onProfileTap});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  static const _originLabel = 'Ma position';

  /// Libreville : centre utilisé tant que le GPS n'a pas de position.
  static const _defaultCenter = LatLng(0.4162, 9.4673);

  final Completer<GoogleMapController> _mapController = Completer();

  // Gère les deux champs (texte + focus), les suggestions et les lieux choisis.
  // Les requêtes Google Places passent par l'API (aucune clé dans l'app).
  late final PlaceSearchController _search = PlaceSearchController(
    PlacesService(),
    country: 'ga',
  );

  _Stage _stage = _Stage.home;

  LatLng? _currentPosition;

  /// Position approximative ou absente (message affiché sur la carte).
  String? _locationWarning;
  StreamSubscription<Position>? _positionSub;

  // Derniers lieux affichés sur la carte (pour ne réagir qu'aux vrais changements).
  LatLng? _shownOrigin;
  LatLng? _shownDestination;

  // Itinéraire départ -> destination (tracé, distance, durée, prix API).
  final DirectionsService directionsService = DirectionsService();
  RouteInfo? _route;
  Map<String, PriceEstimate> _priceEstimates = const {};
  Set<Polyline> polylines = {};
  int _routeRequest = 0;

  // Course planifiée (null = maintenant).
  DateTime? _scheduledAt;

  /// Prochaine course programmée (`scheduledRide` de `GET /api/rides/active`) :
  /// pas une course active, seulement une puce sur l'accueil.
  Map<String, dynamic>? _upcomingRide;

  // Course en recherche de chauffeur.
  String? _currentRideId;
  String _currentRideType = 'voiture';
  StreamSubscription<Map<String, dynamic>>? _rideSub;
  List<DriverOffer> _offers = const [];
  String? _selectingOfferId;
  bool _rideErrorShown = false;

  /// Suivi / fin de course affichés par-dessus la carte.
  bool _trackingOpen = false;

  // Choix d'un point sur la carte.
  SearchField _pickField = SearchField.destination;
  LatLng? _pickCenter;
  String _pickLabel = '';
  bool _pickLoading = false;
  int _pickRequest = 0;

  // Chauffeurs disponibles à proximité (API `GET /api/drivers/nearby`).
  List<Map<String, dynamic>> _drivers = const [];
  StreamSubscription<List<Map<String, dynamic>>>? _driversSub;

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
    _search.originFocus.addListener(_onOriginFocusChanged);
    VehicleMarkerIcons.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    _initLocation();
    _listenToDrivers();
    _resumeActiveRide();
  }

  @override
  void dispose() {
    _search.originFocus.removeListener(_onOriginFocusChanged);
    _search.removeListener(_onSearchChanged);
    _search.dispose(); // libère aussi les champs et les focus
    _driversSub?.cancel();
    _rideSub?.cancel();
    _positionSub?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Localisation
  // ---------------------------------------------------------------------------

  /// Position de départ sans jamais bloquer l'écran : dernière position
  /// connue, puis position GPS avec délai maximum, sinon Libreville. Le GPS
  /// continue ensuite de mettre la carte à jour dès qu'il capte.
  Future<void> _initLocation() async {
    String? problem;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        problem = 'Localisation désactivée : activez-la pour partir de votre position.';
      } else {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          problem = 'Permission de localisation refusée : choisissez votre départ à la main.';
        }
      }
    } catch (e) {
      problem = 'Localisation indisponible ($e).';
    }

    if (problem != null) {
      _applyPosition(null, warning: problem);
      return;
    }

    // 1. Dernière position connue : affichage immédiat.
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        _applyPosition(LatLng(last.latitude, last.longitude),
            warning: 'Position approximative, recherche du GPS…');
      }
    } catch (_) {}

    // 2. Position précise, 12 s au plus (sans signal, l'écran ne doit pas
    // tourner indéfiniment).
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      _applyPosition(LatLng(pos.latitude, pos.longitude));
    } catch (_) {
      if (_currentPosition == null) {
        _applyPosition(null,
            warning:
                'GPS sans signal : carte centrée sur Libreville. Votre position s\'affichera dès qu\'il capte.');
      }
    }

    // 3. Suivi : la position se met à jour dès que le GPS capte.
    _positionSub ??= Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 25,
      ),
    ).listen(
      (pos) => _applyPosition(LatLng(pos.latitude, pos.longitude)),
      onError: (_) {},
    );
  }

  void _applyPosition(LatLng? here, {String? warning}) {
    if (!mounted) return;
    final hadPrecise = _currentPosition != null && _locationWarning == null;
    if (hadPrecise && here == null) return;
    final first = _currentPosition == null || _locationWarning != null;
    setState(() {
      _currentPosition = here ?? _currentPosition ?? _defaultCenter;
      _locationWarning = warning;
    });
    if (here == null) return;
    // Les suggestions proches de l'utilisateur remontent en premier, et le
    // départ est la position actuelle tant qu'il ne le change pas.
    _search.biasLocation = here;
    if (_currentRideId != null || _trackingOpen) return;
    final originIsMe = _search.originText.text == _originLabel ||
        _search.originText.text.trim().isEmpty;
    if (first || originIsMe) _useCurrentLocationAsOrigin();
  }

  /// Remplit le champ de départ avec la position actuelle.
  void _useCurrentLocationAsOrigin() {
    final here = _currentPosition;
    if (here == null) return;

    // Écrire par code ne déclenche pas onChanged : le lieu reste valide.
    _search.originText.value = const TextEditingValue(
      text: _originLabel,
      selection: TextSelection.collapsed(offset: _originLabel.length),
    );
    _search.setPlace(SearchField.origin, here);
  }

  void _onOriginFocusChanged() {
    final ctrl = _search.originText;
    if (_search.originFocus.hasFocus) {
      // Tout sélectionner : l'utilisateur peut taper directement pour remplacer.
      ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    } else if (ctrl.text.trim().isEmpty) {
      // Champ laissé vide : on revient à la position actuelle.
      _useCurrentLocationAsOrigin();
    }
  }

  // ---------------------------------------------------------------------------
  // Chauffeurs disponibles sur la carte
  // ---------------------------------------------------------------------------

  /// Chauffeurs à proximité, mis à jour en temps réel (déplacements via
  /// `driver:location_updated`). Suspendu pendant le suivi d'une course.
  void _listenToDrivers() {
    _driversSub?.cancel();
    _driversSub = NearbyDriversService().getDrivers(() {
      final pos = _currentPosition;
      return pos == null
          ? null
          : (latitude: pos.latitude, longitude: pos.longitude);
    }).listen((drivers) {
      if (mounted) setState(() => _drivers = drivers);
    }, onError: (_) {});
  }

  void _pauseDrivers() {
    _driversSub?.cancel();
    _driversSub = null;
  }

  Set<Marker> _buildMarkers() {
    final markers = <Marker>{};

    for (final d in _drivers) {
      final lat = asNum(d['latitude']);
      final lng = asNum(d['longitude']);
      if (lat == null || lng == null) continue;
      final kind = vehicleKindFromData(d);
      markers.add(Marker(
        markerId: MarkerId('driver_${d['id']}'),
        position: LatLng(lat.toDouble(), lng.toDouble()),
        icon: VehicleMarkerIcons.forKind(kind),
        anchor: const Offset(0.5, 0.5),
        flat: true,
        rotation: kind == VehicleKind.voiture
            ? asNum(d['heading'])?.toDouble() ?? 0
            : 0,
        infoWindow: InfoWindow(
          title: d['vehicleLabel']?.toString() ??
              (kind == VehicleKind.moto ? 'Moto disponible' : 'Voiture disponible'),
          snippet: d['arrivalMinutes'] != null ? 'à ${d['arrivalMinutes']} min' : null,
        ),
      ));
    }

    if (_stage == _Stage.pickOnMap) return markers;

    final origin = _shownOrigin;
    final destination = _shownDestination;

    if (origin != null && origin != _currentPosition) {
      markers.add(Marker(
        markerId: const MarkerId('origin'),
        position: origin,
        icon: VehicleMarkerIcons.pickup,
        anchor: const Offset(0.5, 0.5),
        infoWindow: InfoWindow(title: _search.originText.text),
      ));
    }

    if (destination != null) {
      markers.add(Marker(
        markerId: const MarkerId('destination'),
        position: destination,
        icon: VehicleMarkerIcons.destination,
        anchor: const Offset(0.5, 0.5),
        infoWindow: InfoWindow(title: _search.destinationText.text),
      ));
    }

    return markers;
  }

  // ---------------------------------------------------------------------------
  // Recherche : réaction aux changements du contrôleur
  // ---------------------------------------------------------------------------
  Future<void> _onSearchChanged() async {
    final origin = _search.origin;
    final destination = _search.destination;
    if (origin == _shownOrigin && destination == _shownDestination) return;

    _shownOrigin = origin;
    _shownDestination = destination;

    if (!mounted) return;
    setState(() {
      if (destination == null || origin == null) {
        _routeRequest++;
        polylines = {};
        _route = null;
        _priceEstimates = const {};
      }
    });
    if (_stage != _Stage.pickOnMap) _updateCamera();

    if (origin != null && destination != null) {
      await tracerItineraire();
    }
  }

  /// Itinéraire via l'API (tracé, distance, durée et prix recommandés).
  Future<void> tracerItineraire() async {
    final origin = _shownOrigin;
    final destination = _shownDestination;
    if (origin == null || destination == null) return;
    final id = ++_routeRequest;

    try {
      final info = await directionsService.getRoute(origin, destination);
      if (!mounted || id != _routeRequest) return;
      // Le trajet a pu changer pendant le calcul.
      if (origin != _shownOrigin || destination != _shownDestination) return;

      setState(() {
        _route = info;
        _priceEstimates = {
          for (final e in info.priceEstimates)
            if (kRideTypes.contains(e.rideType)) e.rideType: e,
        };
        polylines = {
          Polyline(
            polylineId: const PolylineId("bordure"),
            points: info.points,
            color: AppRouteColors.border,
            width: 9,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            jointType: JointType.round,
            zIndex: 0,
          ),
          Polyline(
            polylineId: const PolylineId("trajet"),
            points: info.points,
            color: RideColors.orange,
            width: 5,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            jointType: JointType.round,
            zIndex: 1,
          ),
        };
      });
    } catch (e) {
      if (!mounted || id != _routeRequest) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Impossible de tracer le trajet : ${errorMessage(e)}")),
      );
    }
  }

  String get _distanceText => _route?.distanceText ?? '';
  String get _durationText => _route?.durationText ?? '';

  String get _originAddress {
    final t = _search.originText.text.trim();
    return t.isNotEmpty ? t : 'Point de départ';
  }

  String get _destinationAddress {
    final t = _search.destinationText.text.trim();
    return t.isNotEmpty ? t : 'Destination';
  }

  // ---------------------------------------------------------------------------
  // Navigation entre les étapes
  // ---------------------------------------------------------------------------
  void _openSearch() {
    setState(() => _stage = _Stage.search);
    if (_search.destination == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _stage == _Stage.search) {
          _search.destinationFocus.requestFocus();
        }
      });
    }
  }

  void _closeSearch() {
    FocusScope.of(context).unfocus();
    _search.dismissSuggestions();
    setState(() => _stage = _Stage.home);
  }

  /// Passe à « Votre offre » dès que départ et destination sont connus.
  void _maybeGoToQuote() {
    if (_search.origin == null || _search.destination == null) return;
    if (_currentRideId != null) return;
    FocusScope.of(context).unfocus();
    _checkScheduleStillValid();
    setState(() => _stage = _Stage.quote);
    _updateCamera();
  }

  /// L'heure planifiée doit rester à plus de 15 min : sinon « Maintenant ».
  void _checkScheduleStillValid() {
    final at = _scheduledAt;
    if (at == null || !at.isBefore(DateTime.now().add(kScheduleMinDelay))) return;
    setState(() => _scheduledAt = null);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text(
        'L\'heure planifiée est trop proche : la course est repassée en « Maintenant ».',
      ),
    ));
  }

  Future<void> _onSuggestionTap(PlaceSuggestion s) async {
    // Remplit le champ actif, ferme le clavier, récupère les coordonnées.
    final latLng = await _search.pickSuggestion(s);
    if (latLng == null || !mounted) return;
    _maybeGoToQuote();
  }

  void _onKnownPlaceTap(KnownPlace place) {
    // Un lieu enregistré / récent va dans le champ actif (destination par défaut).
    _search.fillPlace(_search.active, place.fieldText, place.position);
    _maybeGoToQuote();
  }

  void _onClear(SearchField field) {
    _search.clear(field);
    _search.focusFor(field).requestFocus();
  }

  Future<void> _onScheduleTap() async {
    final choice = await showSchedulePicker(context, initial: _scheduledAt);
    if (choice == null || !mounted) return;
    setState(() => _scheduledAt = choice.at);
  }

  // ---------------------------------------------------------------------------
  // Choix d'un point sur la carte
  // ---------------------------------------------------------------------------
  Future<void> _startPickOnMap(SearchField field) async {
    FocusScope.of(context).unfocus();
    _search.dismissSuggestions();
    final start = (field == SearchField.origin ? _search.origin : _search.destination) ??
        _currentPosition;
    setState(() {
      _pickField = field;
      _stage = _Stage.pickOnMap;
      _pickCenter = start;
      _pickLabel = '';
    });
    if (start != null) {
      final c = await _mapController.future;
      await c.animateCamera(CameraUpdate.newLatLngZoom(start, 17));
      _resolvePickAddress();
    }
  }

  void _onCameraMove(CameraPosition position) {
    if (_stage != _Stage.pickOnMap) return;
    _pickCenter = position.target;
  }

  void _onCameraIdle() {
    if (_stage != _Stage.pickOnMap) return;
    _resolvePickAddress();
  }

  Future<void> _resolvePickAddress() async {
    final center = _pickCenter;
    if (center == null) return;
    final id = ++_pickRequest;
    setState(() => _pickLoading = true);
    final address = await _search.addressFor(center);
    if (!mounted || id != _pickRequest) return;
    setState(() {
      _pickLoading = false;
      _pickLabel = address ?? _coordinatesLabel(center);
    });
  }

  String _coordinatesLabel(LatLng p) =>
      'Point sur la carte (${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)})';

  void _confirmPick() {
    final center = _pickCenter;
    if (center == null) return;
    final label = _pickLabel.isNotEmpty ? _pickLabel : _coordinatesLabel(center);
    _search.fillPlace(_pickField, label, center);
    setState(() => _stage = _Stage.search);
    _updateCamera();
    _maybeGoToQuote();
  }

  void _cancelPick() {
    _pickRequest++;
    setState(() {
      _stage = _Stage.search;
      _pickLoading = false;
    });
    _updateCamera();
  }

  // ---------------------------------------------------------------------------
  // Course : création, offres, acceptation
  // ---------------------------------------------------------------------------

  /// Reprend la course en cours du passager (application relancée) :
  /// recherche → propositions ; acceptée / en cours → suivi ; terminée non
  /// réglée → fin de course.
  ///
  /// Seul `ride` est repris : une course programmée encore lointaine
  /// (`scheduledRide`) n'est qu'affichée en puce sur l'accueil.
  Future<void> _resumeActiveRide() async {
    Map<String, dynamic>? ride;
    try {
      final active = await DriverService.instance
          .getActiveAndScheduledRide(role: 'passenger');
      ride = active.ride;
      if (mounted) setState(() => _upcomingRide = active.scheduledRide);
    } catch (_) {
      return;
    }
    if (ride == null || !mounted) return;
    _openRide(ride);
  }

  /// Recherche → propositions ; acceptée / en cours / terminée → suivi.
  void _openRide(Map<String, dynamic> ride) {
    final status = ride['status']?.toString();
    if (status == RideStatus.searching) {
      _restorePlaces(ride);
      _startWatchingRide(
        ride['id'].toString(),
        rideType: ride['rideType']?.toString() ?? 'voiture',
        scheduledAt: rideScheduledAt(ride),
      );
      return;
    }
    _openTracking(ride);
  }

  /// Met à jour la puce « Course prévue le … » (sans reprendre de course).
  Future<void> _refreshUpcomingRide() async {
    try {
      final active = await DriverService.instance
          .getActiveAndScheduledRide(role: 'passenger');
      if (mounted) setState(() => _upcomingRide = active.scheduledRide);
    } catch (_) {}
  }

  /// Remet départ et destination d'une course existante dans les champs.
  void _restorePlaces(Map<String, dynamic> ride) {
    final dep = _latLngOf(ride['departure']);
    final dest = _latLngOf(ride['destination']);
    if (dep != null) {
      _search.fillPlace(SearchField.origin,
          ride['departureAddress']?.toString() ?? 'Point de départ', dep);
    }
    if (dest != null) {
      _search.fillPlace(SearchField.destination,
          ride['destinationAddress']?.toString() ?? 'Destination', dest);
    }
  }

  static LatLng? _latLngOf(dynamic value) {
    if (value is! Map) return null;
    final lat = asNum(value['latitude']);
    final lng = asNum(value['longitude']);
    if (lat == null || lng == null) return null;
    return LatLng(lat.toDouble(), lng.toDouble());
  }

  void _onRideCreated(RideOption option, double price, String? rideId) {
    if (rideId == null) return;
    _startWatchingRide(rideId, rideType: option.id, scheduledAt: _scheduledAt);
  }

  /// Propositions des chauffeurs et statut de la course, en temps réel
  /// (`ride:offer_received`, `ride:offer_withdrawn`, `ride:accepted`,
  /// `ride:cancelled`, `ride:expired`…).
  void _startWatchingRide(String rideId,
      {required String rideType, DateTime? scheduledAt}) {
    _rideSub?.cancel();
    setState(() {
      _currentRideId = rideId;
      _currentRideType = rideType;
      _scheduledAt = scheduledAt;
      _offers = const [];
      _selectingOfferId = null;
      _rideErrorShown = false;
      _stage = _Stage.offers;
    });
    _rideSub = watchRideWithOffers(rideId).listen(
      _onRideUpdate,
      onError: _onRideError,
    );
  }

  void _stopWatchingRide() {
    _rideSub?.cancel();
    _rideSub = null;
  }

  void _onRideUpdate(Map<String, dynamic> ride) {
    if (!mounted || ride['id']?.toString() != _currentRideId) return;
    _rideErrorShown = false;
    final status = ride['status']?.toString();
    switch (status) {
      case RideStatus.searching:
        final offers = [
          for (final o in (ride['offers'] as List? ?? const []).whereType<Map>())
            if (o['status']?.toString() == 'pending')
              DriverOffer.fromMap(
                  o['id'].toString(), Map<String, dynamic>.from(o)),
        ];
        setState(() => _offers = offers);
      case RideStatus.expired:
        _endSearch(
          'Aucun chauffeur n\'a répondu à temps. Ajustez votre prix et relancez la recherche.',
          backToQuote: true,
        );
      case RideStatus.cancelled:
        _endSearch(
          ride['cancelledBy'] == 'admin'
              ? 'Votre demande a été annulée par le support Moovi.'
              : 'Votre demande de course a été annulée.',
          backToQuote: true,
        );
      default:
        // Acceptée (éventuellement depuis un autre appareil), en cours…
        if (status == null) return;
        final driverId = ride['driverId']?.toString();
        final chosen = _offers
            .where((o) =>
                o.id == _selectingOfferId ||
                (driverId != null && o.driverId == driverId))
            .firstOrNull;
        _openTracking(ride, offer: chosen);
    }
  }

  void _onRideError(Object e) {
    if (!mounted) return;
    if (e is ApiException && (e.statusCode == 403 || e.statusCode == 404)) {
      _endSearch('Cette course n\'est plus disponible.', backToQuote: true);
      return;
    }
    // Erreur passagère : le flux réessaie tout seul, on le signale une fois.
    if (_rideErrorShown) return;
    _rideErrorShown = true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Connexion instable : ${errorMessage(e)}'),
    ));
  }

  /// Fin de la recherche sans chauffeur : retour à « Votre offre ».
  void _endSearch(String message, {bool backToQuote = false}) {
    _stopWatchingRide();
    if (!mounted) return;
    setState(() {
      _currentRideId = null;
      _offers = const [];
      _selectingOfferId = null;
      _stage = backToQuote &&
              _search.origin != null &&
              _search.destination != null
          ? _Stage.quote
          : _Stage.home;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    _refreshUpcomingRide();
  }

  Future<void> _cancelSearch() async {
    final rideId = _currentRideId;
    if (rideId == null) {
      setState(() => _stage = _Stage.quote);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la recherche ?'),
        content: const Text(
          'Votre demande sera retirée et les chauffeurs ne pourront plus vous faire d\'offre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuer'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annuler la course'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _currentRideId != rideId) return;
    try {
      await DriverService.instance
          .cancelRide(rideId, reason: 'Annulée par le passager');
      _endSearch('Recherche annulée.', backToQuote: true);
    } catch (e) {
      if (!mounted) return;
      // Ex. un chauffeur vient d'être attribué : le flux bascule sur le suivi.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Annulation impossible : ${errorMessage(e)}'),
      ));
    }
  }

  Future<void> _acceptDriver(DriverOffer offer) async {
    final rideId = _currentRideId;
    if (rideId == null || _selectingOfferId != null) return;
    setState(() => _selectingOfferId = offer.id);

    try {
      // Attribution atomique : l'API rejette les autres offres.
      final ride = await DriverService.instance.acceptDriverOffer(
        rideId: rideId,
        offerId: offer.id,
      );
      if (!mounted) return;
      _openTracking(ride, offer: offer);
    } catch (e) {
      if (!mounted) return;
      setState(() => _selectingOfferId = null); // réactive « Choisir »
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Impossible de choisir ce chauffeur : ${errorMessage(e)}'),
      ));
    }
  }

  /// Suivi de la course (statuts accepted → driver_arrived → in_progress
  /// → completed / cancelled), puis fin de course.
  Future<void> _openTracking(Map<String, dynamic> ride, {DriverOffer? offer}) async {
    if (_trackingOpen || !mounted) return;
    _trackingOpen = true;
    _stopWatchingRide();
    _pauseDrivers();

    final rideId = ride['id']?.toString() ?? _currentRideId ?? '';
    final pickup = _latLngOf(ride['departure']) ?? _shownOrigin ?? _currentPosition ?? _defaultCenter;
    final destination = _latLngOf(ride['destination']) ?? _shownDestination ?? pickup;
    final from = ride['departureAddress']?.toString() ?? _originAddress;
    final to = ride['destinationAddress']?.toString() ?? _destinationAddress;
    final distanceText = _distanceText.isNotEmpty
        ? _distanceText
        : ride['distance']?.toString() ?? '';
    final durationText = _durationText.isNotEmpty
        ? _durationText
        : ride['duration']?.toString() ?? '';

    final Widget page;
    if (ride['status']?.toString() == RideStatus.completed) {
      page = RideCompletedPage(
        rideId: rideId,
        amount: (asNum(ride['amountDue']) ?? asNum(ride['finalPrice']) ?? 0).round(),
        from: from,
        to: to,
        distanceText: distanceText,
        durationText: durationText,
        initialRide: ride,
      );
    } else {
      page = RideTrackingPage(
        rideId: rideId,
        pickup: pickup,
        destination: destination,
        from: from,
        to: to,
        offer: offer,
        rideType: ride['rideType']?.toString() ?? _currentRideType,
        distanceText: distanceText,
        durationText: durationText,
        initialRide: ride,
      );
    }

    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _trackingOpen = false;
    if (mounted) _resetAfterRide();
  }

  /// Retour à l'accueil après une course (terminée ou annulée).
  void _resetAfterRide() {
    _stopWatchingRide();
    _search.clear(SearchField.destination);
    _search.dismissSuggestions();
    setState(() {
      _stage = _Stage.home;
      _currentRideId = null;
      _offers = const [];
      _selectingOfferId = null;
      _scheduledAt = null;
      _routeRequest++;
      polylines = {};
      _route = null;
      _priceEstimates = const {};
    });
    _useCurrentLocationAsOrigin();
    _updateCamera();
    _listenToDrivers();
    _refreshUpcomingRide();
  }

  /// Bouton retour système : remonte d'une étape.
  void _onSystemBack() {
    switch (_stage) {
      case _Stage.home:
        break;
      case _Stage.search:
        _closeSearch();
      case _Stage.pickOnMap:
        _cancelPick();
      case _Stage.quote:
        setState(() => _stage = _Stage.search);
      case _Stage.offers:
        _cancelSearch();
    }
  }

  // ---------------------------------------------------------------------------
  // Caméra
  // ---------------------------------------------------------------------------
  Future<void> _updateCamera() async {
    final controller = await _mapController.future;
    final from = _shownOrigin ?? _currentPosition;
    final to = _shownDestination;

    try {
      if (to == null) {
        if (from != null) {
          await controller.animateCamera(CameraUpdate.newLatLngZoom(from, 15.5));
        }
        return;
      }
      if (from == null) {
        await controller.animateCamera(CameraUpdate.newLatLngZoom(to, 16));
        return;
      }

      final bounds = LatLngBounds(
        southwest: LatLng(
          math.min(from.latitude, to.latitude),
          math.min(from.longitude, to.longitude),
        ),
        northeast: LatLng(
          math.max(from.latitude, to.latitude),
          math.max(from.longitude, to.longitude),
        ),
      );
      await controller.animateCamera(CameraUpdate.newLatLngBounds(bounds, 80));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  /// Marge basse : la barre d'onglets recouvre le bas de la carte.
  double _navInset(BuildContext context) => mooviNavBarInset(context);

  @override
  Widget build(BuildContext context) {
    final position = _currentPosition;

    if (position == null) {
      // Quelques instants au plus : _initLocation finit toujours par une position.
      return const Scaffold(
        backgroundColor: Color(0xFF242120),
        body: Center(child: CircularProgressIndicator(color: RideColors.orange)),
      );
    }

    final media = MediaQuery.of(context);
    final top = media.padding.top;
    final navInset = _navInset(context);

    return PopScope(
      canPop: _stage == _Stage.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onSystemBack();
      },
      child: Stack(
        children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(target: position, zoom: 15.5),
            style: kMooviDarkMapStyle,
            onMapCreated: (c) {
              if (!_mapController.isCompleted) _mapController.complete(c);
            },
            onCameraMove: _onCameraMove,
            onCameraIdle: _onCameraIdle,
            polylines: _stage == _Stage.pickOnMap ? const {} : polylines,
            markers: _buildMarkers(),
            padding: EdgeInsets.only(top: top + 70, bottom: navInset),
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            mapType: MapType.normal,
            buildingsEnabled: false,
            indoorViewEnabled: false,
            trafficEnabled: false,
            compassEnabled: false,
            rotateGesturesEnabled: false,
            tiltGesturesEnabled: false,
            zoomGesturesEnabled: true,
            scrollGesturesEnabled: true,
            onTap: (_) {
              if (_stage == _Stage.search) {
                _closeSearch();
              } else {
                FocusScope.of(context).unfocus();
                _search.dismissSuggestions();
              }
            },
          ),

          // Petit logo en haut (maquettes 9 à 12)
          if (_stage != _Stage.pickOnMap)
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

          if (_stage == _Stage.home)
            Positioned(
              top: top + 24,
              left: 16,
              right: 16,
              child: HomeSearchBar(
                onSearchTap: _openSearch,
                onScheduleTap: _onScheduleTap,
                scheduleLabel: _scheduledAt == null
                    ? 'Maintenant'
                    : formatScheduleChip(_scheduledAt!),
                onProfileTap: widget.onProfileTap,
              ),
            ),

          if (_stage == _Stage.home &&
              _upcomingRide != null &&
              rideScheduledAt(_upcomingRide!) != null)
            Positioned(
              top: top + 88,
              left: 16,
              right: 16,
              child: Center(
                child: ScheduledRideChip(
                  at: rideScheduledAt(_upcomingRide!)!,
                  onTap: () => _openRide(_upcomingRide!),
                ),
              ),
            ),

          if (_stage == _Stage.home && _locationWarning != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: navInset,
              child: _LocationWarning(
                message: _locationWarning!,
                onRetry: _initLocation,
              ),
            ),

          if (_stage == _Stage.search)
            Positioned(
              top: top + 30,
              left: 20,
              right: 20,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    220.0,
                    media.size.height -
                        top -
                        30 -
                        math.max(navInset, media.viewInsets.bottom + 16),
                  ),
                ),
                child: RideSearchPanel(
                  search: _search,
                  onSuggestionTap: _onSuggestionTap,
                  onKnownPlaceTap: _onKnownPlaceTap,
                  onPickOnMap: _startPickOnMap,
                  onClear: _onClear,
                ),
              ),
            ),

          if (_stage == _Stage.pickOnMap)
            Positioned.fill(
              child: MapPickOverlay(
                title: _pickField == SearchField.origin
                    ? 'Point de départ'
                    : 'Destination',
                addressLabel: _pickLabel.isEmpty
                    ? 'Déplacez la carte pour placer le repère'
                    : _pickLabel,
                loading: _pickLoading,
                onConfirm: _confirmPick,
                onCancel: _cancelPick,
                bottomInset: navInset,
              ),
            ),

          if (_stage == _Stage.quote &&
              _shownOrigin != null &&
              _shownDestination != null)
            Positioned(
              left: 20,
              right: 20,
              bottom: navInset,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(300.0, media.size.height - top - 30 - navInset),
                ),
                child: RideSelectionSheet(
                  departureLat: _shownOrigin!.latitude,
                  departureLng: _shownOrigin!.longitude,
                  destinationLat: _shownDestination!.latitude,
                  destinationLng: _shownDestination!.longitude,
                  departureAddress: _originAddress,
                  destinationAddress: _destinationAddress,
                  distanceText: _distanceText,
                  durationText: _durationText,
                  distanceMeters: _route?.distanceMeters,
                  durationSeconds: _route?.duration.inSeconds,
                  polyline: _route?.encodedPolyline,
                  priceEstimates: _priceEstimates,
                  scheduledAt: _scheduledAt,
                  onBack: () => setState(() => _stage = _Stage.search),
                  onScheduleExpired: () => setState(() => _scheduledAt = null),
                  onConfirm: _onRideCreated,
                ),
              ),
            ),

          // Propositions des chauffeurs en direct (API + Socket.IO)
          if (_stage == _Stage.offers && _currentRideId != null)
            Positioned(
              top: top + 30,
              left: 20,
              right: 20,
              bottom: 0,
              child: DriverOffersSheet(
                key: ValueKey(_currentRideId),
                offers: _offers,
                onSelect: _acceptDriver,
                onBack: _cancelSearch,
                from: _originAddress,
                to: _destinationAddress,
                durationText: _durationText,
                distanceText: _distanceText,
                selectingId: _selectingOfferId,
                scheduledLabel: _scheduledAt == null
                    ? null
                    : 'Course prévue le ${formatDayMonthHour(_scheduledAt!)}',
                bottomPadding: navInset,
              ),
            ),
        ],
      ),
    );
  }
}

/// Bandeau « position approximative / GPS indisponible ».
class _LocationWarning extends StatelessWidget {
  const _LocationWarning({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFFF4E5),
      borderRadius: BorderRadius.circular(12),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(children: [
          const Icon(Icons.gps_not_fixed, color: Color(0xFFB26A00), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style: const TextStyle(fontSize: 12, color: Color(0xFF7A4A00))),
          ),
          TextButton(onPressed: onRetry, child: const Text('Réessayer')),
        ]),
      ),
    );
  }
}

/// Couleur de la bordure du tracé (lisible sur la carte sombre).
class AppRouteColors {
  AppRouteColors._();
  static const Color border = Color(0xFF7A3E05);
}
