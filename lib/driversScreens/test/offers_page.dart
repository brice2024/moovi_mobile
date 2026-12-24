import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../services/api_client.dart';
import '../../services/demand_service.dart';
import '../../services/driver_presence.dart';
import '../../services/driver_service.dart';
import '../../widgets/demand_zone_banner.dart';
import '../../services/realtime_service.dart';
import '../../theme/moovi_tokens.dart';
import '../driver_docs_verification_page.dart';
import '../wallet/driver_wallet_page.dart';
import '../wallet/recharge_wallet_page.dart';
import '../wallet/wallet_widgets.dart';
import 'driver_profile_page.dart';
import 'driver_theme.dart';
import 'ride_details_page.dart';
import 'ride_offer.dart';

/// Accueil chauffeur (maquette 102) : carte claire plein écran, pastille
/// « EN LIGNE » et courses disponibles en cartes flottantes.
class OffersPage extends StatefulWidget {
  const OffersPage({super.key});

  @override
  State<OffersPage> createState() => _OffersPageState();
}

class _OffersPageState extends State<OffersPage> {
  bool _isOnline = false;
  bool _switching = false;

  /// Miroirs pour le profil chauffeur (maquette 106) ouvert par-dessus.
  final _onlineNotifier = ValueNotifier<bool>(false);
  final _switchingNotifier = ValueNotifier<bool>(false);

  /// Position réelle du chauffeur : flux de position du mode chauffeur
  /// ([DriverService.position]), sinon relevé GPS à l'ouverture. Null sans
  /// fix GPS : jamais remplacée par une position par défaut.
  LatLng? _driverLocation;
  GoogleMapController? _mapController;
  String? _mapStyle;

  /// Positions utilisées au dernier chargement des courses et des zones :
  /// au-delà de [_reloadDistanceMeters], la liste (distances, tri) et les
  /// zones d'affluence sont rechargées.
  LatLng? _ridesLoadedAt;
  LatLng? _zonesLoadedAt;
  static const _reloadDistanceMeters = 300.0;
  final _ridesRefresh = LiveRefresh();

  StreamSubscription<RealtimeEvent>? _offlineSub;
  StreamSubscription<Map<String, dynamic>>? _walletSub;

  /// Dernier état du portefeuille (un seul abonnement, fermé au dispose).
  final _wallet = ValueNotifier<WalletInfo?>(null);

  /// Flux des courses disponibles, recréé à chaque passage en ligne (un flux
  /// `liveApi` ne peut être écouté qu'une fois).
  Stream<AvailableRides>? _rides;

  Stream<AvailableRides> _newRidesStream() => DriverService.instance
      .availableRidesStream(
        // Relu à chaque chargement : position la plus récente.
        latitude: () {
          _ridesLoadedAt = _driverLocation;
          return _driverLocation?.latitude;
        },
        longitude: () => _driverLocation?.longitude,
        refresh: _ridesRefresh,
      )
      // Dossier non validé : écran de vérification au lieu d'une liste
      // vide ou d'un message d'erreur.
      .handleError((Object _) => _openVerification(), test: _isNotVerified);

  /// Dossier chauffeur non validé : `DRIVER_NOT_VERIFIED`, ou 403 sans code
  /// connu sur `/api/rides/available`.
  static bool _isNotVerified(dynamic e) =>
      e is ApiException &&
      (e.code == 'DRIVER_NOT_VERIFIED' ||
          (e.statusCode == 403 &&
              !const {
                'WALLET_BLOCKED',
                'ACCOUNT_DISABLED',
                'DRIVER_NOT_REGISTERED',
                // Pays fermé : message de l'API, pas l'écran de vérification.
                'COUNTRY_CLOSED',
              }.contains(e.code)));

  bool _openingVerification = false;

  /// Remplace l'espace chauffeur par l'écran « Vérification Chauffeur ».
  void _openVerification() {
    if (_openingVerification || !mounted) return;
    _openingVerification = true;
    _presence.stopHeartbeatUnlessOnRide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDriverSnack(context,
          'Votre dossier chauffeur doit être validé avant de recevoir des courses.');
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DriverVerificationPage()),
      );
    });
  }

  final _presence = DriverPresence.instance;

  /// Zones d'affluence (clients nombreux, peu de chauffeurs) : affichées sur
  /// la carte et en notice tant que le chauffeur est en ligne.
  List<DemandZone> _zones = const [];
  Timer? _zonesTimer;
  StreamSubscription<RealtimeEvent>? _zoneNoticeSub;

  Future<void> _refreshZones() async {
    if (!_isOnline) {
      if (_zones.isNotEmpty && mounted) setState(() => _zones = const []);
      return;
    }
    try {
      final at = _driverLocation;
      _zonesLoadedAt = at;
      final zones = await DemandService.instance.zonesNear(at);
      if (mounted && _isOnline) setState(() => _zones = zones);
    } catch (_) {
      // Réseau : on garde les dernières zones connues.
    }
  }

  Set<Circle> get _zoneCircles => {
        for (final z in _zones)
          Circle(
            circleId: CircleId(z.id),
            center: z.center,
            radius: z.radiusMeters,
            fillColor: z.color.withValues(alpha: 0.18),
            strokeColor: z.color.withValues(alpha: 0.7),
            strokeWidth: 2,
          ),
      };

  /// Nouvelle position du flux du mode chauffeur : distances, tri et zones
  /// d'affluence suivent le chauffeur quand il s'est assez déplacé.
  void _onDriverPosition() {
    final pos = DriverService.instance.position.value;
    if (pos == null || !mounted) return;
    final loc = LatLng(pos.latitude, pos.longitude);
    final first = _driverLocation == null;
    _driverLocation = loc;
    if (first) {
      setState(() {});
      _mapController?.animateCamera(CameraUpdate.newLatLng(loc));
    }
    if (_rides != null && _movedFrom(_ridesLoadedAt, loc)) {
      _ridesLoadedAt = loc;
      unawaited(_ridesRefresh());
    }
    if (_isOnline && _movedFrom(_zonesLoadedAt, loc)) unawaited(_refreshZones());
  }

  static bool _movedFrom(LatLng? from, LatLng to) =>
      from == null ||
      Geolocator.distanceBetween(
              from.latitude, from.longitude, to.latitude, to.longitude) >
          _reloadDistanceMeters;

  /// L'état « en ligne » vient du service global [DriverPresence] : il peut
  /// changer ailleurs (profil, bandeau de l'accueil, serveur). Une offre
  /// acceptée ouvre la course active depuis ce service, où que l'on soit.
  void _onPresenceChanged() {
    if (!mounted) return;
    final online = _presence.online.value;
    if (online == _isOnline) return;
    setState(() {
      _setOnlineState(online);
      _rides = online ? _newRidesStream() : null;
    });
    _refreshZones();
  }

  @override
  void initState() {
    super.initState();
    _presence.offersPageVisible = true;
    _setOnlineState(_presence.online.value);
    _presence.online.addListener(_onPresenceChanged);
    final known = DriverService.instance.position.value;
    if (known != null) _driverLocation = LatLng(known.latitude, known.longitude);
    DriverService.instance.position.addListener(_onDriverPosition);
    // Zones d'affluence : rafraîchies chaque minute, et dès qu'une notice
    // « zone d'affluence » arrive.
    _zonesTimer =
        Timer.periodic(const Duration(seconds: 60), (_) => _refreshZones());
    _zoneNoticeSub = RealtimeService.instance
        .on(const {'notification:new'})
        .where((e) => e.data['type'] == 'demand_zone')
        .listen((_) => _refreshZones());
    loadLightMapStyle().then((s) {
      if (mounted) setState(() => _mapStyle = s);
    });
    // Le serveur peut passer le chauffeur hors ligne (signal GPS perdu,
    // portefeuille bloqué…) : l'interrupteur suit immédiatement. Seul
    // `driver:offline` (room du chauffeur) compte : `driverId` des diffusions
    // de la carte passagers est opaque.
    _offlineSub = RealtimeService.instance
        .on(const {'driver:offline'})
        .where((e) =>
            e.data['isAvailable'] != true &&
            // En course : indisponible mais pas « hors ligne ».
            e.data['reason'] != 'on_ride' &&
            (e.data['driverId'] == null ||
                _driverId.isEmpty ||
                e.data['driverId']?.toString() == _driverId))
        .listen((e) {
          // DriverPresence a déjà pu passer l'état à « hors ligne » : le
          // message est affiché ici quand même.
          if (!mounted || _switching) return;
          _presence.stopHeartbeatUnlessOnRide();
          setState(() {
            _setOnlineState(false);
            _rides = null;
          });
          final blocked = e.data['reason'] == 'wallet_blocked';
          showDriverSnack(
            context,
            blocked
                ? 'Solde insuffisant : vous êtes HORS LIGNE. Rechargez votre wallet.'
                : 'Vous avez été mis HORS LIGNE (connexion perdue). Repassez en ligne pour recevoir des courses.',
            error: blocked,
          );
        });
    _walletSub = DriverService.instance.streamDriverWallet(perPage: 1).listen(
          (w) => _wallet.value = WalletInfo(w),
          onError: (_) {},
        );
    _init();
  }

  @override
  void dispose() {
    _offlineSub?.cancel();
    _presence.online.removeListener(_onPresenceChanged);
    DriverService.instance.position.removeListener(_onDriverPosition);
    _zonesTimer?.cancel();
    _zoneNoticeSub?.cancel();
    _presence.offersPageVisible = false;
    _walletSub?.cancel();
    _wallet.dispose();
    _onlineNotifier.dispose();
    _switchingNotifier.dispose();
    // Quitter l'espace chauffeur ne met PAS hors ligne : le chauffeur reste
    // disponible (interrupteur du profil ou de l'accueil pour arrêter).
    super.dispose();
  }

  void _setOnlineState(bool online) {
    _isOnline = online;
    _onlineNotifier.value = online;
  }

  void _setSwitching(bool value) {
    _switching = value;
    _switchingNotifier.value = value;
  }

  Future<void> _init() async {
    await _initDriverLocation();
    if (!mounted) return;
    // Reprend une course déjà acceptée (si DriverPresence ne l'a pas déjà
    // rouverte à l'ouverture de session) et attend sa fin.
    try {
      final active = await DriverService.instance.getActiveRide(role: 'driver');
      if (active != null && mounted) {
        final opened = _presence.openActiveRide(active);
        if (opened != null) await opened;
      }
    } catch (_) {}
    // Entrer dans l'espace chauffeur met en ligne (s'il ne l'était pas déjà).
    if (mounted && !_presence.online.value) {
      await _setOnline(true, silent: true);
    }
    if (mounted && _presence.online.value && _rides == null) {
      setState(() {
        _setOnlineState(true);
        _rides = _newRidesStream();
      });
    }
    _refreshZones();
  }

  /// Premier relevé GPS (le flux du mode chauffeur prend ensuite le relais).
  /// Sans fix, [_driverLocation] reste null : la carte s'ouvre sur la
  /// capitale du pays, mais cette position n'est jamais envoyée à l'API.
  Future<void> _initDriverLocation() async {
    Position? pos;
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      pos = await Geolocator.getCurrentPosition()
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      try {
        pos = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }
    if (pos == null) return;
    // Notifie [_onDriverPosition] (carte, liste, zones).
    DriverService.instance.rememberPosition(pos);
    if (_driverLocation == null && mounted) {
      final loc = LatLng(pos.latitude, pos.longitude);
      setState(() => _driverLocation = loc);
      _mapController?.animateCamera(CameraUpdate.newLatLng(loc));
    }
  }

  /// Invite « Activer la localisation » (liste vide, `locationRequired`) :
  /// service de localisation, permission, puis nouveau relevé.
  Future<void> _enableLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
        return;
      }
      if (permission == LocationPermission.denied) return;
    } catch (_) {}
    await _initDriverLocation();
    final loc = _driverLocation;
    if (loc == null) {
      if (mounted) {
        showDriverSnack(context,
            'Position introuvable pour le moment : vérifiez que la localisation est activée.',
            error: true);
      }
      return;
    }
    try {
      await DriverService.instance.updateLocation(loc.latitude, loc.longitude);
    } catch (_) {}
    // Relance le flux de position du mode chauffeur (permission accordée).
    if (DriverService.instance.isSharingLocation) {
      DriverService.instance.startLocationHeartbeat();
    }
    unawaited(_ridesRefresh());
  }

  String get _driverId =>
      DriverService.instance.cachedDriver?['id']?.toString() ?? '';

  /// Passe en ligne / hors ligne via l'API. Le serveur refuse le passage en
  /// ligne si le portefeuille est bloqué ou si le dossier n'est pas validé.
  Future<void> _setOnline(bool online, {bool silent = false}) async {
    if (_switching) return;
    setState(() => _setSwitching(true));
    // Position réelle uniquement : sans fix GPS, la disponibilité part sans
    // coordonnées (DriverPresence tente encore un relevé).
    final loc = _driverLocation;
    try {
      // Service global : permission de notifications, position partagée en
      // arrière-plan, état visible dans toute l'application.
      final result = await _presence.setOnline(
        online,
        latitude: loc?.latitude,
        longitude: loc?.longitude,
      );
      // L'espace chauffeur a pu être quitté pendant la requête : le chauffeur
      // reste dans l'état demandé (géré par DriverPresence).
      if (!mounted) return;
      // Basculement déjà en cours ailleurs (profil, accueil) : rien n'a
      // changé, aucun message ; l'état suivra via [_onPresenceChanged].
      if (result == null) return;
      // En course, l'API répond {isAvailable: false, onRide: true} : le
      // chauffeur repassera en ligne automatiquement à la fin, ce n'est pas
      // un passage hors ligne.
      final onRide = online && result['onRide'] == true;
      setState(() {
        _setOnlineState(online);
        _rides = online ? _newRidesStream() : null;
      });
      if (!silent) {
        showDriverSnack(
            context,
            onRide
                ? 'Course en cours : vous repasserez EN LIGNE automatiquement à la fin.'
                : online
                    ? 'Vous êtes maintenant EN LIGNE'
                    : 'Vous êtes HORS LIGNE');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      // Passage en ligne refusé : hors ligne (DriverPresence a arrêté le
      // partage de position, sauf course ouverte). Un passage hors ligne
      // refusé ne change rien.
      if (online) {
        setState(() {
          _setOnlineState(false);
          _rides = null;
        });
      }
      if (_isNotVerified(e)) {
        _openVerification();
        return;
      }
      showDriverSnack(context, e.message, error: true);
      if (e.code == 'WALLET_BLOCKED') _openWalletAction();
    } catch (e) {
      if (!mounted) return;
      showDriverSnack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _setSwitching(false));
    }
  }

  Future<void> _toggleOnline() => _setOnline(!_isOnline);

  /// Recharge (si le Mobile Money est disponible dans le pays), sinon wallet.
  void _openWalletAction() {
    final wallet = _wallet.value;
    if (rechargeAvailable(wallet)) {
      openRechargeWallet(context, wallet: wallet);
    } else {
      _openWallet();
    }
  }

  void _openWallet() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const DriverWalletPage()));

  void _openProfile() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DriverProfilePage(
          online: _onlineNotifier,
          busy: _switchingNotifier,
          onToggleOnline: _toggleOnline,
        ),
      ));

  void _openRide(RideOffer offer) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => RideDetailsPage(offer: offer)));

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.of(context).padding.bottom;
    final listPadding = EdgeInsets.fromLTRB(16, top + 72, 16, bottom + 24);

    return Scaffold(
      backgroundColor: MooviColors2.chipGrey,
      body: Stack(children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(
              target: _driverLocation ?? defaultMapCenter(), zoom: 13),
          style: _mapStyle,
          zoomControlsEnabled: false,
          myLocationEnabled: true,
          myLocationButtonEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          onMapCreated: (ctrl) => _mapController = ctrl,
          circles: _isOnline ? _zoneCircles : const <Circle>{},
        ),
        Positioned.fill(
          child:
              _isOnline ? _ridesList(listPadding) : _offlinePanel(listPadding),
        ),
        // En-tête : EN LIGNE, retour, avatar.
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              OnlineChip(
                  online: _isOnline, busy: _switching, onTap: _toggleOnline),
              const Spacer(),
              RoundOrangeButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Quitter l\'espace chauffeur',
                onTap: () => Navigator.maybePop(context),
              ),
              const SizedBox(width: 10),
              DriverAvatarButton(onTap: _openProfile),
            ]),
          ),
        ),
      ]),
    );
  }

  /// Alerte solde faible / compte bloqué, ou fin proche du mois gratuit
  /// (derniers jours annoncés par l'API) (tap = wallet).
  Widget _walletWarning() {
    return ValueListenableBuilder<WalletInfo?>(
      valueListenable: _wallet,
      builder: (context, w, _) {
        if (w == null ||
            (!w.isBlocked && !w.isLow && !w.freePeriod.endingSoon)) {
          return const SizedBox.shrink();
        }
        final label = rechargeAvailable(w) ? 'Recharger' : 'Wallet';
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: w.isBlocked || w.isLow
              ? WalletAlertBanner(
                  wallet: w,
                  onTap: _openWallet,
                  onRecharge: _openWalletAction,
                  rechargeLabel: label,
                )
              : FreePeriodBanner(
                  wallet: w,
                  onTap: _openWallet,
                  onRecharge: _openWalletAction,
                  rechargeLabel: label,
                ),
        );
      },
    );
  }

  Widget _ridesList(EdgeInsets padding) {
    return StreamBuilder<AvailableRides>(
      stream: _rides ??= _newRidesStream(),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final offers = (data ?? const <Map<String, dynamic>>[])
            .map(RideOffer.fromApi)
            .toList();
        final Widget? state;
        if (data != null && data.locationRequired && offers.isEmpty) {
          // Position du chauffeur inconnue de l'API : invite à activer la
          // localisation, avec le message de l'API.
          state = _locationPrompt(data.message);
        } else if (snapshot.hasError && !snapshot.hasData) {
          state = _InfoCard(
            icon: Icons.cloud_off_rounded,
            title: 'Courses indisponibles',
            text: errorMessage(snapshot.error!),
          );
        } else if (!snapshot.hasData) {
          state = const _InfoCard(
            icon: Icons.radar_rounded,
            title: 'Recherche des courses…',
            text: 'Les demandes à proximité apparaissent ici en temps réel.',
            loading: true,
          );
        } else if (offers.isEmpty) {
          state = const _InfoCard(
            icon: Icons.local_taxi_outlined,
            title: 'Aucune demande pour le moment',
            text: 'Restez en ligne : la liste se met à jour automatiquement.',
          );
        } else {
          state = null;
        }

        return ListView(
          padding: padding,
          children: [
            _walletWarning(),
            DemandZoneBanner(zones: _zones),
            if (state != null) state,
            for (final offer in offers) ...[
              OfferCard(offer: offer, onTap: () => _openRide(offer)),
              const SizedBox(height: 14),
            ],
          ],
        );
      },
    );
  }

  Widget _locationPrompt(String? message) {
    final text = (message == null || message.trim().isEmpty)
        ? 'Activez la localisation pour voir les demandes de courses à '
            'proximité.'
        : message;
    return WhiteCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(children: [
        Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
              color: MooviColors2.peach, shape: BoxShape.circle),
          child: const Icon(Icons.location_off_outlined,
              size: 28, color: MooviColors2.orange),
        ),
        const SizedBox(height: 12),
        const Text('Localisation requise',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center, style: MooviText.muted),
        const SizedBox(height: 16),
        OrangeButton(
          label: 'Activer la localisation',
          icon: Icons.my_location_rounded,
          onPressed: _enableLocation,
        ),
      ]),
    );
  }

  Widget _offlinePanel(EdgeInsets padding) {
    return ListView(
      padding: padding,
      children: [
        _walletWarning(),
        WhiteCard(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          child: Column(children: [
            Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(
                  color: MooviColors2.chipGrey, shape: BoxShape.circle),
              child: const Icon(Icons.power_settings_new_rounded,
                  size: 30, color: MooviColors2.textGrey),
            ),
            const SizedBox(height: 14),
            const Text('Vous êtes hors ligne',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text(
              'Passez en ligne pour recevoir les demandes de courses à proximité.',
              textAlign: TextAlign.center,
              style: MooviText.muted,
            ),
            const SizedBox(height: 18),
            OrangeButton(
              label: _switching ? 'Connexion…' : 'Passer en ligne',
              icon: Icons.power_settings_new_rounded,
              loading: _switching,
              onPressed: _toggleOnline,
            ),
          ]),
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.text,
    this.loading = false,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool loading;

  @override
  Widget build(BuildContext context) => WhiteCard(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
                color: MooviColors2.peach, shape: BoxShape.circle),
            child: loading
                ? const Padding(
                    padding: EdgeInsets.all(13),
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: MooviColors2.orange),
                  )
                : Icon(icon, color: MooviColors2.orange),
          ),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(text, style: MooviText.muted.copyWith(fontSize: 12.5)),
            ]),
          ),
        ]),
      );
}

/// Carte d'une course disponible (maquette 102).
class OfferCard extends StatelessWidget {
  final RideOffer offer;
  final VoidCallback? onTap;
  const OfferCard({super.key, required this.offer, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 20,
                  offset: Offset(0, 8)),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              VehicleTypeChip(type: offer.type),
              const Spacer(),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                MonoLabel(offer.priceLabel,
                    size: 9.5,
                    weight: FontWeight.w700,
                    color: MooviColors2.ink),
                const SizedBox(height: 2),
                Text(
                  offer.money(offer.price),
                  style: const TextStyle(
                    fontFamily: MooviText.family,
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    color: MooviColors2.action,
                    height: 1.1,
                  ),
                ),
              ]),
            ]),
            if (offer.sponsored) ...[
              const SizedBox(height: 8),
              const SponsoredBadge(compact: true),
            ],
            if (offer.scheduledAt != null) ...[
              const SizedBox(height: 8),
              ScheduledBadge(offer.scheduledAt!, compact: true),
            ],
            const SizedBox(height: 12),
            RouteLine(from: offer.from, to: offer.to),
            const SizedBox(height: 12),
            const Divider(height: 1, color: Color(0xFFF0F1F3)),
            const SizedBox(height: 12),
            Row(children: [
              _stat('TEMPS', '${offer.minutes} min'),
              const SizedBox(width: 18),
              _stat('DISTANCE', '${offer.km} km'),
              const Spacer(),
              if (offer.estimatedPrice != null || !offer.isFixedPrice)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: MooviEstimateChip(offer.mooviPrice,
                        currency: offer.currency),
                  ),
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _stat(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MonoLabel(label,
              size: 9, weight: FontWeight.w700, color: MooviColors2.orange),
          const SizedBox(height: 3),
          Text(value,
              style: const TextStyle(
                  fontFamily: MooviText.family,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: MooviColors2.ink)),
        ],
      );
}
