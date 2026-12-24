import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../functions.dart';
import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../services/driver_service.dart';
import '../services/itinéraire/directions_service.dart';
import '../services/session.dart';
import '../theme/moovi_countries.dart';
import '../theme/moovi_tokens.dart';
import '../widgets/user_bottom_nav_bar.dart';
import 'data_service.dart';
import 'place_search_controller.dart';
import 'places_service.dart';
import 'ride/home_widgets.dart';
import 'ride/ride_cards.dart';
import 'ride/ride_style.dart';
import 'ride/ride_tracking_page.dart';
import 'ride/schedule_picker.dart';
import 'ride/search_panel.dart';
import 'ride/vehicle_markers.dart';
import 'widgets/driver_offers_sheet.dart';
import 'widgets/ride_sheet_colors.dart';

/// Étapes de l'écran d'accueil client.
enum _Stage {
  /// Carte + pilule « Où aller ? » (maquette 77).
  home,

  /// Recherche départ / destination (maquette 78).
  search,

  /// Choix d'un point sur la carte (viseur central).
  pickOnMap,

  /// Catégorie et prix (maquette 79).
  quote,

  /// Propositions des chauffeurs (maquette 80).
  offers,
}

/// Écran principal du client : carte, recherche, offre, propositions des
/// chauffeurs. Le suivi de course et la fin de course (maquettes 81 à 101
/// et 88) sont des pages poussées par-dessus ([RideTrackingPage]).
///
/// Sur l'offre et les propositions (maquettes 79 et 80), le panneau du bas
/// est affiché dans l'Overlay au-dessus de la barre d'onglets, qu'il masque :
/// la carte garde son état et l'écran n'a pas à modifier la barre.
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

  /// Centre de la carte tant que le GPS n'a pas de position : grande ville
  /// du pays de l'utilisateur (code ISO de `moovi_countries.dart`).
  static const _cityCenters = <String, LatLng>{
    'TG': LatLng(6.1319, 1.2228),
    'GA': LatLng(0.4162, 9.4673),
    'SN': LatLng(14.7167, -17.4677),
    'MA': LatLng(33.5731, -7.5898),
  };

  /// Pays de l'utilisateur : recherche de lieux et centre par défaut.
  late final MooviCountry _country = _userCountry();

  LatLng get _defaultCenter =>
      _cityCenters[_country.iso2] ??
      _cityCenters[kDefaultCountry.iso2] ??
      _cityCenters.values.first;

  static MooviCountry _userCountry() {
    final user = AppSession.instance.currentUser;
    return countryForCode(user?.raw['country']?.toString()) ??
        countryForPhone(user?.phoneNumber) ??
        kDefaultCountry;
  }

  final Completer<GoogleMapController> _mapController = Completer();

  // Gère les deux champs (texte + focus), les suggestions et les lieux choisis.
  // Les requêtes Google Places passent par l'API (aucune clé dans l'app).
  late final PlaceSearchController _search = PlaceSearchController(
    PlacesService(),
    country: _country.iso2.toLowerCase(),
  );

  _Stage _stage = _Stage.home;

  LatLng? _currentPosition;

  /// Position GPS réelle connue (sinon : centre par défaut).
  bool _hasFix = false;

  /// Position approximative ou absente (message affiché sur la carte).
  String? _locationWarning;
  StreamSubscription<Position>? _positionSub;

  // Derniers lieux affichés sur la carte (pour ne réagir qu'aux vrais changements).
  LatLng? _shownOrigin;
  LatLng? _shownDestination;

  // Itinéraire départ -> destination (tracé, distance, durée, prix API).
  RouteInfo? _route;
  Map<String, RidePriceEstimate> _priceEstimates = const {};
  Set<Polyline> polylines = {};
  int _routeRequest = 0;
  bool _routeLoading = false;

  // Course planifiée (null = maintenant).
  DateTime? _scheduledAt;

  /// Prochaine course programmée (`scheduledRide` de `GET /api/rides/active`) :
  /// pas une course active, seulement une puce sur l'accueil.
  Map<String, dynamic>? _upcomingRide;

  // Course en recherche de chauffeur.
  String? _currentRideId;
  String _currentRideType = 'voiture';

  /// Monnaie de la course en recherche (champ `currency`).
  String? _rideCurrency;
  StreamSubscription<Map<String, dynamic>>? _rideSub;
  List<DriverOffer> _offers = const [];
  String? _selectingOfferId;
  bool _rideErrorShown = false;

  /// Heure serveur − heure de l'appareil (`serverTime`), pour que le compte
  /// à rebours des offres (15 s) ne dépende pas de l'horloge du téléphone.
  Duration _clockOffset = Duration.zero;
  String? _lastServerTime;

  /// Première réception de chaque version d'offre (repli sans `expiresAt`).
  final Map<String, DateTime> _offerFirstSeen = {};

  /// Versions d'offres expirées (clé [DriverOffer.key]) : plus affichées.
  final Set<String> _expiredOffers = {};

  /// Suivi / fin de course affichés par-dessus la carte.
  bool _trackingOpen = false;

  // Choix d'un point sur la carte.
  SearchField _pickField = SearchField.destination;
  LatLng? _pickCenter;
  String _pickLabel = '';
  bool _pickLoading = false;

  /// Le point visé est hors de la zone de service du pays de l'utilisateur :
  /// il ne peut pas être confirmé.
  bool _pickOutside = false;
  int _pickRequest = 0;

  // Chauffeurs disponibles à proximité (API `GET /api/drivers/nearby`).
  List<Map<String, dynamic>> _drivers = const [];
  StreamSubscription<List<Map<String, dynamic>>>? _driversSub;

  // Panneau du bas des maquettes 79 / 80, dans l'Overlay (au-dessus de la
  // barre d'onglets).
  final OverlayPortalController _sheetPortal = OverlayPortalController();
  double _sheetHeight = 0;

  /// Message affiché au-dessus du panneau (les SnackBar seraient cachées
  /// dessous).
  String? _panelMessage;
  Timer? _panelMessageTimer;

  @override
  void initState() {
    super.initState();
    _sheetPortal.show();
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
    _panelMessageTimer?.cancel();
    super.dispose();
  }

  bool get _sheetStage => _stage == _Stage.quote || _stage == _Stage.offers;

  /// Message à l'utilisateur : au-dessus du panneau sur l'offre et les
  /// propositions, en SnackBar ailleurs.
  void _notify(String message) {
    if (!mounted) return;
    if (_sheetStage) {
      _panelMessageTimer?.cancel();
      setState(() => _panelMessage = message);
      _panelMessageTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _panelMessage = null);
      });
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // Localisation
  // ---------------------------------------------------------------------------

  /// Position de départ sans jamais bloquer l'écran : dernière position
  /// connue, puis position GPS avec délai maximum, sinon grande ville du
  /// pays. Le GPS continue ensuite de mettre la carte à jour dès qu'il capte.
  Future<void> _initLocation() async {
    String? problem;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        problem =
            'Localisation désactivée : activez-la pour partir de votre position.';
      } else {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          problem =
              'Permission de localisation refusée : choisissez votre départ à la main.';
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
      if (_currentPosition == null || !_hasFix) {
        _applyPosition(null,
            warning:
                'GPS sans signal : votre position s\'affichera dès qu\'il capte.');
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
      if (here != null) _hasFix = true;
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
    if (here == null || !_hasFix) return;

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
      ctrl.selection =
          TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    } else if (ctrl.text.trim().isEmpty) {
      // Champ laissé vide : on revient à la position actuelle.
      _useCurrentLocationAsOrigin();
    }
  }

  /// Bouton « recentrer » : revient sur la position de l'utilisateur.
  Future<void> _recenter() async {
    if (!_hasFix) {
      _notify('Recherche de votre position…');
      _initLocation();
      return;
    }
    final here = _currentPosition;
    if (here == null) return;
    final c = await _mapController.future;
    try {
      await c.animateCamera(CameraUpdate.newLatLngZoom(here, 15.5));
    } catch (_) {}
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

  /// Délai d'approche du chauffeur le plus proche de chaque catégorie
  /// jusqu'au point de départ : `arrivalMinutes` de l'API quand le départ
  /// est la position du client (base de la recherche), sinon estimation
  /// selon la distance. Un véhicule Confort compte aussi pour la catégorie
  /// Voiture (l'API lui propose ces courses).
  Map<String, int?> get _categoryEta {
    final pickup = _shownOrigin ?? _currentPosition;
    final here = _currentPosition;
    if (pickup == null) return const {};
    final pickupIsHere = here != null &&
        Geolocator.distanceBetween(here.latitude, here.longitude,
                pickup.latitude, pickup.longitude) <
            150;
    final result = <String, int?>{};
    for (final d in _drivers) {
      final lat = asNum(d['latitude'])?.toDouble();
      final lng = asNum(d['longitude'])?.toDouble();
      if (lat == null || lng == null) continue;
      final announced = asNum(d['arrivalMinutes'])?.toInt();
      final eta = pickupIsHere && announced != null
          ? announced
          : ContactService.etaMinutes(
              lat, lng, pickup.latitude, pickup.longitude);
      for (final served in rideTypeFromData(d).servedRideTypes) {
        final best = result[served.apiValue];
        if (best == null || eta < best) result[served.apiValue] = eta;
      }
    }
    return result;
  }

  Set<Marker> _buildMarkers() {
    final markers = <Marker>{};
    final showDrivers = _stage == _Stage.home || _stage == _Stage.search;

    if (showDrivers) {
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
          flat: kind == VehicleKind.voiture,
          rotation: kind == VehicleKind.voiture
              ? asNum(d['heading'])?.toDouble() ?? 0
              : 0,
          infoWindow: InfoWindow(
            title: d['vehicleLabel']?.toString() ??
                '${rideTypeFromData(d).label} disponible',
            snippet: d['arrivalMinutes'] != null
                ? 'à ${d['arrivalMinutes']} min'
                : null,
          ),
        ));
      }
    }

    if (_stage == _Stage.pickOnMap) return markers;

    final origin = _shownOrigin;
    final destination = _shownDestination;
    final here = _currentPosition;
    final originIsHere = origin == null || origin == here;

    // Position du client (rond orange-rouge à flèche), ou départ choisi.
    if (_hasFix && here != null && (originIsHere || !_sheetStage)) {
      markers.add(Marker(
        markerId: const MarkerId('me'),
        position: here,
        icon: VehicleMarkerIcons.pickup,
        anchor: const Offset(0.5, 0.5),
        zIndexInt: 1,
        infoWindow: const InfoWindow(title: 'Votre position'),
      ));
    }
    if (origin != null && origin != here && _stage != _Stage.home) {
      markers.add(Marker(
        markerId: const MarkerId('origin'),
        position: origin,
        icon: VehicleMarkerIcons.pickup,
        anchor: const Offset(0.5, 0.5),
        zIndexInt: 1,
        infoWindow: InfoWindow(title: _search.originText.text),
      ));
    }

    if (destination != null && _stage != _Stage.home) {
      markers.add(Marker(
        markerId: const MarkerId('destination'),
        position: destination,
        icon: VehicleMarkerIcons.destination,
        anchor: const Offset(0.5, 0.5),
        zIndexInt: 1,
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
        _routeLoading = false;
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
    setState(() => _routeLoading = true);

    try {
      final result = await computeRideRoute(origin, destination);
      if (!mounted || id != _routeRequest) return;
      // Le trajet a pu changer pendant le calcul.
      if (origin != _shownOrigin || destination != _shownDestination) return;
      final info = result.route;

      setState(() {
        _routeLoading = false;
        _route = info;
        _priceEstimates = result.prices;
        polylines = {
          Polyline(
            polylineId: const PolylineId('trajet'),
            points: info.points,
            color: MooviColors2.accent,
            width: 4,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            jointType: JointType.round,
          ),
        };
      });
    } catch (e) {
      if (!mounted || id != _routeRequest) return;
      setState(() => _routeLoading = false);
      _notify('Impossible de tracer le trajet : ${errorMessage(e)}');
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
    _updateCamera();
  }

  /// Passe à l'offre dès que départ et destination sont connus.
  void _maybeGoToQuote() {
    if (_search.origin == null || _search.destination == null) return;
    if (_currentRideId != null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _stage = _Stage.quote;
      _panelMessage = null;
    });
    _checkScheduleStillValid();
    _updateCamera();
  }

  /// L'heure planifiée doit rester à plus de 15 min : sinon « Maintenant ».
  void _checkScheduleStillValid() {
    final at = _scheduledAt;
    if (at == null || !at.isBefore(DateTime.now().add(kScheduleMinDelay))) {
      return;
    }
    setState(() => _scheduledAt = null);
    _notify(
        'L\'heure planifiée est trop proche : la course est repassée en « Maintenant ».');
  }

  Future<void> _onSuggestionTap(PlaceSuggestion s) async {
    // Remplit le champ actif, ferme le clavier, récupère les coordonnées.
    final latLng = await _search.pickSuggestion(s);
    if (latLng == null || !mounted) return;
    _maybeGoToQuote();
  }

  void _onKnownPlaceTap(KnownPlace place) {
    // Une destination récente va dans le champ actif (destination par défaut).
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
    final start =
        (field == SearchField.origin ? _search.origin : _search.destination) ??
            _currentPosition;
    setState(() {
      _pickField = field;
      _stage = _Stage.pickOnMap;
      _pickCenter = start;
      _pickLabel = '';
      _pickOutside = false;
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
    final lookup = await _search.lookupPoint(center);
    if (!mounted || id != _pickRequest) return;
    setState(() {
      _pickLoading = false;
      _pickOutside = lookup.outsideServiceArea;
      _pickLabel = lookup.outsideServiceArea
          ? (lookup.message ??
              'Ce lieu est en dehors de la zone desservie par Moovi.')
          : lookup.address ?? _coordinatesLabel(center);
    });
  }

  String _coordinatesLabel(LatLng p) =>
      'Point sur la carte (${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)})';

  void _confirmPick() {
    final center = _pickCenter;
    if (center == null || _pickOutside) return;
    final label =
        _pickLabel.isNotEmpty ? _pickLabel : _coordinatesLabel(center);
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
  /// recherche → propositions ; acceptée / en cours / terminée non réglée →
  /// suivi.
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
        currency: ride['currency']?.toString(),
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

  void _onRideCreated(RideOption option, int price, String? rideId) {
    if (rideId == null) return;
    _startWatchingRide(rideId, rideType: option.id, scheduledAt: _scheduledAt);
  }

  /// Propositions des chauffeurs et statut de la course, en temps réel
  /// (`ride:offer_received`, `ride:offer_withdrawn`, `ride:accepted`,
  /// `ride:cancelled`, `ride:expired`…).
  void _startWatchingRide(String rideId,
      {required String rideType, DateTime? scheduledAt, String? currency}) {
    _rideSub?.cancel();
    _offerFirstSeen.clear();
    _expiredOffers.clear();
    _lastServerTime = null;
    setState(() {
      _currentRideId = rideId;
      _currentRideType = rideType;
      _rideCurrency = currency;
      _scheduledAt = scheduledAt;
      _offers = const [];
      _selectingOfferId = null;
      _rideErrorShown = false;
      _panelMessage = null;
      _stage = _Stage.offers;
    });
    _updateCamera();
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
    final currency = ride['currency']?.toString();
    if (currency != null && currency != _rideCurrency) {
      setState(() => _rideCurrency = currency);
    }
    final status = ride['status']?.toString();
    switch (status) {
      case RideStatus.searching:
        setState(() => _offers = _liveOffers(ride));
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

  /// Offres en attente encore valables. Le décalage d'horloge n'est
  /// recalculé que lorsque `serverTime` change (une mise à jour locale du
  /// flux réutilise l'ancienne valeur).
  List<DriverOffer> _liveOffers(Map<String, dynamic> ride) {
    final rawOffers = (ride['offers'] as List? ?? const []).whereType<Map>();
    final serverTime = (ride['serverTime'] ??
            rawOffers
                .map((o) => o['serverTime'])
                .firstWhere((v) => v != null, orElse: () => null))
        ?.toString();
    if (serverTime != null && serverTime != _lastServerTime) {
      final at = asDate(serverTime);
      if (at != null) {
        _clockOffset = at.difference(DateTime.now());
        _lastServerTime = serverTime;
      }
    }
    final offers = <DriverOffer>[];
    for (final o in rawOffers) {
      if (o['status']?.toString() != 'pending') continue;
      final data = Map<String, dynamic>.from(o);
      final id = (data['id'] ?? data['offerId']).toString();
      final seenKey = '$id@${data['expiresAt'] ?? data['timestamp'] ?? ''}';
      final offer = DriverOffer.fromMap(
        id,
        data,
        clockOffset: _clockOffset,
        firstSeen: _offerFirstSeen.putIfAbsent(seenKey, DateTime.now),
      );
      if (_expiredOffers.contains(offer.key) || offer.isExpired) continue;
      offers.add(offer);
    }
    return offers;
  }

  /// Fin du compte à rebours d'une offre (ou `OFFER_EXPIRED`) : seule cette
  /// carte disparaît ; une nouvelle proposition du chauffeur aura une
  /// nouvelle carte.
  void _onOfferExpired(DriverOffer offer) {
    if (!mounted) return;
    _expiredOffers.add(offer.key);
    setState(() {
      _offers = [
        for (final o in _offers)
          if (o.key != offer.key) o,
      ];
      if (_selectingOfferId == offer.id) _selectingOfferId = null;
    });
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
    _notify('Connexion instable : ${errorMessage(e)}');
  }

  /// Fin de la recherche sans chauffeur : retour à l'offre.
  void _endSearch(String message, {bool backToQuote = false}) {
    _stopWatchingRide();
    if (!mounted) return;
    setState(() {
      _currentRideId = null;
      _rideCurrency = null;
      _offers = const [];
      _selectingOfferId = null;
      _stage =
          backToQuote && _search.origin != null && _search.destination != null
              ? _Stage.quote
              : _Stage.home;
    });
    _notify(message);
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
        backgroundColor: Colors.white,
        title: const Text('Annuler la recherche ?', style: MooviText.heading),
        content: const Text(
          'Votre demande sera retirée et les chauffeurs ne pourront plus vous faire d\'offre.',
          style: MooviText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuer',
                style: TextStyle(color: MooviColors2.textGrey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annuler la course',
                style: TextStyle(
                    color: MooviColors2.danger, fontWeight: FontWeight.w700)),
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
      // Ex. un chauffeur vient d'être attribué : le flux bascule sur le suivi.
      _notify('Annulation impossible : ${errorMessage(e)}');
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
      if (e is ApiException && e.code == 'OFFER_EXPIRED') {
        _onOfferExpired(offer);
        _notify('Cette proposition a expiré');
        return;
      }
      if (e is ApiException && e.code == 'VEHICLE_TYPE_MISMATCH') {
        // Le véhicule du chauffeur ne correspond plus à la catégorie :
        // l'API a retiré l'offre, son message invite à en choisir une autre.
        _onOfferExpired(offer);
        _notify(e.message);
        return;
      }
      _notify('Impossible de choisir ce chauffeur : ${errorMessage(e)}');
    }
  }

  /// Suivi de la course (statuts accepted → driver_arrived → in_progress
  /// → completed, puis paiement), jusqu'au retour à l'accueil.
  Future<void> _openTracking(Map<String, dynamic> ride,
      {DriverOffer? offer}) async {
    if (_trackingOpen || !mounted) return;
    _trackingOpen = true;
    _stopWatchingRide();
    _pauseDrivers();

    final rideId = ride['id']?.toString() ?? _currentRideId ?? '';
    final pickup = _latLngOf(ride['departure']) ??
        _shownOrigin ??
        _currentPosition ??
        _defaultCenter;
    final destination =
        _latLngOf(ride['destination']) ?? _shownDestination ?? pickup;
    final from = ride['departureAddress']?.toString() ?? _originAddress;
    final to = ride['destinationAddress']?.toString() ?? _destinationAddress;
    final distanceText = _distanceText.isNotEmpty
        ? _distanceText
        : ride['distance']?.toString() ?? '';
    final durationText = _durationText.isNotEmpty
        ? _durationText
        : ride['duration']?.toString() ?? '';

    final result =
        await Navigator.of(context).push<RideTrackingResult>(MaterialPageRoute(
      builder: (_) => RideTrackingPage(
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
      ),
    ));
    _trackingOpen = false;
    if (!mounted) return;
    if (result == RideTrackingResult.searching && rideId.isNotEmpty) {
      _searchAgainAfterDriverCancel(ride, rideId);
      return;
    }
    _resetAfterRide();
  }

  /// Le chauffeur a annulé avant la prise en charge : la course repasse en
  /// recherche (`searching`) ; retour aux propositions, pas à l'accueil.
  void _searchAgainAfterDriverCancel(Map<String, dynamic> ride, String rideId) {
    _listenToDrivers();
    _restorePlaces(ride);
    _startWatchingRide(
      rideId,
      rideType: ride['rideType']?.toString() ?? _currentRideType,
      scheduledAt: rideScheduledAt(ride),
      currency: ride['currency']?.toString() ?? _rideCurrency,
    );
    _notify('Votre chauffeur a annulé. Nous recherchons un autre chauffeur.');
  }

  /// Retour à l'accueil après une course (terminée ou annulée).
  void _resetAfterRide() {
    _stopWatchingRide();
    _search.clear(SearchField.destination);
    _search.dismissSuggestions();
    setState(() {
      _stage = _Stage.home;
      _currentRideId = null;
      _rideCurrency = null;
      _offers = const [];
      _selectingOfferId = null;
      _scheduledAt = null;
      _routeRequest++;
      polylines = {};
      _route = null;
      _priceEstimates = const {};
      _routeLoading = false;
      _panelMessage = null;
    });
    _useCurrentLocationAsOrigin();
    _updateCamera();
    _listenToDrivers();
    _refreshUpcomingRide();
  }

  /// Bouton retour (système ou rond orange) : remonte d'une étape.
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
        _updateCamera();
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
    final to = _stage == _Stage.home ? null : _shownDestination;

    try {
      if (to == null) {
        if (from != null) {
          await controller
              .animateCamera(CameraUpdate.newLatLngZoom(from, 15.5));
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
      await controller.animateCamera(CameraUpdate.newLatLngBounds(bounds, 56));
    } catch (_) {}
  }

  void _onSheetSize(Size size) {
    if (!mounted || (size.height - _sheetHeight).abs() < 2) return;
    setState(() => _sheetHeight = size.height);
    if (_sheetStage) _updateCamera();
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final position = _currentPosition;

    if (position == null) {
      // Quelques instants au plus : _initLocation finit toujours par une position.
      return const ColoredBox(
        color: Colors.white,
        child: Center(
            child: CircularProgressIndicator(color: MooviColors2.action)),
      );
    }

    final media = MediaQuery.of(context);
    final top = media.padding.top;
    final navInset = mooviNavBarInset(context);
    final sheet = _sheetStage;

    return PopScope(
      canPop: _stage == _Stage.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onSystemBack();
      },
      child: OverlayPortal(
        controller: _sheetPortal,
        overlayChildBuilder: _buildSheetOverlay,
        child: Stack(
          children: [
            GoogleMap(
              initialCameraPosition:
                  CameraPosition(target: position, zoom: 15.5),
              style: kMooviLightMapStyle,
              onMapCreated: (c) {
                if (!_mapController.isCompleted) _mapController.complete(c);
              },
              onCameraMove: _onCameraMove,
              onCameraIdle: _onCameraIdle,
              polylines: _stage == _Stage.pickOnMap || _stage == _Stage.home
                  ? const {}
                  : polylines,
              markers: _buildMarkers(),
              padding: EdgeInsets.only(
                top: sheet ? top + 170 : top + 76,
                bottom: sheet && _sheetHeight > 0 ? _sheetHeight : navInset,
              ),
              myLocationEnabled: false,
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

            if (_stage == _Stage.home)
              Positioned(
                top: top + 16,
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
                top: top + 80,
                left: 16,
                right: 16,
                child: Center(
                  child: ScheduledRideChip(
                    at: rideScheduledAt(_upcomingRide!)!,
                    onTap: () => _openRide(_upcomingRide!),
                  ),
                ),
              ),

            if (_stage == _Stage.home)
              Positioned(
                left: 16,
                bottom: navInset,
                child: MapSquareButton(
                  icon: Icons.gps_fixed_rounded,
                  tooltip: 'Recentrer sur ma position',
                  onTap: _recenter,
                ),
              ),

            if (_stage == _Stage.home && _locationWarning != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: navInset + 62,
                child: _LocationWarning(
                  message: _locationWarning!,
                  onRetry: _initLocation,
                ),
              ),

            if (_stage == _Stage.search)
              Positioned(
                top: top + 16,
                left: 20,
                right: 20,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      220.0,
                      media.size.height -
                          top -
                          16 -
                          math.max(navInset, media.viewInsets.bottom + 16),
                    ),
                  ),
                  child: RideSearchPanel(
                    search: _search,
                    onSuggestionTap: _onSuggestionTap,
                    onKnownPlaceTap: _onKnownPlaceTap,
                    onPickOnMap: _startPickOnMap,
                    onClear: _onClear,
                    onUseMyLocation: () {
                      FocusScope.of(context).unfocus();
                      _useCurrentLocationAsOrigin();
                    },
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
                  outsideServiceArea: _pickOutside,
                  onConfirm: _confirmPick,
                  onCancel: _cancelPick,
                  bottomInset: navInset,
                ),
              ),

            // Trajet en lecture seule (maquettes 79 et 80) ; sur l'offre, le
            // toucher rouvre la recherche pour le modifier.
            if (sheet)
              Positioned(
                top: top + 16,
                left: 20,
                right: 20,
                child: RideRouteCard(
                  from: _originAddress,
                  to: _destinationAddress,
                  onTap: _stage == _Stage.quote ? _openSearch : null,
                  onPickDestination: _stage == _Stage.quote
                      ? () => _startPickOnMap(SearchField.destination)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Panneau du bas de l'offre (79) et des propositions (80), rendu dans
  /// l'Overlay : il recouvre la barre d'onglets. Rien n'est affiché quand
  /// l'onglet n'est pas visible (IndexedStack) ou pendant le suivi.
  Widget _buildSheetOverlay(BuildContext context) {
    if (!Visibility.of(context) || _trackingOpen) {
      return const SizedBox.shrink();
    }
    final media = MediaQuery.of(context);
    // Clavier ouvert (code promo) : le panneau remonte au-dessus du clavier
    // et tient dans la place restante (bouton retour compris), son contenu
    // défile.
    final keyboard = media.viewInsets.bottom;
    final maxPanel = math.min(
      media.size.height * 0.64,
      math.max(160.0, media.size.height - keyboard - media.padding.top - 140),
    );

    Widget? panel;
    VoidCallback? onBack;
    if (_stage == _Stage.quote &&
        _shownOrigin != null &&
        _shownDestination != null) {
      onBack = _onSystemBack;
      panel = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxPanel),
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
          routeLoading: _routeLoading,
          onRetryRoute: tracerItineraire,
          etaMinutes: _categoryEta,
          currency: currentCurrency(),
          scheduledAt: _scheduledAt,
          onScheduleTap: _onScheduleTap,
          onScheduleExpired: () => setState(() => _scheduledAt = null),
          onMessage: _notify,
          onConfirm: _onRideCreated,
        ),
      );
    } else if (_stage == _Stage.offers && _currentRideId != null) {
      onBack = _cancelSearch;
      panel = SizedBox(
        height: media.size.height * 0.55,
        child: DriverOffersSheet(
          key: ValueKey(_currentRideId),
          offers: _offers,
          onSelect: _acceptDriver,
          onExpired: _onOfferExpired,
          currency: _rideCurrency,
          selectingId: _selectingOfferId,
          scheduledLabel: _scheduledAt == null
              ? null
              : 'Course prévue le ${formatDayMonthHour(_scheduledAt!)}',
        ),
      );
    }
    if (panel == null) return const SizedBox.shrink();

    final message = _panelMessage;
    return Positioned(
      left: 0,
      right: 0,
      bottom: keyboard,
      child: MeasureSize(
        onChange: _onSheetSize,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: _PanelMessage(
                  text: message,
                  width: media.size.width - 32,
                  onDismiss: () => setState(() => _panelMessage = null),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: RoundBackButton(
                onTap: onBack,
                tooltip: _stage == _Stage.offers
                    ? 'Annuler la recherche'
                    : 'Modifier le trajet',
              ),
            ),
            panel,
          ],
        ),
      ),
    );
  }
}

/// Message posé au-dessus du panneau de l'offre / des propositions.
class _PanelMessage extends StatelessWidget {
  const _PanelMessage({
    required this.text,
    required this.width,
    required this.onDismiss,
  });

  final String text;
  final double width;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MooviColors2.ink,
      borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
      elevation: 4,
      child: InkWell(
        onTap: onDismiss,
        borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
        child: Container(
          width: width,
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.close_rounded,
                  color: Colors.white.withValues(alpha: 0.7), size: 18),
            ],
          ),
        ),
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
      color: MooviColors2.peach,
      borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(children: [
          const Icon(Icons.gps_not_fixed_rounded,
              color: MooviColors2.action, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style:
                    const TextStyle(fontSize: 12, color: MooviColors2.brown)),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text('Réessayer',
                style: TextStyle(color: MooviColors2.action)),
          ),
        ]),
      ),
    );
  }
}
