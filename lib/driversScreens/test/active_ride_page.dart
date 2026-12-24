import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../services/contact_service.dart';
import '../../services/driver_presence.dart';
import '../../services/driver_service.dart';
import '../../services/itinéraire/directions_service.dart';
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/ride_chat_page.dart';
import '../wallet/moovi_format.dart';
import 'driver_profile_page.dart';
import 'driver_theme.dart';
import 'ride_offer.dart';

enum ActiveRideStep {
  goingToClient, // En route vers le client
  arrivedAtClient, // Arrivé au point de prise en charge
  inProgress, // Course en cours vers destination
  completed, // Course terminée
}

/// Mention de la commission Moovi sur la fiche d'encaissement : course
/// sponsorisée, mois gratuit (rien prélevé) ou montant et taux prélevés.
String rideCommissionNote({
  required bool sponsored,
  required bool commissionFree,
  required String commission,
  required double rate,
}) {
  if (sponsored) return 'Sans commission Moovi';
  if (commissionFree) return 'Mois gratuit : sans commission Moovi';
  return 'Commission Moovi : $commission (${formatRate(rate)})';
}

/// Message après la confirmation de l'encaissement, ou de la fin d'une
/// course offerte ou sponsorisée par Moovi ([price] : prix formaté).
String cashConfirmedMessage({
  required bool blocked,
  required bool offered,
  required bool sponsored,
  required bool commissionFree,
  required String price,
  required double rate,
}) {
  if (blocked) {
    return 'Paiement confirmé. Solde insuffisant : rechargez votre wallet '
        'pour reprendre les courses.';
  }
  if (offered && sponsored) {
    return 'Course sponsorisée clôturée : Moovi vous versera $price par '
        'Mobile Money, sans commission, après confirmation du passager et '
        'validation par Moovi.';
  }
  if (offered) {
    return commissionFree
        ? 'Course offerte par Moovi : le prix est crédité sur votre wallet '
            '(mois gratuit : sans commission).'
        : 'Course offerte par Moovi : le prix est crédité sur votre wallet '
            '(commission Moovi de ${formatRate(rate)} déduite).';
  }
  return commissionFree
      ? 'Paiement en espèces confirmé. Mois gratuit : aucune commission '
          'prélevée.'
      : 'Paiement en espèces confirmé. Commission Moovi de '
          '${formatRate(rate)} prélevée sur votre wallet.';
}

/// Course en cours côté chauffeur (maquette 105) : carte, temps / distance
/// jusqu'au prochain point, feuille du passager et bouton d'étape
/// « Je suis arrivé » → « Client récupéré » → « Terminer la course » →
/// encaissement.
class ActiveRidePage extends StatefulWidget {
  final RideOffer offer;
  final int? agreedPrice;

  /// Statut API au moment de l'ouverture (reprise d'une course en cours).
  final String? initialStatus;

  const ActiveRidePage({
    super.key,
    required this.offer,
    this.agreedPrice,
    this.initialStatus,
  });

  @override
  State<ActiveRidePage> createState() => _ActiveRidePageState();
}

class _ActiveRidePageState extends State<ActiveRidePage> {
  ActiveRideStep _currentStep = ActiveRideStep.goingToClient;
  bool _isPaid = false;
  bool _busy = false;
  int? _amountDue;
  StreamSubscription? _rideSub;
  Timer? _positionTimer;
  String? _mapStyle;
  final _alwaysOnline = ValueNotifier<bool>(true);

  /// Course enrichie des données du suivi (client, monnaie, commission).
  late RideOffer _ride = widget.offer;
  double? _commissionRate;
  num? _platformCommission;

  /// Course terminée sans commission grâce au mois gratuit (`commissionFree`)
  /// ou avec commission prélevée ; null tant que l'API ne l'a pas dit.
  bool? _rideCommissionFree;

  /// Mois gratuit en cours d'après le wallet (`freePeriod.active`).
  bool _freePeriodActive = false;

  /// Position du chauffeur (dernière connue) pour le temps / la distance.
  LatLng? _me;

  int get finalPrice => widget.agreedPrice ?? _ride.price;

  /// Montant réellement à encaisser (après une éventuelle réduction financée par Moovi).
  int get amountToCollect => _amountDue ?? finalPrice;

  /// Course entièrement prise en charge par Moovi (course gratuite du
  /// parrainage, réduction) : rien à encaisser.
  bool get _offeredByMoovi => (_amountDue ?? (_sponsored ? 0 : 1)) <= 0;

  /// Moovi Free Ride : prix versé à la main par Moovi (Mobile Money), sans
  /// commission, après confirmation du passager et validation.
  bool get _sponsored => _ride.sponsored;

  double get _rate => _commissionRate ?? kMooviCommissionRate;

  num get _commission => _platformCommission ?? (finalPrice * _rate).round();

  /// Rien n'est prélevé sur cette course (mois gratuit) : avis de l'API sur
  /// la course terminée, sinon période gratuite en cours d'après le wallet.
  bool get _commissionFree =>
      !_sponsored && (_rideCommissionFree ?? _freePeriodActive);

  static ActiveRideStep _stepFor(String? status) {
    switch (status) {
      case 'driver_arrived':
        return ActiveRideStep.arrivedAtClient;
      case 'in_progress':
        return ActiveRideStep.inProgress;
      case 'completed':
        return ActiveRideStep.completed;
      default:
        return ActiveRideStep.goingToClient;
    }
  }

  LatLng get _pickup => _ride.departureLocation ?? defaultMapCenter();
  LatLng get _dropoff => _ride.destinationLocation ?? _pickup;

  @override
  void initState() {
    super.initState();
    _currentStep = _stepFor(widget.initialStatus);
    loadLightMapStyle().then((s) {
      if (mounted) setState(() => _mapStyle = s);
    });
    DriverPresence.openActiveRideId = widget.offer.id;
    // Position transmise au passager pendant toute la course (relancée aussi
    // quand la course est reprise après une fermeture de l'application).
    DriverService.instance.startLocationHeartbeat();
    _listenToRide();
    _loadRoute();
    _loadCommissionRate();
    _trackPosition();
  }

  List<LatLng>? _route;

  /// Itinéraire réel (Google Routes via l'API) ; ligne droite en secours.
  Future<void> _loadRoute() async {
    try {
      final info = await DirectionsService().getRoute(_pickup, _dropoff);
      if (mounted && info.points.isNotEmpty) {
        setState(() => _route = info.points);
      }
    } catch (_) {}
  }

  /// Taux de commission de l'API (wallet) si la course ne le précise pas,
  /// et mois gratuit en cours (`freePeriod.active`).
  Future<void> _loadCommissionRate() async {
    try {
      final wallet = await DriverService.instance.getWallet(perPage: 1);
      final rate = asNum(wallet['commissionRate'])?.toDouble();
      final period = wallet['freePeriod'];
      if (!mounted) return;
      setState(() {
        if (rate != null && rate > 0 && _commissionRate == null) {
          _commissionRate = rate;
        }
        _freePeriodActive = period is Map && period['active'] == true;
      });
    } catch (_) {}
  }

  /// Commission lue sur la course : taux et montant prélevés, ou course
  /// terminée pendant le mois gratuit (`commissionFree`, rien prélevé).
  void _readCommission(Map<String, dynamic> data) {
    final rate = asNum(data['commissionRate'])?.toDouble();
    if (rate != null && rate > 0) _commissionRate = rate;
    final commission = asNum(data['platformCommission']);
    if (commission != null && commission > 0) {
      _platformCommission = commission;
      _rideCommissionFree = false;
    }
    if (data['commissionFree'] == true) _rideCommissionFree = true;
  }

  /// Dernière position connue (le flux de position du service chauffeur la
  /// tient à jour) : temps et distance jusqu'au prochain point.
  void _trackPosition() {
    Future<void> read() async {
      try {
        final pos = await Geolocator.getLastKnownPosition();
        if (pos != null && mounted) {
          setState(() => _me = LatLng(pos.latitude, pos.longitude));
        }
      } catch (_) {}
    }

    read();
    _positionTimer = Timer.periodic(const Duration(seconds: 10), (_) => read());
  }

  @override
  void dispose() {
    if (DriverPresence.openActiveRideId == widget.offer.id) {
      DriverPresence.openActiveRideId = null;
      // Course fermée : position plus partagée si le chauffeur n'est pas en
      // ligne (disponibilité relue sur le serveur, qui le remet en ligne à
      // la fin de la course).
      DriverPresence.instance.onActiveRideClosed();
    }
    _rideSub?.cancel();
    _positionTimer?.cancel();
    _alwaysOnline.dispose();
    super.dispose();
  }

  String? _clientPhone;

  void _listenToRide() {
    _rideSub =
        DriverService.instance.streamRide(widget.offer.id).listen((data) {
      if (!mounted) return;
      final status = data['status']?.toString();
      if (status == 'cancelled' && _currentStep != ActiveRideStep.completed) {
        // Message selon l'auteur : passager, équipe Moovi ou système.
        _leave(rideCancelledMessage(data));
        return;
      }
      // Course remise en recherche / attribuée à un autre chauffeur : le
      // détail est alors minimal (id, status, assignedToYou), on n'en lit
      // rien d'autre.
      final mine = DriverService.instance.cachedDriver?['id']?.toString() ??
          AppSession.instance.currentUser?.driverId;
      if (status == 'searching' || rideAssignedToOther(data, mine)) {
        _leave("Cette course n'est plus attribuée à votre compte.");
        return;
      }
      setState(() {
        _ride = RideOffer.fromApi(data).copyClientFrom(_ride);
        _amountDue = asNum(data['amountDue'])?.toInt();
        _readCommission(data);
        if (data['isPaid'] == true) _isPaid = true;
        // Le téléphone du passager n'est transmis qu'au chauffeur attribué,
        // et plus du tout une fois la course terminée ou annulée.
        _clientPhone = data['clientPhone']?.toString() ?? _clientPhone;
        // Le serveur fait foi (ex. réponse perdue après un changement d'étape).
        if (status != null && status != 'cancelled') {
          final serverStep = _stepFor(status);
          if (serverStep.index > _currentStep.index) _currentStep = serverStep;
        }
      });
    }, onError: (e) {
      if (!mounted) return;
      showDriverSnack(
          context, 'Suivi de la course interrompu : ${errorMessage(e)}',
          error: true);
    });
  }

  bool _left = false;

  /// Quitte la course (retour à l'accueil chauffeur) une seule fois, en
  /// fermant d'abord ce qui est ouvert par-dessus (discussion, profil,
  /// dialogue, feuille d'encaissement) pour ne rien laisser orphelin.
  void _leave(String message) {
    if (_left || !mounted) return;
    _left = true;
    _rideSub?.cancel();
    showDriverSnack(context, message);
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      navigator.popUntil((r) => r == route);
    }
    // `pop` (et non `maybePop`) : le PopScope bloque le retour en course.
    navigator.pop();
  }

  /// Annulation par le chauffeur avant la prise en charge : la course
  /// repasse en recherche pour les autres chauffeurs.
  Future<void> _cancelByDriver() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la course ?'),
        content: const Text(
            "Le passager sera remis en recherche d'un autre chauffeur."),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Non')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annuler la course',
                style: TextStyle(color: MooviColors2.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      _rideSub?.cancel();
      await DriverService.instance.cancelRide(widget.offer.id);
      if (!mounted) return;
      _busy = false;
      _leave('Course annulée : le passager recherche un autre chauffeur.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _listenToRide();
      showDriverSnack(context, errorMessage(e), error: true);
    }
  }

  Future<void> _setStatus(String status, ActiveRideStep next) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ride = await DriverService.instance.updateRideStatus(
        rideId: widget.offer.id,
        newStatus: status,
      );
      if (!mounted) return;
      setState(() {
        _currentStep = next;
        // Course terminée : montant dû, commission prélevée ou mois gratuit,
        // connus avant d'afficher la fiche d'encaissement.
        if (next == ActiveRideStep.completed) {
          _amountDue = asNum(ride['amountDue'])?.toInt() ?? _amountDue;
          _readCommission(ride);
        }
      });
      if (next == ActiveRideStep.completed) _promptPayment();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'INVALID_STATE_TRANSITION') {
        // Étape déjà appliquée côté serveur : on se resynchronise.
        try {
          final ride = await DriverService.instance.getRide(widget.offer.id);
          if (mounted) {
            setState(() => _currentStep = _stepFor(ride['status']?.toString()));
          }
        } catch (_) {}
        return;
      }
      // RIDE_NOT_DUE : course programmée, trop tôt pour arriver / démarrer.
      showDriverSnack(context, errorMessage(e),
          error: e.code != 'RIDE_NOT_DUE');
    } catch (e) {
      if (!mounted) return;
      showDriverSnack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _advanceStep() async {
    switch (_currentStep) {
      case ActiveRideStep.goingToClient:
        await _setStatus('driver_arrived', ActiveRideStep.arrivedAtClient);
      case ActiveRideStep.arrivedAtClient:
        await _setStatus('in_progress', ActiveRideStep.inProgress);
      case ActiveRideStep.inProgress:
        await _setStatus('completed', ActiveRideStep.completed);
      case ActiveRideStep.completed:
        if (_isPaid) {
          Navigator.pop(context);
        } else {
          await _promptPaymentWhenLoaded();
        }
    }
  }

  /// Fiche d'encaissement, après avoir relu la course si le suivi ne l'a pas
  /// encore transmise (course reprise après une fermeture de l'application) :
  /// sans le montant dû, une course offerte par Moovi serait présentée comme
  /// à encaisser en espèces.
  Future<void> _promptPaymentWhenLoaded() async {
    if (_busy) return;
    if (_amountDue == null || (!_sponsored && _rideCommissionFree == null)) {
      setState(() => _busy = true);
      try {
        final data = await DriverService.instance.getRide(widget.offer.id);
        if (!mounted) return;
        setState(() {
          _ride = RideOffer.fromApi(data).copyClientFrom(_ride);
          _amountDue = asNum(data['amountDue'])?.toInt() ?? _amountDue;
          _readCommission(data);
          if (data['isPaid'] == true) _isPaid = true;
        });
      } catch (e) {
        // Montant dû inconnu : pas de fiche (risque d'encaisser une course
        // offerte). Sinon, la fiche reste juste avec les données du suivi.
        if (mounted && _amountDue == null) {
          showDriverSnack(context, errorMessage(e), error: true);
          return;
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted || _isPaid) return;
    _promptPayment();
  }

  Future<void> _confirmCash() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // L'API marque la course payée et prélève atomiquement la commission Moovi.
      final offered = _offeredByMoovi;
      final result =
          await DriverService.instance.confirmCashPayment(widget.offer.id);
      if (!mounted) return;
      final ride = result['ride'];
      setState(() {
        _isPaid = true;
        if (ride is Map) _readCommission(Map<String, dynamic>.from(ride));
      });
      final wallet = result['wallet'];
      final blocked = wallet is Map && wallet['isWalletBlocked'] == true;
      showDriverSnack(
        context,
        cashConfirmedMessage(
          blocked: blocked,
          offered: offered,
          sponsored: _sponsored,
          commissionFree: _commissionFree,
          price: formatMoney(finalPrice, currency: _ride.currency),
          rate: _rate,
        ),
        error: blocked,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'ALREADY_PAID') {
        setState(() => _isPaid = true);
        return;
      }
      showDriverSnack(context, e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      showDriverSnack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _promptPayment() {
    final currency = _ride.currency;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        padding: EdgeInsets.fromLTRB(
            20, 14, 20, 24 + MediaQuery.of(sheetContext).padding.bottom),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 42,
            height: 5,
            decoration: BoxDecoration(
              color: MooviColors2.border,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 18),
          Container(
            width: 62,
            height: 62,
            decoration: const BoxDecoration(
                color: MooviColors2.peach, shape: BoxShape.circle),
            child: const Icon(Icons.payments_outlined,
                color: MooviColors2.orange, size: 30),
          ),
          const SizedBox(height: 14),
          Text(
              _sponsored && _offeredByMoovi
                  ? 'Course sponsorisée par Moovi'
                  : _offeredByMoovi
                      ? 'Course offerte par Moovi'
                      : 'Encaissement en espèces',
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            _sponsored && _offeredByMoovi
                ? 'Rien à encaisser : Moovi vous versera tout le prix par Mobile '
                    'Money, sans commission, après confirmation du passager et '
                    'validation. Confirmez la fin de la course.'
                : _offeredByMoovi
                    ? 'Rien à encaisser : Moovi vous verse le prix de la course '
                        'sur votre portefeuille. Confirmez la fin de la course.'
                    : 'Le passager vous remet le montant de la course en espèces.',
            textAlign: TextAlign.center,
            style: MooviText.muted,
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(18),
            ),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel(
                  _sponsored && _offeredByMoovi
                      ? 'VERSÉ PAR MOOVI'
                      : 'MONTANT À PERCEVOIR',
                  size: 10.5,
                  weight: FontWeight.w700,
                  color: MooviColors2.ink),
              const SizedBox(height: 4),
              Text(
                  formatMoney(
                      _sponsored && _offeredByMoovi
                          ? finalPrice
                          : amountToCollect,
                      currency: currency),
                  style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      color: MooviColors2.orange)),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: MonoLabel(
                  rideCommissionNote(
                    sponsored: _sponsored,
                    commissionFree: _commissionFree,
                    commission: formatMoney(_commission, currency: currency),
                    rate: _rate,
                  ),
                  size: 10,
                  weight: FontWeight.w700,
                  color: MooviColors2.brown,
                ),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          OrangeButton(
            label: _offeredByMoovi
                ? 'Confirmer la fin de la course'
                : 'Confirmer l\'encaissement',
            icon: Icons.check_circle_outline_rounded,
            onPressed: () {
              Navigator.pop(sheetContext);
              _confirmCash();
            },
          ),
        ]),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  (String, IconData) get _button => switch (_currentStep) {
        ActiveRideStep.goingToClient => (
            'Je suis arrivé',
            Icons.where_to_vote_outlined
          ),
        ActiveRideStep.arrivedAtClient => (
            'Client récupéré',
            Icons.check_circle_outline_rounded
          ),
        ActiveRideStep.inProgress => (
            'Terminer la course',
            Icons.flag_outlined
          ),
        ActiveRideStep.completed => _isPaid
            ? ('Retour aux courses', Icons.arrow_back_rounded)
            : _offeredByMoovi
                ? (
                    _sponsored
                        ? 'Course sponsorisée : confirmer'
                        : 'Course offerte : confirmer',
                    Icons.card_giftcard_rounded
                  )
                : (
                    'Encaisser ${formatMoney(amountToCollect, currency: _ride.currency)}',
                    Icons.payments_outlined
                  ),
      };

  String get _stepLabel => switch (_currentStep) {
        ActiveRideStep.goingToClient => 'EN ROUTE VERS LE CLIENT',
        ActiveRideStep.arrivedAtClient => 'ARRIVÉ AU POINT DE DÉPART',
        ActiveRideStep.inProgress => 'COURSE EN COURS',
        ActiveRideStep.completed => _isPaid
            ? 'COURSE TERMINÉE • RÉGLÉE'
            : _offeredByMoovi
                ? 'COURSE TERMINÉE • À CONFIRMER'
                : 'COURSE TERMINÉE • À ENCAISSER',
      };

  /// Mention sous le prix : estimation pendant la course, puis versé par
  /// Moovi (course sponsorisée), offert par Moovi, à encaisser ou réglé.
  String get _priceLabel {
    if (_currentStep != ActiveRideStep.completed) return 'ESTIMATION';
    if (_sponsored) return 'VERSÉ PAR MOOVI';
    if (_isPaid) return 'RÉGLÉ';
    return _offeredByMoovi ? 'OFFERT PAR MOOVI' : 'À ENCAISSER';
  }

  /// Temps et distance jusqu'au point de prise en charge (puis jusqu'à la
  /// destination une fois le client à bord).
  (String, String) get _eta {
    final toDestination = _currentStep.index >= ActiveRideStep.inProgress.index;
    final target = toDestination ? _dropoff : _pickup;
    final me = _me;
    if (_currentStep == ActiveRideStep.arrivedAtClient) {
      return ('0 min', '0 km');
    }
    if (me != null) {
      final km = ContactService.roadKm(
          me.latitude, me.longitude, target.latitude, target.longitude);
      final min = ContactService.etaMinutes(
          me.latitude, me.longitude, target.latitude, target.longitude);
      return ('$min min', '${km.toStringAsFixed(1)} km');
    }
    if (toDestination) return ('${_ride.minutes} min', '${_ride.km} km');
    final pickupMin = _ride.rideMinutes - _ride.minutes;
    return (
      pickupMin > 0 ? '$pickupMin min' : '– min',
      _ride.clientDistanceKm > 0 ? '${_ride.clientDistanceKm} km' : '– km'
    );
  }

  void _openChat() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RideChatPage(
        rideId: widget.offer.id,
        otherName: _ride.clientFirstName,
        otherPhotoUrl: _ride.clientPhotoUrl,
        otherUserId: _ride.clientUserId,
        otherPhone: _clientPhone ?? _ride.clientPhone,
      ),
    ));
  }

  void _openProfile() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            DriverProfilePage(online: _alwaysOnline, duringActiveRide: true),
      ));

  @override
  Widget build(BuildContext context) {
    final (etaTime, etaKm) = _eta;
    final done = _currentStep == ActiveRideStep.completed;

    return PopScope(
      // La course en cours ne se quitte pas par erreur (retour Android).
      canPop: done && _isPaid,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          showDriverSnack(context,
              'Course en cours : terminez-la et encaissez le paiement avant de quitter.');
        }
      },
      child: Scaffold(
        backgroundColor: MooviColors2.chipGrey,
        body: Stack(children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(target: _pickup, zoom: 14),
            style: _mapStyle,
            zoomControlsEnabled: false,
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: false,
            padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).size.height * 0.3),
            markers: {
              Marker(
                markerId: const MarkerId('pickup'),
                position: _pickup,
                icon: BitmapDescriptor.defaultMarkerWithHue(
                    BitmapDescriptor.hueOrange),
                infoWindow: InfoWindow(title: 'Départ', snippet: _ride.from),
              ),
              if (_ride.destinationLocation != null)
                Marker(
                  markerId: const MarkerId('destination'),
                  position: _dropoff,
                  infoWindow:
                      InfoWindow(title: 'Destination', snippet: _ride.to),
                ),
            },
            polylines: {
              if (_ride.destinationLocation != null)
                Polyline(
                  polylineId: const PolylineId('route'),
                  points: _route ?? [_pickup, _dropoff],
                  color: MooviColors2.orange,
                  width: 6,
                ),
            },
          ),

          // En-tête : EN LIGNE, avatar, temps / distance.
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Column(children: [
                Row(children: [
                  const OnlineChip(online: true),
                  const Spacer(),
                  DriverAvatarButton(onTap: _openProfile),
                ]),
                const SizedBox(height: 12),
                if (!done)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: MooviShape.softShadow,
                    ),
                    child: IntrinsicHeight(
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _top(etaTime, 'ARRIVÉE',
                            valueColor: const Color(0xFFB2600A)),
                        const VerticalDivider(
                            width: 28,
                            thickness: 1,
                            color: MooviColors2.border),
                        _top(etaKm, 'DISTANCE'),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),

          // Feuille du passager.
          DraggableScrollableSheet(
            initialChildSize: 0.38,
            minChildSize: 0.3,
            maxChildSize: 0.66,
            builder: (context, controller) => Container(
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
                boxShadow: [
                  BoxShadow(
                      color: Color(0x2E000000),
                      blurRadius: 24,
                      offset: Offset(0, -2)),
                ],
              ),
              child: ListView(
                controller: controller,
                padding: EdgeInsets.fromLTRB(
                    20, 10, 20, 20 + MediaQuery.of(context).padding.bottom),
                children: _sheet(),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  List<Widget> _sheet() {
    final (label, icon) = _button;
    final rating = _ride.clientRating;
    final level = (_ride.clientLevel ?? 'Client').toLowerCase() == 'premium'
        ? 'Client Premium'
        : 'Client';
    final photo = _ride.clientPhotoUrl;

    return [
      Center(
        child: Container(
          width: 42,
          height: 5,
          decoration: BoxDecoration(
            color: MooviColors2.peach,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: MonoLabel(_stepLabel,
              size: 10, weight: FontWeight.w700, color: MooviColors2.orange),
        ),
        // Course Confort (un véhicule Confort assure aussi des courses
        // Voiture) : puce de catégorie.
        if (_ride.isConfort) ...[
          const SizedBox(width: 8),
          VehicleTypeChip(type: _ride.type),
        ],
        if (_ride.scheduledAt != null) ...[
          const SizedBox(width: 8),
          ScheduledBadge(_ride.scheduledAt!, compact: true),
        ],
      ]),
      const SizedBox(height: 12),
      Row(children: [
        ClipOval(
          child: Container(
            width: 58,
            height: 58,
            color: MooviColors2.peach,
            alignment: Alignment.center,
            child: photo != null
                ? Image.network(
                    photo,
                    headers: ApiClient.instance.authHeaders,
                    width: 58,
                    height: 58,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _initial(),
                  )
                : _initial(),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_ride.clientFirstName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Row(children: [
              const Icon(Icons.star_rounded,
                  size: 17, color: Color(0xFFF5B400)),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  '${rating != null && rating > 0 ? rating.toStringAsFixed(1) : '–'} • $level',
                  style: const TextStyle(
                      fontSize: 14.5, color: MooviColors2.textGrey),
                ),
              ),
            ]),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(formatMoney(finalPrice, currency: _ride.currency),
              style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: MooviColors2.orange)),
          MonoLabel(
            _priceLabel,
            size: 10,
            weight: FontWeight.w700,
            color: _isPaid ? MooviColors2.success : MooviColors2.ink,
          ),
        ]),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: OutlineBtn(
            label: 'Appeler',
            icon: Icons.call_outlined,
            borderColor: MooviColors2.action,
            height: 54,
            onPressed: () =>
                ContactService.call(context, _clientPhone ?? _ride.clientPhone),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlineBtn(
            label: 'Message',
            icon: Icons.chat_outlined,
            borderColor: MooviColors2.action,
            height: 54,
            onPressed: _openChat,
          ),
        ),
      ]),
      const SizedBox(height: 14),
      OrangeButton(
        label: label,
        icon: icon,
        height: 58,
        loading: _busy,
        onPressed: _advanceStep,
      ),
      if (_currentStep.index < ActiveRideStep.inProgress.index) ...[
        const SizedBox(height: 6),
        Center(
          child: TextButton.icon(
            onPressed: _busy ? null : _cancelByDriver,
            style: TextButton.styleFrom(foregroundColor: MooviColors2.danger),
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('Annuler la course',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ],
      const SizedBox(height: 12),
      const Divider(height: 1, color: Color(0xFFF0F1F3)),
      const SizedBox(height: 16),
      RouteLine(from: _ride.from, to: _ride.to, addressSize: 15),
    ];
  }

  Widget _initial() => Text(
        _ride.clientFirstName.isEmpty
            ? '?'
            : _ride.clientFirstName[0].toUpperCase(),
        style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: MooviColors2.orange),
      );

  Widget _top(String value, String label,
          {Color valueColor = MooviColors2.ink}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        Text(value,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w500, color: valueColor)),
        MonoLabel(label,
            size: 9, weight: FontWeight.w700, color: MooviColors2.ink),
      ]);
}
