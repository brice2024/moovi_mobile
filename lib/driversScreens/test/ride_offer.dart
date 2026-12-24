import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../functions.dart';
import '../../services/api_client.dart';
import '../../theme/moovi_countries.dart';

/// Course vue par le chauffeur (`GET /api/rides/available`, `ride:new`,
/// `GET /api/rides/<id>`).
class RideOffer {
  final String id;

  /// Catégorie de la course ([RideType] de `functions.dart`).
  final RideType type;

  /// Catégorie exacte côté API : voiture | confort | moto.
  final String rideTypeName;
  final String from;
  final String to;

  /// Durée et distance du trajet (départ → destination).
  final int minutes;
  final double km;

  /// Prix de la course (prix convenu, sinon prix du passager), dans la
  /// monnaie [currency].
  final int price;

  /// Monnaie de la course (`currency` de l'API : XOF, XAF, MAD).
  final String? currency;

  /// Estimation Moovi (`estimatedPrice`), null si l'API ne la fournit pas.
  final int? estimatedPrice;

  /// Prix minimum de la course (`minPrice`).
  final int? minPrice;

  /// Prix maximum qu'un chauffeur peut proposer (`driverMaxPrice` de l'API,
  /// calculé par le serveur à partir de l'estimation Moovi).
  final int? driverMaxPrice;

  /// `fixed` (prix imposé, non négociable) ou `client` (prix du passager).
  final String priceType;

  /// Distance et durée totales pour le chauffeur (approche + trajet).
  final double clientDistanceKm;
  final int rideMinutes;
  final double totalKm;

  final String? clientId;
  final String? clientUserId;
  final String? clientName;
  final String? clientPhone;
  final String? clientPhotoUrl;
  final double? clientRating;

  /// « Premium » ou « Client ».
  final String? clientLevel;
  final LatLng? departureLocation;
  final LatLng? destinationLocation;

  /// Prise en charge planifiée (heure locale), null pour une course immédiate.
  final DateTime? scheduledAt;

  /// Moovi Free Ride : course payée par Moovi (« Course sponsorisée par
  /// Moovi »), sans commission ; le passager ne paie rien.
  final bool sponsored;

  const RideOffer({
    required this.id,
    required this.type,
    this.rideTypeName = 'voiture',
    required this.from,
    required this.to,
    required this.minutes,
    required this.km,
    required this.price,
    this.currency,
    this.estimatedPrice,
    this.minPrice,
    this.driverMaxPrice,
    this.priceType = 'client',
    this.clientDistanceKm = 0,
    this.rideMinutes = 0,
    this.totalKm = 0,
    this.clientId,
    this.clientUserId,
    this.clientName,
    this.clientPhone,
    this.clientPhotoUrl,
    this.clientRating,
    this.clientLevel,
    this.departureLocation,
    this.destinationLocation,
    this.scheduledAt,
    this.sponsored = false,
  });

  bool get isMoto => type == RideType.moto;

  /// Course Confort : réservée aux véhicules Confort.
  bool get isConfort => type == RideType.confort;

  /// Montant formaté dans la monnaie de la course (« 2 500 FCFA »).
  String money(num amount) => formatMoney(amount, currency: currency);

  /// Libellé de la monnaie seule (« FCFA », « MAD »).
  String get currencyText => currencyLabel(currency);

  /// Prix imposé : pas de négociation (Accepter / Refuser uniquement).
  bool get isFixedPrice => priceType == 'fixed';

  /// Estimation Moovi, à défaut le prix de la course.
  int get mooviPrice => estimatedPrice ?? price;

  /// Part maximale de l'estimation qu'un chauffeur peut proposer : valeur de
  /// repli, utilisée seulement si l'API ne donne pas `driverMaxPrice`.
  static const double maxOfferRatio = 1.3;

  /// Prix maximum d'une proposition : `driverMaxPrice` de l'API, sinon
  /// [maxOfferRatio] × l'estimation (null si aucune estimation).
  int? get maxOfferPrice =>
      driverMaxPrice ??
      (estimatedPrice == null
          ? null
          : (estimatedPrice! * maxOfferRatio).floor());

  /// Libellé du prix : PRIX FIXE, PRIX CLIENT (prix du passager différent de
  /// l'estimation) ou ESTIMATION (le passager a gardé l'estimation Moovi).
  String get priceLabel {
    if (isFixedPrice) return 'PRIX FIXE';
    if (estimatedPrice != null && estimatedPrice != price) return 'PRIX CLIENT';
    return 'ESTIMATION';
  }

  /// Identifiant court affiché (« 4892A »).
  String get shortId {
    final clean = id.replaceAll('-', '').toUpperCase();
    return clean.length <= 5 ? clean : clean.substring(0, 5);
  }

  /// Prénom du passager.
  String get clientFirstName {
    final name = (clientName ?? '').trim();
    if (name.isEmpty) return 'Passager';
    return name.split(RegExp(r'\s+')).first;
  }

  /// Complète les champs absents (client, distances d'approche, estimation)
  /// avec ceux de [other] (ex. la carte de la liste des courses).
  RideOffer copyClientFrom(RideOffer other) => RideOffer(
        id: id,
        type: type,
        rideTypeName: rideTypeName,
        from: from,
        to: to,
        minutes: minutes > 0 ? minutes : other.minutes,
        km: km > 0 ? km : other.km,
        price: price > 0 ? price : other.price,
        currency: currency ?? other.currency,
        estimatedPrice: estimatedPrice ?? other.estimatedPrice,
        minPrice: minPrice ?? other.minPrice,
        driverMaxPrice: driverMaxPrice ?? other.driverMaxPrice,
        priceType: priceType,
        clientDistanceKm:
            clientDistanceKm > 0 ? clientDistanceKm : other.clientDistanceKm,
        rideMinutes: rideMinutes > 0 ? rideMinutes : other.rideMinutes,
        totalKm: totalKm > 0 ? totalKm : other.totalKm,
        clientId: clientId ?? other.clientId,
        clientUserId: clientUserId ?? other.clientUserId,
        clientName: clientName ?? other.clientName,
        clientPhone: clientPhone ?? other.clientPhone,
        clientPhotoUrl: clientPhotoUrl ?? other.clientPhotoUrl,
        clientRating: clientRating ?? other.clientRating,
        clientLevel: clientLevel ?? other.clientLevel,
        departureLocation: departureLocation ?? other.departureLocation,
        destinationLocation: destinationLocation ?? other.destinationLocation,
        scheduledAt: scheduledAt ?? other.scheduledAt,
        sponsored: sponsored || other.sponsored,
      );

  factory RideOffer.fromApi(Map<String, dynamic> data) {
    final typeStr =
        data['rideType']?.toString().trim().toLowerCase() ?? 'voiture';
    final type = RideType.fromApi(typeStr);

    LatLng? point(dynamic value) {
      if (value is! Map) return null;
      final lat = asNum(value['latitude']);
      final lng = asNum(value['longitude']);
      if (lat == null || lng == null) return null;
      return LatLng(lat.toDouble(), lng.toDouble());
    }

    num? positive(dynamic v) {
      final n = asNum(v);
      return n != null && n > 0 ? n : null;
    }

    final price = (positive(data['finalPrice']) ??
            positive(data['agreedPrice']) ??
            positive(data['price']) ??
            0)
        .toInt();
    final rideKm = ((asNum(data['distanceMeters']) ?? 0) / 1000);
    final rideMin = ((asNum(data['durationSeconds']) ?? 0) / 60).round();
    final pickupKm = (asNum(data['pickupDistanceKm']) ?? 0).toDouble();
    final pickupMin = (asNum(data['pickupEtaMinutes']) ?? 0).toInt();

    double round1(num v) => double.parse(v.toStringAsFixed(1));
    String? str(dynamic v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    final priceType = data['priceType']?.toString().toLowerCase();

    return RideOffer(
      id: (data['id'] ?? data['rideId']).toString(),
      type: type,
      rideTypeName: typeStr,
      from: data['departureAddress']?.toString() ?? 'Point de départ',
      to: data['destinationAddress']?.toString() ?? 'Destination',
      minutes: rideMin,
      km: round1(rideKm),
      price: price,
      currency: str(data['currency']),
      estimatedPrice: positive(data['estimatedPrice'])?.round(),
      minPrice: positive(data['minPrice'])?.round(),
      driverMaxPrice: positive(data['driverMaxPrice'])?.round(),
      priceType: priceType == 'fixed' ? 'fixed' : 'client',
      clientDistanceKm: round1(pickupKm),
      rideMinutes: pickupMin + rideMin,
      totalKm: round1(pickupKm + rideKm),
      clientId: str(data['clientId']),
      clientUserId: str(data['clientUserId']),
      clientName: str(data['clientName']),
      clientPhone: str(data['clientPhone']),
      clientPhotoUrl: str(data['clientPhotoUrl']),
      clientRating: asNum(data['clientRating'])?.toDouble(),
      clientLevel: str(data['clientLevel']),
      departureLocation: point(data['departure']),
      destinationLocation: point(data['destination']),
      scheduledAt: rideScheduledAt(data),
      sponsored: data['sponsored'] == true,
    );
  }
}

// ---------------------------------------------------------------------------
// Règles pures sur une course vue par le chauffeur (testées unitairement).
// ---------------------------------------------------------------------------

/// Statuts d'une course attribuée encore à mener (approche, prise en charge,
/// trajet).
const Set<String> kDriverBusyStatuses = {
  'accepted',
  'driver_arrived',
  'in_progress',
};

/// La course est attribuée au chauffeur connecté : `assignedToYou` de l'API
/// quand il est présent, sinon comparaison de `driverId` (identifiant du
/// profil chauffeur, pas de l'utilisateur).
bool rideAssignedToMe(Map<String, dynamic> ride, String? myDriverId) {
  final flag = ride['assignedToYou'];
  if (flag is bool) return flag;
  final driverId = ride['driverId']?.toString();
  return driverId != null &&
      myDriverId != null &&
      myDriverId.isNotEmpty &&
      driverId == myDriverId;
}

/// La course n'est plus (ou pas) attribuée au chauffeur connecté : remise en
/// recherche, ou attribuée à un autre. Le détail renvoyé aux autres candidats
/// peut être minimal (`id`, `status`, `assignedToYou: false`) : aucun autre
/// champ n'est requis.
bool rideAssignedToOther(Map<String, dynamic> ride, String? myDriverId) {
  final status = ride['status']?.toString();
  if (status == 'searching') return false;
  if (ride['assignedToYou'] == false) {
    return status != 'cancelled' && status != 'expired';
  }
  final driverId = ride['driverId']?.toString();
  return driverId != null &&
      myDriverId != null &&
      myDriverId.isNotEmpty &&
      driverId != myDriverId;
}

/// Issue d'une course pour un chauffeur candidat (écran de détail).
enum CandidateRideOutcome {
  /// Toujours en recherche : rien à faire.
  open,

  /// Le passager a accepté l'offre de ce chauffeur.
  assignedToMe,

  /// Attribuée à un autre chauffeur.
  assignedToOther,
  cancelled,
  expired,
}

CandidateRideOutcome candidateRideOutcome(
    Map<String, dynamic> ride, String? myDriverId) {
  final status = ride['status']?.toString();
  if (status == null || status == 'searching') return CandidateRideOutcome.open;
  if (status == 'cancelled') return CandidateRideOutcome.cancelled;
  if (status == 'expired') return CandidateRideOutcome.expired;
  if (rideAssignedToMe(ride, myDriverId)) {
    return CandidateRideOutcome.assignedToMe;
  }
  return CandidateRideOutcome.assignedToOther;
}

/// Course que le chauffeur connecté doit encore mener ou encaisser :
/// attribuée à lui, en cours, ou terminée et pas encore réglée.
bool isDriverActiveRide(Map<String, dynamic> ride, String? myDriverId) {
  if (!rideAssignedToMe(ride, myDriverId)) return false;
  final status = ride['status']?.toString();
  if (kDriverBusyStatuses.contains(status)) return true;
  return status == 'completed' && ride['isPaid'] != true;
}

/// Message affiché au chauffeur quand sa course est annulée, selon
/// `cancelledBy` (passenger | driver | admin | system) et `cancelReason`.
String rideCancelledMessage(Map<String, dynamic> ride) {
  final reason = ride['cancelReason']?.toString().trim() ?? '';
  switch (ride['cancelledBy']?.toString()) {
    case 'passenger':
      return 'La course a été annulée par le passager.';
    case 'admin':
      return 'La course a été annulée par l\'équipe Moovi.';
    case 'system':
      return reason.isEmpty
          ? 'La course a été annulée automatiquement.'
          : 'La course a été annulée automatiquement : '
              '${reason.replaceFirst(RegExp(r'\.+$'), '')}.';
    case 'driver':
      return 'Vous avez annulé cette course.';
    default:
      return 'La course a été annulée.';
  }
}
