// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../functions.dart' show kMooviCommissionRate;
import '../../services/api_client.dart';
import '../../services/pawapay_service.dart';
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../test/driver_theme.dart';
import 'moovi_format.dart';

// Taux par défaut (5 %) défini une seule fois dans functions.dart.
export '../../functions.dart' show kMooviCommissionRate;

/// Portefeuille du chauffeur (`GET /api/wallet`).
class WalletInfo {
  WalletInfo(Map<String, dynamic> d)
      : raw = d,
        balance = asNum(d['walletBalance']) ?? 0,
        blocked = d['isWalletBlocked'] == true,
        minBalance = (asNum(d['walletMinBalance']) ?? 0).round(),
        lowBalanceAlert = asNum(d['lowBalanceAlert']),
        rechargeMin = (_limit(d, 'min') ?? 500).round(),
        rechargeMax = (_limit(d, 'max') ?? 500000).round(),
        rechargeFee = asNum(d['rechargeFee']) ?? 0,
        totalRecharged = _total(d, 'totalRecharged'),
        totalCommissions = _total(d, 'totalCommissions'),
        bonusThreshold = _bonus(d, 'threshold'),
        bonusAmount = _bonus(d, 'amount'),
        monthRides = _bonus(d, 'monthRides'),
        todayRides = _bonus(d, 'todayRides'),
        bonusRemaining = _bonus(d, 'remaining'),
        mobileMoneyPhone = _mm(d, 'phoneNumber'),
        mobileMoneyOperator = _mm(d, 'operatorCode'),
        mobileMoneyEnabledRaw = d['mobileMoneyEnabled'] is bool
            ? d['mobileMoneyEnabled'] as bool
            : null,
        driverId = d['driverId']?.toString() ?? '',
        driverCode = _str(d['driverCode']),
        countryCode = _str(d['country']),
        currency = _str(d['currency']),
        serviceActiveRaw =
            d['serviceActive'] is bool ? d['serviceActive'] as bool : null,
        freePeriod = FreePeriod(d['freePeriod']),
        transactions = (d['transactions'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => WalletTx(Map<String, dynamic>.from(e)))
            .toList(),
        pages = (d['pagination'] is Map
                    ? asNum((d['pagination'] as Map)['pages'])
                    : null)
                ?.toInt() ??
            1;

  final Map<String, dynamic> raw;
  final num balance;
  final bool blocked;

  /// Seuil de blocage : solde ≤ seuil = plus de nouvelles courses (0 par défaut).
  final int minBalance;

  /// Seuil d'alerte « solde faible » (`lowBalanceAlert`), null si absent.
  final num? lowBalanceAlert;
  final int rechargeMin;
  final int rechargeMax;
  final num rechargeFee;

  /// Totaux de la période demandée (`month`) : recharges et commissions.
  final num? totalRecharged;
  final num? totalCommissions;

  /// Prime journalière : seuil de courses dans la journée, montant, courses
  /// du mois, courses du jour, courses restantes avant la prime.
  final int? bonusThreshold;
  final int? bonusAmount;
  final int? monthRides;
  final int? todayRides;
  final int? bonusRemaining;

  /// Numéro Mobile Money enregistré (`mobileMoney`).
  final String? mobileMoneyPhone;
  final String? mobileMoneyOperator;
  final bool? mobileMoneyEnabledRaw;
  final String driverId;
  final String? driverCode;
  final String? countryCode;
  final String? currency;
  final bool? serviceActiveRaw;

  /// Période gratuite (« mois gratuit ») annoncée par l'API.
  final FreePeriod freePeriod;
  final List<WalletTx> transactions;
  final int pages;

  static num? _limit(Map<String, dynamic> d, String key) {
    final limits = d['rechargeLimits'];
    return limits is Map ? asNum(limits[key]) : null;
  }

  static int? _bonus(Map<String, dynamic> d, String key) {
    final bonus = d['bonus'];
    return bonus is Map ? asNum(bonus[key])?.round() : null;
  }

  static num? _total(Map<String, dynamic> d, String key) {
    final totals = d['totals'];
    return asNum(d[key]) ?? (totals is Map ? asNum(totals[key]) : null);
  }

  static String? _mm(Map<String, dynamic> d, String key) {
    final mm = d['mobileMoney'];
    final v = mm is Map ? mm[key]?.toString().trim() : null;
    return (v == null || v.isEmpty) ? null : v;
  }

  static String? _str(dynamic v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  /// Bloqué : plus de nouvelles courses (solde ≤ seuil de blocage). Pendant
  /// la période gratuite, le solde ne bloque pas : seul l'avis de l'API
  /// (`isWalletBlocked`) compte.
  bool get isBlocked =>
      blocked || (!freePeriod.active && balance <= minBalance);

  /// Solde faible : strictement sous le seuil d'alerte (même règle que la
  /// notification `wallet_low` de l'API), sans être bloqué, et jamais
  /// pendant la période gratuite (aucune recharge nécessaire).
  bool get isLow =>
      !isBlocked &&
      !freePeriod.active &&
      lowBalanceAlert != null &&
      balance < lowBalanceAlert!;

  /// Service actif (prêt pour les courses) : valeur de l'API, sinon
  /// portefeuille non bloqué.
  bool get serviceActive => serviceActiveRaw ?? !isBlocked;

  /// Recharge / liaison Mobile Money possible dans le pays (faux au Maroc).
  bool get mobileMoneyEnabled =>
      mobileMoneyEnabledRaw ?? country?.mobileMoney ?? true;

  /// Pays du chauffeur : champ `country` du wallet, sinon pays du numéro.
  MooviCountry? get country =>
      countryForCode(countryCode) ??
      countryForPhone(AppSession.instance.currentUser?.phoneNumber);

  String get countryName =>
      country?.name ?? PawaPayService.countryName(countryCode);

  /// Monnaie du wallet : champ `currency`, sinon monnaie du pays.
  String? get currencyCode => currency ?? country?.currency;

  String money(num amount, {bool withSign = false}) =>
      formatMoney(amount, currency: currencyCode, withSign: withSign);

  String get currencyText => currencyLabel(currencyCode);

  /// Identifiant chauffeur affiché (« TG-1A2B ») : `driverCode` de l'API.
  String get displayCode {
    if (driverCode != null) return driverCode!;
    final id = driverId.replaceAll('-', '').toUpperCase();
    final tail = id.length > 4 ? id.substring(id.length - 4) : id;
    final prefix = country?.iso2;
    return prefix == null ? tail : '$prefix-$tail';
  }

  /// Taux de commission à afficher (taux de l'API). Pendant la période
  /// gratuite, c'est le taux appliqué à partir de [FreePeriod.endsOn].
  double get commissionRate => walletCommissionRate(raw, transactions);

  /// Solde qui bloquera le chauffeur à la fin de la période gratuite.
  bool get blockedAfterFreePeriod => freePeriod.active && balance <= minBalance;
}

/// Période gratuite des chauffeurs (`freePeriod` de `GET /api/wallet`) :
/// aucune commission et aucun blocage pour solde vide jusqu'au
/// [lastFreeDay] inclus (minuit, heure locale du pays).
class FreePeriod {
  FreePeriod(Object? json)
      : active = json is Map && json['active'] == true,
        endsOn = _day(json is Map ? json['endsOn'] : null),
        lastFreeDay = _day(json is Map ? json['lastFreeDay'] : null),
        daysLeft = (json is Map ? asNum(json['daysLeft'])?.toInt() : null) ?? 0,
        noticeDays =
            (json is Map ? asNum(json['noticeDays'])?.toInt() : null) ?? 6;

  /// Période en cours.
  final bool active;

  /// Premier jour payant, null sans période gratuite.
  final DateTime? endsOn;

  /// Dernier jour gratuit.
  final DateTime? lastFreeDay;

  /// Jours gratuits restants, aujourd'hui compris (1 = dernier jour).
  final int daysLeft;

  /// Préavis de fin (jours) : la fin approche quand [daysLeft] ≤ ce nombre.
  final int noticeDays;

  /// Fin proche : les chauffeurs sont prévenus (push de l'API, bandeau).
  bool get endingSoon => active && daysLeft <= noticeDays;

  /// Date seule « 2027-02-01 », lue sans fuseau (jour du pays).
  static DateTime? _day(Object? value) {
    if (value is! String) return null;
    final day = DateTime.tryParse(value);
    return day == null ? null : DateTime(day.year, day.month, day.day);
  }
}

/// Transaction du portefeuille chauffeur (`GET /api/wallet` → `transactions`).
///
/// Types : `deposit` (recharge, +), `commission` (−, une par course),
/// `ride_payout` (+, course réglée par Mobile Money), `ride_bonus` (+, prime
/// de courses), `promo_subsidy` (+), `adjustment` (±), `signup_bonus` (+). Le
/// sens d'une opération se lit toujours sur le signe de [amount].
class WalletTx {
  WalletTx(Map<String, dynamic> d)
      : id = d['id']?.toString() ?? '',
        type = d['type']?.toString() ?? '',
        amount = asNum(d['amount']) ?? 0,
        currency = d['currency']?.toString(),
        ridePrice = asNum(d['ridePrice']),
        rideId = d['rideId']?.toString(),
        ridePaymentMethod = d['ridePaymentMethod']?.toString(),
        rate = asNum(d['commissionRate'])?.toDouble(),
        operatorName = d['operatorName']?.toString(),
        operatorCode = d['operatorCode']?.toString(),
        phoneNumber = d['phoneNumber']?.toString(),
        description = d['description']?.toString(),
        status = d['status']?.toString() ?? 'completed',
        failureReason = d['failureReason']?.toString(),
        date = asDate(d['createdAt']);

  final String id;
  final String type;
  final num amount;
  final String? currency;
  final num? ridePrice;
  final String? rideId;

  /// Mode de règlement de la course liée : cash | mobile_money | …
  final String? ridePaymentMethod;
  final double? rate;
  final String? operatorName;
  final String? operatorCode;
  final String? phoneNumber;
  final String? description;
  final String status;
  final String? failureReason;
  final DateTime? date;

  bool get isCommission => type == 'commission';
  bool get isDeposit => type == 'deposit';
  bool get isRidePayout => type == 'ride_payout';
  bool get isBonus => type == 'ride_bonus' || type == 'signup_bonus';
  bool get isPending => status == 'pending';
  bool get isFailed => status == 'failed';

  /// Crédit (+) ou débit (−), d'après le signe du montant.
  bool get isCredit => amount >= 0;

  /// Commission prélevée (valeur positive).
  num get commission => amount.abs();

  String money(num value, {bool withSign = false}) =>
      formatMoney(value, currency: currency, withSign: withSign);

  /// « #A1B2 » : fin de l'identifiant de la course.
  String get rideRef {
    final raw = (rideId ?? id).replaceAll('-', '');
    final short = raw.length > 4 ? raw.substring(raw.length - 4) : raw;
    return '#${short.toUpperCase()}';
  }

  String get rideLabel => 'Course $rideRef';

  /// Opérateur sans le pays ni les parenthèses (« Orange Money »).
  String get operatorLabel {
    final name =
        (operatorName ?? '').replaceAll(RegExp(r'\s*\(.*\)$'), '').trim();
    return name.isEmpty ? 'Mobile Money' : name;
  }

  double get effectiveRate => rate ?? kMooviCommissionRate;
}

/// Taux de commission à afficher : taux renvoyé par l'API au niveau du
/// portefeuille, sinon celui de la commission la plus récente, sinon 5 %.
double walletCommissionRate(Map<String, dynamic> wallet, List<WalletTx> txs) {
  final top = asNum(wallet['commissionRate'])?.toDouble();
  if (top != null && top > 0) return top;
  for (final tx in txs) {
    if (tx.isCommission && tx.rate != null && tx.rate! > 0) return tx.rate!;
  }
  return kMooviCommissionRate;
}

// -----------------------------------------------------------------------------
// Lignes d'historique (maquettes 110 / 111)
// -----------------------------------------------------------------------------

/// Filtre de l'historique (paramètre `type` de `GET /api/wallet`).
enum WalletFilter {
  all('all', 'Tout'),
  deposit('deposit', 'Recharges'),
  ride('ride', 'Courses'),
  commission('commission', 'Commissions'),
  bonus('bonus', 'Bonus');

  const WalletFilter(this.api, this.label);
  final String api;
  final String label;
}

/// Ligne affichée : une transaction peut en produire deux (une commission
/// donne la ligne « Course terminée » payée hors wallet + la ligne
/// « Commission »).
class WalletEntry {
  const WalletEntry({
    required this.tx,
    required this.title,
    required this.detail,
    required this.amount,
    required this.caption,
    required this.icon,
    this.amountColor = MooviColors2.ink,
    this.incoming = true,
    this.strike = false,
  });

  final WalletTx tx;
  final String title;
  final String detail;
  final String amount;
  final String caption;
  final IconData icon;
  final Color amountColor;
  final bool incoming;
  final bool strike;

  DateTime? get date => tx.date;
}

String _depositStatus(WalletTx tx) => tx.isFailed
    ? 'Échouée'
    : tx.isPending
        ? 'En attente'
        : 'Réussie';

/// Construit les lignes de l'historique pour le [filter] choisi.
List<WalletEntry> walletEntries(List<WalletTx> txs,
    {WalletFilter filter = WalletFilter.all}) {
  bool show(WalletFilter f) => filter == WalletFilter.all || filter == f;
  final payoutRides = {
    for (final t in txs)
      if (t.isRidePayout && t.rideId != null) t.rideId!,
  };
  final out = <WalletEntry>[];
  for (final tx in txs) {
    switch (tx.type) {
      case 'commission':
        final paidInApp = (tx.rideId != null &&
                payoutRides.contains(tx.rideId)) ||
            (tx.ridePaymentMethod != null && tx.ridePaymentMethod != 'cash');
        if (show(WalletFilter.ride) && tx.ridePrice != null && !paidInApp) {
          out.add(WalletEntry(
            tx: tx,
            title: 'Course ${tx.rideRef}',
            detail: 'Course terminée',
            amount: tx.money(tx.ridePrice!, withSign: true),
            amountColor: MooviColors2.action,
            caption: 'Payée en espèces — Hors wallet',
            icon: Icons.local_taxi_rounded,
          ));
        }
        if (show(WalletFilter.commission)) {
          // Course terminée pendant le mois gratuit : commission à 0, rien
          // prélevé (la ligne garde la trace de la course payée en espèces).
          final free = tx.amount == 0;
          out.add(WalletEntry(
            tx: tx,
            title: 'Commission Moovi',
            detail: free
                ? 'Mois gratuit • Course ${tx.rideRef}'
                : 'Taux ${formatRate(tx.effectiveRate)} • Course ${tx.rideRef}',
            amount: tx.money(free ? 0 : -tx.commission),
            amountColor: free ? MooviColors2.success : MooviColors2.brown,
            caption: free ? 'Offerte' : 'Prélevé',
            incoming: false,
            icon: Icons.percent_rounded,
          ));
        }
      case 'ride_payout':
        if (show(WalletFilter.ride)) {
          out.add(WalletEntry(
            tx: tx,
            title: 'Course ${tx.rideRef}',
            detail: 'Payée par Mobile Money',
            amount: tx.money(tx.amount, withSign: true),
            amountColor: MooviColors2.action,
            caption: 'Créditée sur le wallet',
            icon: Icons.local_taxi_rounded,
          ));
        }
      case 'deposit':
        if (show(WalletFilter.deposit)) {
          out.add(WalletEntry(
            tx: tx,
            title: 'Recharge Wallet',
            detail: '${tx.operatorLabel} • ${_depositStatus(tx)}',
            amount: tx.money(tx.amount, withSign: true),
            amountColor: tx.isFailed || tx.isPending
                ? MooviColors2.textGrey
                : MooviColors2.ink,
            strike: tx.isFailed,
            caption: tx.isFailed
                ? 'Non abouti'
                : tx.isPending
                    ? 'En attente'
                    : 'Alimentation',
            icon: Icons.account_balance_wallet_outlined,
          ));
        }
      case 'ride_bonus':
      case 'signup_bonus':
        if (show(WalletFilter.bonus)) {
          out.add(WalletEntry(
            tx: tx,
            title: 'Bonus',
            detail: (tx.description?.isNotEmpty ?? false)
                ? tx.description!
                : (tx.type == 'signup_bonus'
                    ? 'Bonus de bienvenue'
                    : 'Bonus de course'),
            amount: tx.money(tx.amount, withSign: true),
            amountColor: MooviColors2.action,
            caption: 'Récompense',
            icon: Icons.workspace_premium_outlined,
          ));
        }
      case 'promo_subsidy':
        if (show(WalletFilter.ride)) {
          out.add(WalletEntry(
            tx: tx,
            title: 'Subvention Moovi',
            detail: (tx.description?.isNotEmpty ?? false)
                ? tx.description!
                : 'Réduction promo remboursée',
            amount: tx.money(tx.amount, withSign: true),
            amountColor: MooviColors2.action,
            caption: 'Remboursement',
            icon: Icons.card_giftcard_rounded,
          ));
        }
      default:
        if (filter == WalletFilter.all) {
          out.add(WalletEntry(
            tx: tx,
            title: tx.type == 'adjustment' ? 'Ajustement Moovi' : 'Opération',
            detail: (tx.description?.isNotEmpty ?? false)
                ? tx.description!
                : 'Correction du solde',
            amount: tx.money(tx.amount, withSign: true),
            amountColor: tx.isCredit ? MooviColors2.ink : MooviColors2.brown,
            incoming: tx.isCredit,
            caption: tx.isCredit ? 'Crédité' : 'Débité',
            icon: Icons.tune_rounded,
          ));
        }
    }
  }
  return out;
}

/// Ligne compacte d'une opération (maquettes 110 et 111).
class WalletEntryTile extends StatelessWidget {
  const WalletEntryTile(
      {super.key, required this.entry, this.dateInDetail = false});

  final WalletEntry entry;

  /// true (maquette 111) : « Aujourd'hui, 11:24 • Airtel Money » sous le titre.
  final bool dateInDetail;

  @override
  Widget build(BuildContext context) {
    final date = entry.date;
    final detail = dateInDetail
        ? '${formatRelativeDate(date, upper: false)} • ${entry.detail}'
        : entry.detail;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF0F1F3)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0D000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: MooviColors2.chipGrey,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(entry.icon, color: MooviColors2.action, size: 23),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: MooviText.family,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: MooviColors2.action,
                  ),
                ),
              ),
              if (!dateInDetail && date != null) ...[
                const SizedBox(width: 6),
                MonoLabel('• ${formatTime(date)}',
                    size: 10, color: MooviColors2.textGrey),
              ],
            ]),
            const SizedBox(height: 2),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: dateInDetail
                  ? MooviText.mono(fontSize: 10.5, color: MooviColors2.textGrey)
                  : const TextStyle(
                      fontFamily: MooviText.family,
                      fontSize: 13,
                      color: MooviColors2.ink,
                    ),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 130),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                entry.amount,
                style: TextStyle(
                  fontFamily: MooviText.family,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: entry.amountColor,
                  decoration: entry.strike ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                entry.incoming
                    ? Icons.south_west_rounded
                    : Icons.north_east_rounded,
                size: 11,
                color: MooviColors2.orange,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: MonoLabel(entry.caption,
                    size: 8.5,
                    weight: FontWeight.w700,
                    color: MooviColors2.ink,
                    maxLines: 2,
                    textAlign: TextAlign.end),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Encart vide (aucune opération).
class WalletEmptyCard extends StatelessWidget {
  const WalletEmptyCard({
    super.key,
    required this.title,
    required this.text,
    this.icon = Icons.receipt_long_rounded,
    this.onRetry,
  });

  final String title;
  final String text;
  final IconData icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return WhiteCard(
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
      child: Column(children: [
        Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
              color: MooviColors2.peach, shape: BoxShape.circle),
          child: Icon(icon, size: 28, color: MooviColors2.orange),
        ),
        const SizedBox(height: 12),
        Text(title,
            textAlign: TextAlign.center,
            style: MooviText.body
                .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(text, textAlign: TextAlign.center, style: MooviText.muted),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(foregroundColor: MooviColors2.orange),
            child: const Text('Réessayer',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ]),
    );
  }
}

/// En-tête des pages wallet : action à gauche (retour ou reçu), titre en
/// police mono, avatar orange à droite.
class WalletTopBar extends StatelessWidget {
  const WalletTopBar({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
  });

  final String title;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: SizedBox(
        height: 48,
        child: Row(children: [
          SizedBox(
              width: 48,
              child: Align(alignment: Alignment.centerLeft, child: leading)),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: MooviText.mono(
                fontSize: 17,
                fontWeight: FontWeight.w500,
                color: MooviColors2.ink,
                letterSpacing: 0.2,
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Align(
              alignment: Alignment.centerRight,
              child: trailing ?? const DriverAvatarButton(size: 40),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Icône « reçu » de l'en-tête (ouvre l'historique).
class WalletReceiptButton extends StatelessWidget {
  const WalletReceiptButton({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Historique',
        onPressed: onTap,
        icon: const Icon(Icons.receipt_long_outlined,
            color: MooviColors2.ink, size: 26),
      );
}

/// Bandeau d'alerte du solde (maquettes 102 et 111) : rouge avec
/// « Recharger » quand le chauffeur est bloqué (solde ≤ seuil de blocage),
/// orange quand le solde passe sous le seuil d'alerte de l'API.
class WalletAlertBanner extends StatelessWidget {
  const WalletAlertBanner({
    super.key,
    required this.wallet,
    required this.onRecharge,
    this.onTap,
    this.rechargeLabel = 'Recharger',
  });

  final WalletInfo wallet;
  final VoidCallback onRecharge;
  final VoidCallback? onTap;
  final String rechargeLabel;

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    if (!w.isBlocked && !w.isLow) return const SizedBox.shrink();
    final blocked = w.isBlocked;
    final color = blocked ? MooviColors2.danger : MooviColors2.orange;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: blocked ? MooviColors2.danger : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: blocked ? null : Border.all(color: color, width: 1.2),
          boxShadow: MooviShape.softShadow,
        ),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: blocked
                  ? Colors.white.withValues(alpha: 0.2)
                  : MooviColors2.peach,
              shape: BoxShape.circle,
            ),
            child: Icon(
              blocked ? Icons.block_rounded : Icons.warning_amber_rounded,
              size: 20,
              color: blocked ? Colors.white : color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel(
                blocked
                    ? 'COMPTE BLOQUÉ • ${w.money(w.balance)}'
                    : 'SOLDE FAIBLE • ${w.money(w.balance)}',
                size: 10,
                weight: FontWeight.w700,
                color: blocked ? Colors.white : color,
              ),
              const SizedBox(height: 2),
              Text(
                blocked
                    ? 'Solde épuisé : rechargez pour recevoir de nouvelles courses.'
                    : 'Solde faible — rechargez pour continuer à recevoir des courses.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  color: blocked ? Colors.white : MooviColors2.ink,
                ),
              ),
            ]),
          ),
          TextButton(
            onPressed: onRecharge,
            style: TextButton.styleFrom(
              foregroundColor: blocked ? MooviColors2.danger : color,
              backgroundColor: blocked ? Colors.white : Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(rechargeLabel,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    );
  }
}

/// Bandeau « Mois gratuit » (période gratuite de l'API) : jours restants,
/// dernier jour sans commission et taux appliqué ensuite. Quand la fin
/// approche et que le solde bloquerait le chauffeur, invite à recharger.
class FreePeriodBanner extends StatelessWidget {
  const FreePeriodBanner({
    super.key,
    required this.wallet,
    this.onRecharge,
    this.onTap,
    this.rechargeLabel = 'Recharger',
  });

  final WalletInfo wallet;
  final VoidCallback? onRecharge;
  final VoidCallback? onTap;
  final String rechargeLabel;

  /// « MOIS GRATUIT • PLUS QUE 12 JOURS », « MOIS GRATUIT • DERNIER JOUR ».
  static String title(FreePeriod period) => period.daysLeft <= 1
      ? 'MOIS GRATUIT • DERNIER JOUR'
      : 'MOIS GRATUIT • PLUS QUE ${period.daysLeft} JOURS';

  /// Ce qui est gratuit et jusqu'à quand, ce qui change ensuite et, si le
  /// solde bloquerait le chauffeur à la fin, l'invitation à recharger.
  static String message(WalletInfo w) {
    final period = w.freePeriod;
    final last = period.lastFreeDay;
    final first = period.endsOn;
    final text =
        StringBuffer('Aucune commission et aucune recharge nécessaire');
    text.write(
        last == null ? '.' : " jusqu'au ${formatDayMonth(last)} inclus.");
    if (first != null) {
      text.write(' À partir du ${formatDayMonth(first)}, Moovi prend '
          '${formatRate(w.commissionRate)} par course, payée depuis votre '
          'wallet.');
    }
    if (period.endingSoon && w.blockedAfterFreePeriod) {
      text.write(first == null
          ? ' Rechargez votre wallet pour continuer à recevoir des courses.'
          : ' Rechargez avant le ${formatDayMonth(first)} pour continuer à '
              'recevoir des courses.');
    }
    return text.toString();
  }

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    final period = w.freePeriod;
    if (!period.active) return const SizedBox.shrink();
    final recharge =
        onRecharge != null && period.endingSoon && w.blockedAfterFreePeriod;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(14, 12, recharge ? 8 : 14, 12),
        decoration: BoxDecoration(
          color: MooviColors2.peach,
          borderRadius: BorderRadius.circular(18),
          border: period.endingSoon
              ? Border.all(color: MooviColors2.orange, width: 1.2)
              : null,
        ),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
                color: Colors.white, shape: BoxShape.circle),
            child: const Icon(Icons.card_giftcard_rounded,
                size: 20, color: MooviColors2.orange),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel(title(period),
                  size: 10,
                  weight: FontWeight.w700,
                  color: MooviColors2.orange),
              const SizedBox(height: 2),
              Text(
                message(w),
                style: const TextStyle(
                    fontSize: 12.5, height: 1.3, color: MooviColors2.ink),
              ),
            ]),
          ),
          if (recharge)
            TextButton(
              onPressed: onRecharge,
              style: TextButton.styleFrom(
                foregroundColor: MooviColors2.orange,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Text(rechargeLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
    );
  }
}
