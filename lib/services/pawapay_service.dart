import 'dart:async';

import '../theme/moovi_countries.dart';
import 'api_client.dart';

/// Opérateur Mobile Money supporté par PawaPay
class PawaPayOperator {
  final String code; // Ex: TMONEY_TGO, MTN_MOMO_COG, ORANGE_SEN
  final String name; // Ex: Airtel Money
  final String brand; // airtel, moov, mtn, orange, wave, vodacom, celtiis, tnm, zamtel, telecel

  /// Préfixes nationaux habituels, séparés par des virgules (ex. « 77, 78 »).
  /// HEURISTIQUE : la portabilité des numéros et les nouvelles tranches
  /// rendent la détection approximative ; elle ne sert qu'à présélectionner
  /// l'opérateur, jamais à remplacer un choix de l'utilisateur. Vide quand
  /// l'opérateur n'a pas de tranche propre (ex. Wave).
  final String prefix;

  const PawaPayOperator({
    required this.code,
    required this.name,
    required this.brand,
    this.prefix = '',
  });

  /// Nom sans le pays : « Wave Sénégal » -> « Wave »,
  /// « Moov Africa Togo (Flooz) » -> « Moov Africa (Flooz) ».
  String get shortName => name
      .replaceAll(
          RegExp(r'\s+(Gabon|Togo|Congo|RDC|Sénégal|Ghana|Kenya|Rwanda|Uganda|'
              r'Zambia|Tanzania|Malawi)(?=\s*\(|$)'),
          '')
      .trim();

  /// Initiales du logo : « Orange Money » -> « OM ».
  String get initials {
    final words = shortName
        .split('(')
        .first
        .split(RegExp(r'[\s\-]+'))
        .where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0]))
        .toList();
    if (words.isEmpty) return '?';
    return words.take(2).map((w) => w[0].toUpperCase()).join();
  }

  /// Préfixes locaux habituels (« 07 », « 90 », …).
  List<String> get prefixes => prefix
      .split(',')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
}

/// Pays supporté par PawaPay avec sa devise, indicatif et opérateurs.
///
/// Pour un pays où Moovi est ouvert ([PawaPayCountry.moovi]), le code, le
/// nom, l'indicatif et la devise viennent de `moovi_countries.dart` (source
/// unique) ; seuls le drapeau, les opérateurs et les montants suggérés sont
/// propres à PawaPay.
class PawaPayCountry {
  const PawaPayCountry({
    required String code,
    required String name,
    required this.flag,
    required String dialCode,
    required String currency,
    required this.operators,
    required this.suggestedAmounts,
  })  : moovi = null,
        _code = code,
        _name = name,
        _dialCode = dialCode,
        _currency = currency;

  /// Pays Moovi : identité lue dans [MooviCountry].
  const PawaPayCountry.moovi(
    MooviCountry this.moovi, {
    required this.flag,
    required this.operators,
    required this.suggestedAmounts,
  })  : _code = null,
        _name = null,
        _dialCode = null,
        _currency = null;

  /// Pays Moovi correspondant, null pour les autres pays PawaPay.
  final MooviCountry? moovi;
  final String? _code;
  final String? _name;
  final String? _dialCode;
  final String? _currency;

  final String flag;
  final List<PawaPayOperator> operators;
  final List<int> suggestedAmounts;

  /// Code ISO alpha-3 : GAB, CMR, CIV, SEN, BEN, TGO, COD, COG, GHA…
  String get code => moovi?.iso3 ?? _code!;
  String get name => moovi?.name ?? _name!;
  String get dialCode => moovi?.dialCode ?? _dialCode!;
  String get currency => moovi?.currency ?? _currency!;

  /// Même pays avec une autre liste d'opérateurs (ceux acceptés par l'API).
  PawaPayCountry withOperators(List<PawaPayOperator> list) => moovi != null
      ? PawaPayCountry.moovi(moovi!,
          flag: flag, operators: list, suggestedAmounts: suggestedAmounts)
      : PawaPayCountry(
          code: code,
          name: name,
          flag: flag,
          dialCode: dialCode,
          currency: currency,
          operators: list,
          suggestedAmounts: suggestedAmounts,
        );
}

/// Registre officiel multi-pays PawaPay.
///
/// Togo, Gabon et Sénégal sont des pays Moovi : indicatif et devise viennent
/// de `moovi_countries.dart`. Le Maroc (pays Moovi) n'y figure pas : PawaPay
/// ne le prend pas en charge.
///
/// Préfixes des pays Moovi (Togo, Gabon, Sénégal) : meilleures tranches
/// connues, alignées sur la détection de l'API (app/tools/pawapay.py). Ce
/// sont des heuristiques (portabilité, nouvelles tranches) : à revoir si un
/// opérateur ouvre une nouvelle tranche.
const List<PawaPayCountry> kPawaPayCountries = [
  // 1. TOGO (Mixx by yas & Moov Africa)
  PawaPayCountry.moovi(
    kTogo,
    flag: '🇹🇬',
    suggestedAmounts: [1000, 2000, 5000, 10000],
    operators: [
      // Togocom / Yas (T-Money, Mixx) : 90 à 93, 70 à 72.
      PawaPayOperator(
        code: 'TMONEY_TGO',
        name: 'Mixx by yas (T-Money Togocom)',
        brand: 'mixx',
        prefix: '90, 91, 92, 93, 70, 71, 72',
      ),
      // Moov Africa Togo (Flooz) : 96 à 99, 78, 79.
      PawaPayOperator(
        code: 'MOOV_TGO',
        name: 'Moov Africa Togo (Flooz)',
        brand: 'moov',
        prefix: '96, 97, 98, 99, 78, 79',
      ),
    ],
  ),

  // 2. GABON
  PawaPayCountry.moovi(
    kGabon,
    flag: '🇬🇦',
    suggestedAmounts: [2000, 5000, 10000, 20000],
    // Airtel : 074, 076, 077 (et toute la tranche 07x) ; Moov : 062, 065,
    // 066 (et toute la tranche 06x). Saisie avec ou sans le 0 initial.
    operators: [
      PawaPayOperator(
          code: 'AIRTEL_GAB',
          name: 'Airtel Money Gabon',
          brand: 'airtel',
          prefix: '074, 076, 077, 07'),
      PawaPayOperator(
          code: 'MOOV_GAB',
          name: 'Moov Money Gabon',
          brand: 'moov',
          prefix: '062, 065, 066, 06'),
    ],
  ),

  // 2. CAMEROUN
  PawaPayCountry(
    code: 'CMR',
    name: 'Cameroun',
    flag: '🇨🇲',
    dialCode: '+237',
    currency: 'XAF',
    suggestedAmounts: [2000, 5000, 10000, 25000],
    operators: [
      PawaPayOperator(code: 'MTN_MOMO_CMR', name: 'MTN Mobile Money', brand: 'mtn', prefix: '67'),
      PawaPayOperator(code: 'ORANGE_CMR', name: 'Orange Money', brand: 'orange', prefix: '69'),
    ],
  ),

  // 3. CÔTE D'IVOIRE
  PawaPayCountry(
    code: 'CIV',
    name: 'Côte d\'Ivoire',
    flag: '🇨🇮',
    dialCode: '+225',
    currency: 'XOF',
    suggestedAmounts: [2000, 5000, 10000, 25000],
    operators: [
      PawaPayOperator(code: 'ORANGE_CIV', name: 'Orange Money', brand: 'orange', prefix: '07'),
      PawaPayOperator(code: 'MTN_MOMO_CIV', name: 'MTN MoMo', brand: 'mtn', prefix: '05'),
      PawaPayOperator(code: 'WAVE_CIV', name: 'Wave Côte d\'Ivoire', brand: 'wave', prefix: '01'),
      PawaPayOperator(code: 'MOOV_CIV', name: 'Moov Money', brand: 'moov', prefix: '01'),
    ],
  ),

  // 4. SÉNÉGAL
  PawaPayCountry.moovi(
    kSenegal,
    flag: '🇸🇳',
    suggestedAmounts: [2000, 5000, 10000, 20000],
    // Orange : 77, 78 ; Free / Yas : 76. Wave n'a pas de tranche (compte
    // rattaché à n'importe quel numéro) : jamais détecté, choisi par
    // l'utilisateur. Expresso (70) n'est pas proposé par PawaPay / l'API.
    operators: [
      PawaPayOperator(code: 'ORANGE_SEN', name: 'Orange Money', brand: 'orange', prefix: '77, 78'),
      PawaPayOperator(code: 'FREE_SEN', name: 'Free Money', brand: 'free', prefix: '76'),
      PawaPayOperator(code: 'WAVE_SEN', name: 'Wave Sénégal', brand: 'wave'),
    ],
  ),

  // 5. BÉNIN
  PawaPayCountry(
    code: 'BEN',
    name: 'Bénin',
    flag: '🇧🇯',
    dialCode: '+229',
    currency: 'XOF',
    suggestedAmounts: [2000, 5000, 10000, 20000],
    operators: [
      PawaPayOperator(code: 'MTN_MOMO_BEN', name: 'MTN MoMo', brand: 'mtn', prefix: '97'),
      PawaPayOperator(code: 'MOOV_BEN', name: 'Moov Money', brand: 'moov', prefix: '95'),
      PawaPayOperator(code: 'CELTIIS_BEN', name: 'Celtiis Cash', brand: 'celtiis', prefix: '40'),
    ],
  ),


  // 7. RD CONGO
  PawaPayCountry(
    code: 'COD',
    name: 'RD Congo',
    flag: '🇨🇩',
    dialCode: '+243',
    currency: 'CDF',
    suggestedAmounts: [5000, 10000, 25000, 50000],
    operators: [
      PawaPayOperator(code: 'VODACOM_MPESA_COD', name: 'Vodacom M-Pesa', brand: 'vodacom', prefix: '81'),
      PawaPayOperator(code: 'AIRTEL_COD', name: 'Airtel Money RDC', brand: 'airtel', prefix: '99'),
      PawaPayOperator(code: 'ORANGE_COD', name: 'Orange Money RDC', brand: 'orange', prefix: '89'),
      PawaPayOperator(code: 'AFRIMONEY_COD', name: 'Afrimoney RDC', brand: 'africell', prefix: '90'),
    ],
  ),

  // 8. CONGO BRAZZAVILLE
  PawaPayCountry(
    code: 'COG',
    name: 'Congo-Brazzaville',
    flag: '🇨🇬',
    dialCode: '+242',
    currency: 'XAF',
    suggestedAmounts: [2000, 5000, 10000, 20000],
    operators: [
      PawaPayOperator(code: 'AIRTEL_COG', name: 'Airtel Money Congo', brand: 'airtel', prefix: '05'),
      PawaPayOperator(code: 'MTN_MOMO_COG', name: 'MTN MoMo Congo', brand: 'mtn', prefix: '06'),
    ],
  ),

  // 9. GHANA
  PawaPayCountry(
    code: 'GHA',
    name: 'Ghana',
    flag: '🇬🇭',
    dialCode: '+233',
    currency: 'GHS',
    suggestedAmounts: [50, 100, 250, 500],
    operators: [
      PawaPayOperator(code: 'MTN_MOMO_GHA', name: 'MTN MoMo Ghana', brand: 'mtn', prefix: '24'),
      PawaPayOperator(code: 'AIRTELTIGO_GHA', name: 'AT Money Ghana', brand: 'at', prefix: '26'),
      PawaPayOperator(code: 'VODAFONE_GHA', name: 'Telecel Cash', brand: 'telecel', prefix: '20'),
    ],
  ),

  // 10. KENYA
  PawaPayCountry(
    code: 'KEN',
    name: 'Kenya',
    flag: '🇰🇪',
    dialCode: '+254',
    currency: 'KES',
    suggestedAmounts: [500, 1000, 2500, 5000],
    operators: [
      PawaPayOperator(code: 'MPESA_KEN', name: 'Safaricom M-Pesa', brand: 'mpesa', prefix: '07'),
      PawaPayOperator(code: 'AIRTEL_KEN', name: 'Airtel Money Kenya', brand: 'airtel', prefix: '07'),
    ],
  ),

  // 11. RWANDA
  PawaPayCountry(
    code: 'RWA',
    name: 'Rwanda',
    flag: '🇷🇼',
    dialCode: '+250',
    currency: 'RWF',
    suggestedAmounts: [2000, 5000, 10000, 25000],
    operators: [
      PawaPayOperator(code: 'MTN_MOMO_RWA', name: 'MTN MoMo Rwanda', brand: 'mtn', prefix: '078'),
      PawaPayOperator(code: 'AIRTEL_RWA', name: 'Airtel Money Rwanda', brand: 'airtel', prefix: '073'),
    ],
  ),

  // 12. OUGANDA
  PawaPayCountry(
    code: 'UGA',
    name: 'Ouganda',
    flag: '🇺🇬',
    dialCode: '+256',
    currency: 'UGX',
    suggestedAmounts: [10000, 25000, 50000, 100000],
    operators: [
      PawaPayOperator(code: 'MTN_MOMO_UGA', name: 'MTN MoMo Uganda', brand: 'mtn', prefix: '077'),
      PawaPayOperator(code: 'AIRTEL_OAPI_UGA', name: 'Airtel Money Uganda', brand: 'airtel', prefix: '075'),
    ],
  ),

  // 13. ZAMBIE
  PawaPayCountry(
    code: 'ZMB',
    name: 'Zambie',
    flag: '🇿🇲',
    dialCode: '+260',
    currency: 'ZMW',
    suggestedAmounts: [50, 100, 250, 500],
    operators: [
      PawaPayOperator(code: 'AIRTEL_OAPI_ZMB', name: 'Airtel Money Zambia', brand: 'airtel', prefix: '097'),
      PawaPayOperator(code: 'MTN_MOMO_ZMB', name: 'MTN MoMo Zambia', brand: 'mtn', prefix: '096'),
      PawaPayOperator(code: 'ZAMTEL_ZMB', name: 'Zamtel Mobile Money', brand: 'zamtel', prefix: '095'),
    ],
  ),

  // 14. TANZANIE
  PawaPayCountry(
    code: 'TZA',
    name: 'Tanzanie',
    flag: '🇹🇿',
    dialCode: '+255',
    currency: 'TZS',
    suggestedAmounts: [10000, 25000, 50000, 100000],
    operators: [
      PawaPayOperator(code: 'VODACOM_TZA', name: 'Vodacom M-Pesa', brand: 'vodacom', prefix: '075'),
      PawaPayOperator(code: 'AIRTEL_TZA', name: 'Airtel Money Tanzania', brand: 'airtel', prefix: '078'),
      PawaPayOperator(code: 'TIGO_TZA', name: 'Tigo Pesa', brand: 'tigo', prefix: '071'),
      PawaPayOperator(code: 'HALOTEL_TZA', name: 'HaloPesa', brand: 'halotel', prefix: '062'),
    ],
  ),

  // 15. MOZAMBIQUE
  PawaPayCountry(
    code: 'MOZ',
    name: 'Mozambique',
    flag: '🇲🇿',
    dialCode: '+258',
    currency: 'MZN',
    suggestedAmounts: [200, 500, 1000, 2000],
    operators: [
      PawaPayOperator(code: 'EMOLA_MOZ', name: 'e-Mola Movitel', brand: 'emola', prefix: '86'),
      PawaPayOperator(code: 'VODACOM_MOZ', name: 'M-Pesa Vodacom', brand: 'vodacom', prefix: '84'),
    ],
  ),

  // 16. MALAWI
  PawaPayCountry(
    code: 'MWI',
    name: 'Malawi',
    flag: '🇲🇼',
    dialCode: '+265',
    currency: 'MWK',
    suggestedAmounts: [5000, 10000, 25000, 50000],
    operators: [
      PawaPayOperator(code: 'AIRTEL_MWI', name: 'Airtel Money Malawi', brand: 'airtel', prefix: '099'),
      PawaPayOperator(code: 'TNM_MWI', name: 'TNM Mpamba', brand: 'tnm', prefix: '088'),
    ],
  ),
];

/// Résultat d'une initiation / vérification de dépôt PawaPay
class PawaPayDepositResult {
  final bool success;
  final String depositId;
  final String status;
  final String? rejectionReason;
  final String? errorMessage;
  final bool isSimulated;
  final double? walletBalance;

  /// Montant crédité renvoyé par l'API (statut de la recharge).
  final num? amount;

  /// Code d'erreur de l'API (ex. `AMOUNT_OUT_OF_RANGE`) et ses détails
  /// (ex. `{min, max}`).
  final String? errorCode;
  final Map<String, dynamic>? errorDetails;

  const PawaPayDepositResult({
    required this.success,
    required this.depositId,
    required this.status,
    this.rejectionReason,
    this.errorMessage,
    this.isSimulated = false,
    this.walletBalance,
    this.amount,
    this.errorCode,
    this.errorDetails,
  });

  bool get isCompleted => status.toUpperCase() == 'COMPLETED';

  /// Échec définitif : on arrête de sonder. `NOT_FOUND` est renvoyé par
  /// l'ancienne API quand PawaPay ne connaît pas le dépôt (la nouvelle API
  /// renvoie alors `FAILED`).
  bool get isFailed => const {
        'FAILED',
        'NOT_FOUND',
        'REJECTED',
        'EXPIRED',
        'CANCELLED',
        'TIMEOUT',
        'ERROR',
      }.contains(status.toUpperCase());
  bool get isPending =>
      status.toUpperCase() == 'ACCEPTED' ||
      status.toUpperCase() == 'SUBMITTED' ||
      status.toUpperCase() == 'PROCESSING';
}

/// Recharge du portefeuille chauffeur via PawaPay, **par l'intermédiaire de
/// l'API Moovi**. Le jeton PawaPay est stocké dans le `.env` de l'API et
/// n'est plus embarqué dans l'application ; c'est l'API qui crédite le solde
/// (webhook ou vérification de statut), jamais l'application.
class PawaPayService {
  PawaPayService._();
  static final PawaPayService instance = PawaPayService._();

  /// Environnement PawaPay configuré côté API : production | sandbox | simulation.
  String environment = 'production';

  bool get isProduction => environment == 'production';
  bool get isSimulation => environment == 'simulation';

  /// Pays / opérateurs acceptés par l'API (sous-ensemble de [kPawaPayCountries]).
  List<PawaPayCountry> countries = kPawaPayCountries;

  /// Charge l'environnement PawaPay et la liste des opérateurs acceptés par
  /// le serveur, pour ne proposer que des combinaisons valides.
  ///
  /// [ridePayment] : liste du règlement d'une course par le passager
  /// (`GET /api/payments/mobile-money/countries`, ouverte à tout utilisateur
  /// connecté) ; sinon liste des recharges chauffeur (`GET /api/wallet/countries`,
  /// réservée aux chauffeurs).
  Future<void> loadConfiguration({bool ridePayment = false}) async {
    try {
      final data = await ApiClient.instance.request(
          'GET',
          ridePayment
              ? '/api/payments/mobile-money/countries'
              : '/api/wallet/countries');
      environment = data['environment']?.toString() ?? environment;
      final allowed = <String, Set<String>>{};
      for (final c in (data['countries'] as List? ?? const [])) {
        if (c is! Map) continue;
        allowed[c['code'].toString()] = {
          for (final op in (c['operators'] as List? ?? const []))
            if (op is Map) op['code'].toString(),
        };
      }
      if (allowed.isEmpty) return;
      final filtered = <PawaPayCountry>[];
      for (final country in kPawaPayCountries) {
        final codes = allowed[country.code];
        if (codes == null) continue;
        final ops = country.operators.where((o) => codes.contains(o.code)).toList();
        if (ops.isEmpty) continue;
        filtered.add(country.withOperators(ops));
      }
      if (filtered.isNotEmpty) countries = filtered;
    } catch (_) {}
  }

  /// Pays PawaPay d'un code ISO alpha-3 (ex. TGO, COG, SEN), null si
  /// PawaPay ne le prend pas en charge (ex. MAR).
  static PawaPayCountry? countryFor(String? countryCode) {
    final code = countryForCode(countryCode)?.iso3 ?? countryCode?.toUpperCase();
    for (final c in PawaPayService.instance.countries) {
      if (c.code == code) return c;
    }
    return null;
  }

  /// Trouve un pays par son code (ex: TGO, COG, SEN), sinon le pays Moovi
  /// par défaut.
  static PawaPayCountry findCountry(String countryCode) {
    final list = PawaPayService.instance.countries;
    return countryFor(countryCode) ??
        list.firstWhere((c) => c.code == kDefaultCountry.iso3,
            orElse: () => list.first);
  }

  /// Détecte le pays à partir d'un numéro de téléphone international
  static PawaPayCountry detectCountryFromPhone(String phone) {
    final cleaned = phone.replaceAll(RegExp(r'[\s\-\(\)]'), '');
    for (final country in PawaPayService.instance.countries) {
      if (cleaned.startsWith(country.dialCode) ||
          cleaned.startsWith(country.dialCode.replaceAll('+', ''))) {
        return country;
      }
    }
    return findCountry(kDefaultCountry.iso3);
  }

  /// Nom du pays à partir de son code ISO (ex. TGO -> Togo).
  static String countryName(String? countryCode) {
    final moovi = countryForCode(countryCode);
    if (moovi != null) return moovi.name;
    final code = (countryCode ?? '').toUpperCase();
    for (final c in kPawaPayCountries) {
      if (c.code == code) return c.name;
    }
    return code;
  }

  /// Chiffres du numéro local, sans indicatif du pays.
  static String localDigits(String phone, PawaPayCountry country) {
    var digits = phone.replaceAll(RegExp(r'\D'), '');
    final dial = country.dialCode.replaceAll('+', '');
    if (digits.startsWith('00$dial')) digits = digits.substring(dial.length + 2);
    if (digits.length > dial.length + 6 && digits.startsWith(dial)) {
      digits = digits.substring(dial.length);
    }
    return digits;
  }

  /// Opérateur probable d'après le préfixe du numéro (préfixes de
  /// [kPawaPayCountries]) ; null si aucun ne correspond.
  ///
  /// HEURISTIQUE (portabilité, nouvelles tranches) : à utiliser seulement
  /// pour présélectionner un opérateur tant que l'utilisateur n'en a pas
  /// choisi un. Le préfixe le plus long l'emporte (« 077 » avant « 07 »), et
  /// le 0 initial est facultatif (« 077… » comme « 77… »).
  static PawaPayOperator? detectOperator(PawaPayCountry country, String phone) {
    final digits = localDigits(phone, country);
    if (digits.length < 2) return null;
    final national = digits.replaceFirst(RegExp(r'^0+'), '');
    PawaPayOperator? best;
    var bestLength = 0;
    for (final op in country.operators) {
      for (final p in op.prefixes) {
        final core = p.replaceFirst(RegExp(r'^0+'), '');
        if (core.isEmpty || core.length <= bestLength) continue;
        if (national.startsWith(core)) {
          best = op;
          bestLength = core.length;
        }
      }
    }
    return best;
  }

  /// Retourne un numéro de test Sandbox officiel PawaPay pour simuler un succès
  static String getSandboxTestNumber(String countryCode) {
    switch (countryCode.toUpperCase()) {
      case 'TGO':
        return '90345678';
      case 'GAB':
        return '74345678';
      case 'CMR':
        return '653456789';
      case 'CIV':
        return '0503456789';
      case 'BEN':
        return '51345789';
      case 'SEN':
        return '773456789';
      default:
        return '90345678';
    }
  }

  /// Initie une recharge (`POST /api/wallet/recharge`).
  Future<PawaPayDepositResult> initiateDeposit({
    required int amount,
    required String phoneNumber,
    required PawaPayCountry country,
    required PawaPayOperator operator,
    String description = 'Recharge Moovi',
  }) async {
    try {
      final data = await ApiClient.instance.request('POST', '/api/wallet/recharge', body: {
        'amount': amount,
        'country': country.code,
        'operatorCode': operator.code,
        'phoneNumber': phoneNumber,
      });
      return PawaPayDepositResult(
        success: true,
        depositId: data['depositId']?.toString() ?? '',
        status: data['gatewayStatus']?.toString() ?? 'SUBMITTED',
        isSimulated: data['simulated'] == true,
      );
    } on ApiException catch (e) {
      final details = e.details;
      final pendingId = details?['depositId']?.toString();
      // Passerelle muette (502) : la demande a pu partir. La recharge reste
      // « pending » côté API et sera créditée si le chauffeur la valide.
      if (pendingId != null &&
          pendingId.isNotEmpty &&
          details?['status']?.toString().toUpperCase() == 'PENDING') {
        return PawaPayDepositResult(
          success: true,
          depositId: pendingId,
          status: 'SUBMITTED',
          errorMessage: e.message,
        );
      }
      return PawaPayDepositResult(
        success: false,
        depositId: pendingId ?? '',
        status: 'FAILED',
        errorMessage: errorMessage(e),
        rejectionReason: e.code == 'PAYMENT_REJECTED' ? e.message : null,
        errorCode: e.code,
        errorDetails: details,
      );
    } catch (e) {
      return PawaPayDepositResult(
        success: false,
        depositId: '',
        status: 'FAILED',
        errorMessage: errorMessage(e),
      );
    }
  }

  /// Vérifie l'état d'un dépôt (`GET /api/wallet/recharge/{id}/status`).
  Future<PawaPayDepositResult> checkDepositStatus(String depositId) async {
    try {
      final data = await ApiClient.instance
          .request('GET', '/api/wallet/recharge/$depositId/status');
      final tx = data['transaction'];
      final txFailed = tx is Map && tx['status'] == 'failed';
      var status = data['status']?.toString() ?? 'SUBMITTED';
      // Transaction marquée « failed » par l'API : échec définitif, quel que
      // soit le statut brut renvoyé par la passerelle.
      if (txFailed && status.toUpperCase() != 'COMPLETED') status = 'FAILED';
      final upper = status.toUpperCase();
      final reason = data['reason']?.toString() ??
          (tx is Map ? tx['failureReason']?.toString() : null);
      return PawaPayDepositResult(
        success: upper == 'COMPLETED',
        depositId: depositId,
        status: status,
        isSimulated: data['simulated'] == true,
        walletBalance: asNum(data['walletBalance'])?.toDouble(),
        amount:
            asNum(data['amount']) ?? (tx is Map ? asNum(tx['amount']) : null),
        rejectionReason: txFailed || upper == 'FAILED' || upper == 'NOT_FOUND'
            ? ((reason ?? '').isNotEmpty
                ? reason
                : "Paiement refusé, annulé ou introuvable chez l'opérateur.")
            : null,
      );
    } catch (e) {
      // Erreur passagère : on continue de sonder.
      return PawaPayDepositResult(
        success: false,
        depositId: depositId,
        status: 'PROCESSING',
        errorMessage: errorMessage(e),
      );
    }
  }

  /// Sonde (polling) le statut d'une transaction jusqu'à validation finale
  Stream<PawaPayDepositResult> pollDepositStatus({
    required String depositId,
    bool isSimulated = false,
    Duration interval = const Duration(seconds: 4),
    int maxAttempts = 30,
  }) async* {
    var attempts = 0;
    while (attempts < maxAttempts) {
      attempts++;
      final result = await checkDepositStatus(depositId);
      yield result;
      if (result.isCompleted || result.isFailed) return;
      await Future.delayed(interval);
    }
    yield PawaPayDepositResult(
      success: false,
      depositId: depositId,
      status: 'TIMEOUT',
      errorMessage: 'Délai d\'attente de validation USSD dépassé.',
    );
  }
}
