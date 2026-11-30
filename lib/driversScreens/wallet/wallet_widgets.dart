// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../../functions.dart' show kMooviCommissionRate;
import '../../services/api_client.dart';
import 'moovi_format.dart';

// Taux par défaut (5 %) défini une seule fois dans functions.dart.
export '../../functions.dart' show kMooviCommissionRate;

const Color kWalletInk = Color(0xFF3A2208);
const Color _red = Color(0xFFC62828);
const Color _green = Color(0xFF1FA45B);

/// Transaction du portefeuille chauffeur (`GET /api/wallet` → `transactions`).
///
/// Types : `deposit` (recharge, +), `commission` (−, une par course),
/// `ride_payout` (+, course réglée par Mobile Money), `promo_subsidy` (+),
/// `adjustment` (±, correction back-office), `signup_bonus` (+). Le sens
/// d'une opération se lit toujours sur le signe de [amount], jamais sur le type.
class WalletTx {
  WalletTx(Map<String, dynamic> d)
      : id = d['id']?.toString() ?? '',
        type = d['type']?.toString() ?? '',
        amount = asNum(d['amount']) ?? 0,
        ridePrice = asNum(d['ridePrice']),
        rideId = d['rideId']?.toString(),
        rate = asNum(d['commissionRate'])?.toDouble(),
        operatorName = d['operatorName']?.toString(),
        description = d['description']?.toString(),
        status = d['status']?.toString() ?? 'completed',
        failureReason = d['failureReason']?.toString(),
        date = asDate(d['createdAt']);

  final String id;
  final String type;
  final num amount;
  final num? ridePrice;
  final String? rideId;
  final double? rate;
  final String? operatorName;
  final String? description;
  final String status;
  final String? failureReason;
  final DateTime? date;

  bool get isCommission => type == 'commission';
  bool get isDeposit => type == 'deposit';
  bool get isRidePayout => type == 'ride_payout';
  bool get isPending => status == 'pending';
  bool get isFailed => status == 'failed';

  /// Crédit (+) ou débit (−), d'après le signe du montant.
  bool get isCredit => amount >= 0;

  /// Commission prélevée (valeur positive).
  num get commission => amount.abs();

  /// Net reçu par le chauffeur = prix de la course − commission.
  num? get net => ridePrice == null ? null : ridePrice! - commission;

  String get rideLabel {
    final raw = rideId ?? id;
    final short = raw.length > 4 ? raw.substring(raw.length - 4) : raw;
    return 'Course #${short.toUpperCase()}';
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

/// Carte « Course #XXXX » de la maquette 20.
class WalletRideCard extends StatelessWidget {
  const WalletRideCard(
      {super.key, required this.tx, this.paidByMobileMoney = false});

  /// Transaction `commission` de la course.
  final WalletTx tx;

  /// La course a été réglée par Mobile Money (prix reversé sur le portefeuille).
  final bool paidByMobileMoney;

  @override
  Widget build(BuildContext context) {
    final net = tx.net;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MooviGradient.cardStrong,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const WalletIconBox(icon: Icons.directions_car_rounded),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx.rideLabel,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: kWalletInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatRelativeDate(tx.date),
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w500,
                        color: kWalletInk.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    net == null ? '–' : formatFcfa(net, withSign: true),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: MooviGradient.brownCard,
                    ),
                  ),
                  const Text(
                    'Net reçu',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: kWalletInk,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: kWalletInk.withValues(alpha: 0.1)),
          const SizedBox(height: 12),
          _Line(
            label: 'Prix de la course',
            value: tx.ridePrice == null
                ? '–'
                : formatFcfa(tx.ridePrice!, withSign: true),
            color: kWalletInk,
          ),
          const SizedBox(height: 6),
          _Line(
            label: 'Commission MOOVI (${formatRate(tx.effectiveRate)})',
            value: formatFcfa(-tx.commission),
            color: _red,
          ),
          if (paidByMobileMoney) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.phone_android_rounded,
                    size: 14, color: MooviGradient.end),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Réglée par Mobile Money : prix reversé sur votre wallet',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: kWalletInk.withValues(alpha: 0.75),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Carte d'une opération du portefeuille hors commission : recharge,
/// reversement de course, subvention promo, ajustement.
class WalletOperationCard extends StatelessWidget {
  const WalletOperationCard({super.key, required this.tx});
  final WalletTx tx;

  (String, IconData) get _titleAndIcon {
    switch (tx.type) {
      case 'deposit':
        return (
          'Recharge ${tx.operatorName ?? 'Mobile Money'}',
          Icons.account_balance_wallet_rounded
        );
      case 'ride_payout':
        return (
          tx.rideId != null
              ? 'Reversement ${tx.rideLabel}'
              : (tx.description ?? 'Reversement de course'),
          Icons.payments_rounded
        );
      case 'promo_subsidy':
        return (
          tx.description ?? 'Subvention Moovi (code promo)',
          Icons.card_giftcard_rounded
        );
      case 'signup_bonus':
        return (
          tx.description?.isNotEmpty == true
              ? tx.description!
              : 'Bonus de bienvenue Moovi',
          Icons.celebration_rounded
        );
      case 'adjustment':
        return (
          tx.description?.isNotEmpty == true
              ? tx.description!
              : 'Ajustement Moovi',
          Icons.tune_rounded
        );
      case 'commission':
        return (tx.description ?? 'Commission Moovi', Icons.percent_rounded);
      default:
        return (tx.description ?? 'Opération', Icons.swap_horiz_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, icon) = _titleAndIcon;
    final credit = tx.isCredit;
    final dateText = formatRelativeDate(tx.date);
    final statusText = tx.isPending
        ? ' · EN ATTENTE'
        : tx.isFailed
            ? ' · ÉCHOUÉ'
            : '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MooviGradient.cardStrong,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          WalletIconBox(icon: icon),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: kWalletInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$dateText$statusText',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1,
                    color:
                        tx.isFailed ? _red : kWalletInk.withValues(alpha: 0.75),
                  ),
                ),
                if (tx.isFailed && (tx.failureReason ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    tx.failureReason!,
                    style: const TextStyle(fontSize: 11.5, color: _red),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatFcfa(tx.amount, withSign: true),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              decoration: tx.isFailed ? TextDecoration.lineThrough : null,
              color: tx.isFailed || tx.isPending
                  ? kWalletInk.withValues(alpha: 0.5)
                  : (credit ? _green : _red),
            ),
          ),
        ],
      ),
    );
  }
}

/// Petit carré crème contenant une icône brune.
class WalletIconBox extends StatelessWidget {
  const WalletIconBox({super.key, required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFFFFD9B8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(icon, color: kWalletInk, size: 22),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(fontSize: 13, color: color)),
        ),
        Text(
          value,
          style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600, color: color),
        ),
      ],
    );
  }
}

/// Encart vide utilisé quand il n'y a encore aucune opération.
class WalletEmptyCard extends StatelessWidget {
  const WalletEmptyCard({
    super.key,
    required this.title,
    required this.text,
    this.icon = Icons.receipt_long_rounded,
  });
  final String title;
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: MooviGradient.cardStrong.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        children: [
          Icon(icon, size: 38, color: MooviGradient.end),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: kWalletInk,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12.5, color: kWalletInk.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }
}

/// Construit la liste d'affichage : une carte « course » par commission
/// (le reversement Mobile Money de la même course y est rattaché), une carte
/// « opération » pour le reste. [includePayouts] affiche aussi les
/// reversements comme opérations distinctes (historique complet).
List<Widget> buildWalletCards(List<WalletTx> txs,
    {bool includePayouts = false, int? limit, double spacing = 14}) {
  final payoutRides = {
    for (final t in txs)
      if (t.isRidePayout && t.rideId != null) t.rideId!,
  };
  final shown = txs.where((t) => includePayouts || !t.isRidePayout).toList();
  final items = limit == null ? shown : shown.take(limit).toList();
  return [
    for (final tx in items) ...[
      tx.isCommission
          ? WalletRideCard(
              tx: tx,
              paidByMobileMoney:
                  tx.rideId != null && payoutRides.contains(tx.rideId),
            )
          : WalletOperationCard(tx: tx),
      SizedBox(height: spacing),
    ],
  ];
}
