import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../services/realtime_service.dart';
import '../../services/session.dart';
import '../../theme/moovi_tokens.dart';
import '../wallet/moovi_format.dart';
import 'active_ride_page.dart';
import 'driver_theme.dart';
import 'negotiate_price_page.dart';
import 'ride_offer.dart';

/// Détails d'une course disponible (maquette 103) : feuille blanche posée
/// sur la carte, Refuser / Négocier / Accepter.
class RideDetailsPage extends StatefulWidget {
  final RideOffer offer;
  const RideDetailsPage({super.key, required this.offer});

  /// Course dont le détail est affiché : c'est cette page (et non la liste)
  /// qui ouvre la course active quand l'offre est acceptée.
  static String? watchingRideId;

  @override
  State<RideDetailsPage> createState() => _RideDetailsPageState();
}

class _RideDetailsPageState extends State<RideDetailsPage> {
  StreamSubscription? _rideSubscription;
  StreamSubscription<RealtimeEvent>? _expiredSub;
  bool _isSending = false;
  bool _offerSent = false;
  bool _offerExpired = false;
  int? _sentPrice;
  String? _mapStyle;

  /// Fin de validité de la proposition (heure locale corrigée du décalage
  /// d'horloge avec le serveur) et secondes restantes affichées.
  DateTime? _expiresAt;
  int _remaining = 0;
  Timer? _countdown;

  /// Durée de validité d'une proposition si l'API ne la précise pas.
  static const _offerTtl = Duration(seconds: 15);

  RideOffer get offer => widget.offer;

  @override
  void initState() {
    super.initState();
    RideDetailsPage.watchingRideId = offer.id;
    loadLightMapStyle().then((s) {
      if (mounted) setState(() => _mapStyle = s);
    });
    _listenToRideStatus();
    // Proposition expirée côté serveur (`ride:offer_expired`).
    _expiredSub = RealtimeService.instance
        .on(const {'ride:offer_expired'})
        .where((e) =>
            e.rideId == offer.id &&
            (e.data['driverId'] == null ||
                e.data['driverId']?.toString() == _myDriverId))
        .listen((_) => _expire());
  }

  @override
  void dispose() {
    if (RideDetailsPage.watchingRideId == offer.id) {
      RideDetailsPage.watchingRideId = null;
    }
    _rideSubscription?.cancel();
    _expiredSub?.cancel();
    _countdown?.cancel();
    super.dispose();
  }

  /// Échéance locale de la proposition : `offer.expiresAt` corrigé de l'écart
  /// entre l'horloge du téléphone et `serverTime`.
  DateTime _expiryFrom(Map<String, dynamic> result) {
    final now = DateTime.now();
    final o = result['offer'] is Map
        ? Map<String, dynamic>.from(result['offer'] as Map)
        : result;
    final expires = asDate(o['expiresAt'] ?? result['expiresAt']);
    if (expires == null) return now.add(_offerTtl);
    final server = asDate(result['serverTime'] ?? o['serverTime']);
    final drift = server == null ? Duration.zero : server.difference(now);
    final local = expires.subtract(drift);
    final left = local.difference(now);
    // Valeur incohérente (horloges très décalées) : durée par défaut.
    if (left.isNegative || left > const Duration(minutes: 2)) {
      return now.add(_offerTtl);
    }
    return local;
  }

  void _startCountdown(DateTime expiresAt) {
    _countdown?.cancel();
    _expiresAt = expiresAt;
    void tick() {
      if (!mounted) return;
      final left = _expiresAt!.difference(DateTime.now());
      if (left <= Duration.zero) {
        _expire();
        return;
      }
      setState(() => _remaining = (left.inMilliseconds / 1000).ceil());
    }

    tick();
    _countdown =
        Timer.periodic(const Duration(milliseconds: 500), (_) => tick());
  }

  /// La proposition n'a pas été acceptée à temps : on peut en renvoyer une
  /// tant que la course est en recherche (sinon l'écran se ferme).
  void _expire() {
    _countdown?.cancel();
    if (!mounted || !_offerSent) return;
    setState(() {
      _offerSent = false;
      _offerExpired = true;
      _remaining = 0;
    });
  }

  /// Identifiant du profil chauffeur (`drivers.id`) : c'est lui que l'API
  /// renseigne dans `ride.driverId`, pas l'identifiant utilisateur.
  String? get _myDriverId =>
      DriverService.instance.cachedDriver?['id']?.toString() ??
      AppSession.instance.currentUser?.driverId;

  void _listenToRideStatus() {
    _rideSubscription =
        DriverService.instance.streamRide(offer.id).listen((data) {
      if (!mounted) return;
      final status = data['status']?.toString();
      final driverId = data['driverId']?.toString();

      // Le client a accepté notre offre : course active.
      if (status == 'accepted' && driverId != null && driverId == _myDriverId) {
        _rideSubscription?.cancel();
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ActiveRidePage(
              offer: RideOffer.fromApi(data).copyClientFrom(offer),
              agreedPrice: asNum(data['agreedPrice'])?.toInt() ?? offer.price,
              initialStatus: status,
            ),
          ),
        );
        return;
      }

      // Course attribuée à un autre chauffeur, annulée ou expirée.
      if (status != null && status != 'searching') {
        final message = switch (status) {
          'cancelled' => 'Le passager a annulé cette course.',
          'expired' => 'Cette demande de course a expiré.',
          _ => 'Course attribuée à un autre chauffeur',
        };
        _leave(message);
      }
    }, onError: (Object e) {
      // Un chauffeur candidat perd l'accès à la course (403 / 404) dès
      // qu'elle est attribuée à un autre chauffeur ou supprimée.
      if (e is ApiException && (e.statusCode == 403 || e.statusCode == 404)) {
        _leave('Course attribuée à un autre chauffeur');
      }
    });
  }

  bool _leaving = false;

  /// Ferme l'écran une seule fois avec un message.
  void _leave(String message) {
    if (!mounted || _leaving) return;
    _leaving = true;
    _rideSubscription?.cancel();
    showDriverSnack(context, message);
    Navigator.maybePop(context);
  }

  Future<void> _submitOffer(int price) async {
    setState(() => _isSending = true);
    final Map<String, dynamic> result;
    try {
      // Nom, véhicule, plaque, note et photo sont renseignés par l'API.
      result = await DriverService.instance
          .sendDriverOffer(rideId: offer.id, price: price);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      final String message;
      if (e is ApiException && e.code == 'FIXED_PRICE') {
        message = 'Course à prix fixe : seul le prix de '
            '${offer.money(offer.price)} peut être accepté.';
      } else if (e is ApiException && e.code == 'PRICE_TOO_HIGH') {
        final max = asNum(e.details?['max']) ?? offer.maxOfferPrice;
        message = max == null
            ? "Prix trop élevé (130 % de l'estimation au maximum)."
            : 'Prix trop élevé : maximum ${offer.money(max)} '
                "(130 % de l'estimation).";
      } else {
        message = errorMessage(e);
      }
      showDriverSnack(context, message, error: true);
      return;
    }

    if (!mounted) return;
    setState(() {
      _isSending = false;
      _offerSent = true;
      _offerExpired = false;
      _sentPrice = price;
    });
    _startCountdown(_expiryFrom(result));
  }

  Future<void> _negotiate() async {
    final proposed = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.25),
      useSafeArea: true,
      builder: (_) => NegotiatePriceSheet(offer: offer),
    );
    if (proposed != null) _submitOffer(proposed);
  }

  @override
  Widget build(BuildContext context) {
    final pickup = offer.departureLocation ?? defaultMapCenter();
    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: MooviColors2.chipGrey,
      body: Stack(children: [
        // Carte claire en fond (non interactive).
        Positioned.fill(
          child: GoogleMap(
            initialCameraPosition: CameraPosition(target: pickup, zoom: 14),
            style: _mapStyle,
            liteModeEnabled: true,
            zoomControlsEnabled: false,
            myLocationButtonEnabled: false,
            mapToolbarEnabled: false,
            scrollGesturesEnabled: false,
            zoomGesturesEnabled: false,
            rotateGesturesEnabled: false,
            tiltGesturesEnabled: false,
          ),
        ),
        Positioned.fill(
          top: top + 18,
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
              boxShadow: [
                BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 24,
                    offset: Offset(0, -4)),
              ],
            ),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 18, 6),
                child: Row(children: [
                  IconButton(
                    tooltip: 'Retour',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: MooviColors2.ink),
                  ),
                  const Expanded(
                    child: Text('Détails de la course',
                        style: TextStyle(
                            fontFamily: MooviText.family,
                            fontSize: 20,
                            fontWeight: FontWeight.w500,
                            color: MooviColors2.ink)),
                  ),
                  IdTag(offer.shortId),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
                  children: [
                    if (offer.scheduledAt != null) ...[
                      Center(child: ScheduledBadge(offer.scheduledAt!)),
                      const SizedBox(height: 12),
                    ],
                    _priceCard(),
                    const SizedBox(height: 16),
                    _mapPreview(pickup),
                    const SizedBox(height: 16),
                    _routeCard(),
                    if (_offerSent || _offerExpired) ...[
                      const SizedBox(height: 16),
                      _offerExpired ? _expiredBanner() : _sentBanner(),
                    ],
                  ],
                ),
              ),
              _buttons(),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _priceCard() => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: MooviColors2.peach, width: 1.5),
        ),
        child: Column(children: [
          MonoLabel(offer.priceLabel, size: 10, weight: FontWeight.w700),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(formatNumber(offer.price),
                  style: const TextStyle(
                      fontFamily: MooviText.family,
                      fontSize: 50,
                      fontWeight: FontWeight.w300,
                      color: MooviColors2.ink)),
              const SizedBox(width: 8),
              Text(offer.currencyText,
                  style: const TextStyle(
                      fontFamily: MooviText.family,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      color: MooviColors2.orange)),
            ],
          ),
          const SizedBox(height: 6),
          MooviEstimateChip(offer.mooviPrice,
              currency: offer.currency, prefix: 'Estimation : '),
          const SizedBox(height: 14),
          IntrinsicHeight(
            child: Row(children: [
              Expanded(
                  child:
                      _mini(Icons.route_rounded, '${offer.km} km', 'DISTANCE')),
              const VerticalDivider(width: 1, color: MooviColors2.border),
              Expanded(
                  child: _mini(
                      Icons.schedule_rounded, '${offer.minutes} min', 'DURÉE')),
            ]),
          ),
        ]),
      );

  Widget _mini(IconData icon, String value, String label) => Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 18, color: MooviColors2.orange),
          const SizedBox(width: 6),
          Text(value,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
        ]),
        const SizedBox(height: 4),
        MonoLabel(label,
            size: 9.5, weight: FontWeight.w700, color: MooviColors2.brown),
      ]);

  Widget _mapPreview(LatLng pickup) {
    final dest = offer.destinationLocation;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        height: 140,
        child: GoogleMap(
          initialCameraPosition: CameraPosition(target: pickup, zoom: 13),
          style: _mapStyle,
          liteModeEnabled: true,
          zoomControlsEnabled: false,
          myLocationButtonEnabled: false,
          mapToolbarEnabled: false,
          markers: {
            Marker(markerId: const MarkerId('pickup'), position: pickup),
            if (dest != null)
              Marker(
                markerId: const MarkerId('destination'),
                position: dest,
                icon: BitmapDescriptor.defaultMarkerWithHue(
                    BitmapDescriptor.hueOrange),
              ),
          },
          polylines: {
            if (dest != null)
              Polyline(
                polylineId: const PolylineId('route'),
                points: [pickup, dest],
                color: MooviColors2.orange,
                width: 4,
              ),
          },
        ),
      ),
    );
  }

  Widget _routeCard() {
    String km(double v) => v > 0 ? '$v km' : '–';
    return WhiteCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(children: [
        RouteLine(
          from: offer.from,
          to: offer.to,
          addressSize: 17,
          startColor: MooviColors2.brown,
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: MooviColors2.chipGrey,
            borderRadius: BorderRadius.circular(14),
          ),
          child: IntrinsicHeight(
            child: Row(children: [
              Expanded(
                  child: _cell('DISTANCE\nCLIENT', km(offer.clientDistanceKm))),
              const VerticalDivider(width: 1, color: Color(0xFFDDE0E4)),
              Expanded(
                  child: _cell('TOTAL',
                      km(offer.totalKm > 0 ? offer.totalKm : offer.km))),
              const VerticalDivider(width: 1, color: Color(0xFFDDE0E4)),
              Expanded(
                child: _cell('ESTIMATION',
                    '${offer.rideMinutes > 0 ? offer.rideMinutes : offer.minutes} min'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _cell(String label, String value) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          MonoLabel(label,
              size: 9,
              weight: FontWeight.w700,
              color: MooviColors2.ink,
              textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(value,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ],
      );

  Widget _sentBanner() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: MooviColors2.peach,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          SizedBox(
            width: 34,
            height: 34,
            child: Stack(alignment: Alignment.center, children: [
              CircularProgressIndicator(
                strokeWidth: 2.5,
                color: MooviColors2.orange,
                backgroundColor: Colors.white,
                value: (_remaining / _offerTtl.inSeconds).clamp(0.0, 1.0),
              ),
              Text('$_remaining',
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Proposition envoyée · $_remaining s',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                'Offre de ${offer.money(_sentPrice ?? offer.price)}. Vous '
                "serez redirigé automatiquement si le client l'accepte.",
                style: const TextStyle(fontSize: 12.5, height: 1.35),
              ),
            ]),
          ),
        ]),
      );

  Widget _expiredBanner() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: MooviColors2.dangerSoft,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(children: [
          Icon(Icons.timer_off_outlined, color: MooviColors2.danger),
          SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Proposition expirée',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: MooviColors2.danger)),
              SizedBox(height: 2),
              Text(
                  "Le passager n'a pas répondu à temps. La course est "
                  'toujours en recherche : vous pouvez renvoyer une '
                  'proposition.',
                  style: TextStyle(fontSize: 12.5, height: 1.35)),
            ]),
          ),
        ]),
      );

  Widget _buttons() {
    final bottom = MediaQuery.of(context).padding.bottom;
    final padding = EdgeInsets.fromLTRB(16, 10, 16, bottom + 14);
    if (_offerSent) {
      return Padding(
        padding: padding,
        child: OrangeButton(
            label: 'Proposition envoyée · $_remaining s', onPressed: null),
      );
    }
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    const text = TextStyle(
        fontFamily: MooviText.family,
        fontSize: 16,
        fontWeight: FontWeight.w600);
    final row = Row(children: [
      Expanded(
        flex: 10,
        child: SizedBox(
          height: 54,
          child: OutlinedButton(
            onPressed: _isSending ? null : () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(
              foregroundColor: MooviColors2.orange,
              side: const BorderSide(color: MooviColors2.border, width: 1.4),
              padding: EdgeInsets.zero,
              shape: shape,
            ),
            child: const Text('Refuser', style: text),
          ),
        ),
      ),
      if (!offer.isFixedPrice) ...[
        const SizedBox(width: 10),
        Expanded(
          flex: 13,
          child: SizedBox(
            height: 54,
            child: OutlinedButton(
              onPressed: _isSending ? null : _negotiate,
              style: OutlinedButton.styleFrom(
                foregroundColor: MooviColors2.ink,
                side: const BorderSide(color: MooviColors2.ink, width: 1.4),
                padding: EdgeInsets.zero,
                shape: shape,
              ),
              child: const Text('Négocier', style: text),
            ),
          ),
        ),
      ],
      const SizedBox(width: 10),
      Expanded(
        flex: 13,
        child: SizedBox(
          height: 54,
          child: ElevatedButton(
            onPressed: _isSending ? null : () => _submitOffer(offer.price),
            style: ElevatedButton.styleFrom(
              backgroundColor: MooviColors2.orange,
              foregroundColor: Colors.white,
              disabledBackgroundColor:
                  MooviColors2.orange.withValues(alpha: 0.5),
              elevation: 3,
              shadowColor: MooviColors2.orange.withValues(alpha: 0.4),
              padding: EdgeInsets.zero,
              shape: shape,
            ),
            child: _isSending
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2),
                  )
                : const Text('Accepter', style: text),
          ),
        ),
      ),
    ]);
    if (!_offerExpired) return Padding(padding: padding, child: row);
    return Padding(
      padding: padding,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        OrangeButton(
          label: 'Renvoyer une proposition',
          icon: Icons.refresh_rounded,
          loading: _isSending,
          onPressed: () => _submitOffer(_sentPrice ?? offer.price),
        ),
        const SizedBox(height: 10),
        row,
      ]),
    );
  }
}
