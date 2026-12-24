// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../services/realtime_service.dart' show LiveRefresh;
import '../../theme/moovi_tokens.dart';
import '../../widgets/account_pages.dart';
import '../../widgets/moovi_refresh.dart';
import '../../widgets/user_bottom_nav_bar.dart';
import '../test/driver_theme.dart';
import 'driver_wallet_history_page.dart';
import 'mobile_money_sheet.dart';
import 'moovi_format.dart';
import 'recharge_wallet_page.dart';
import 'wallet_widgets.dart';

/// « Mon Wallet » du chauffeur (maquette 111), onglet « Solde » ou page
/// poussée depuis l'espace chauffeur. Source : `GET /api/wallet`, rechargé en
/// temps réel (`wallet:updated`, `ride:paid`) et par « tirer pour rafraîchir ».
class DriverWalletPage extends StatefulWidget {
  const DriverWalletPage({super.key, this.embedded = false});

  /// true quand la page est affichée dans l'onglet « Solde » (barre du bas).
  final bool embedded;

  @override
  State<DriverWalletPage> createState() => _DriverWalletPageState();
}

class _DriverWalletPageState extends State<DriverWalletPage> {
  final _refresh = LiveRefresh();
  late Stream<Map<String, dynamic>> _wallet = _open();
  WalletInfo? _last;

  Stream<Map<String, dynamic>> _open() =>
      DriverService.instance.streamDriverWallet(refresh: _refresh, perPage: 5);

  void _openHistory() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DriverWalletHistoryPage(wallet: _last)));

  Future<void> _recharge() async {
    final ok = await openRechargeWallet(context, wallet: _last);
    if (ok == true && mounted) await _refresh();
  }

  void _openSupport() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const SupportPage()));

  double get _bottomInset => widget.embedded
      ? mooviNavBarInset(context) - 6
      : MediaQuery.of(context).padding.bottom + 16;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          WalletTopBar(
            title: 'Mon Wallet',
            leading: widget.embedded
                ? WalletReceiptButton(onTap: _openHistory)
                : const RoundBackButton(),
          ),
          Expanded(
            child: StreamBuilder<Map<String, dynamic>>(
              stream: _wallet,
              builder: (context, snap) {
                if (snap.hasError && !snap.hasData) {
                  return MooviRefresh(
                    onRefresh: _refresh.call,
                    child: RefreshableFill(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: WalletEmptyCard(
                            icon: Icons.cloud_off_rounded,
                            title: 'Impossible de charger le wallet',
                            text: errorMessage(snap.error!),
                            onRetry: () => setState(() => _wallet = _open()),
                          ),
                        ),
                      ),
                    ),
                  );
                }
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(
                          color: MooviColors2.orange));
                }
                final wallet = WalletInfo(snap.data!);
                _last = wallet;
                return Stack(children: [
                  MooviRefresh(
                    onRefresh: _refresh.call,
                    child: _content(wallet),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: _bottomInset,
                    child: _bottomAction(wallet),
                  ),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }

  Widget _bottomAction(WalletInfo wallet) {
    if (!rechargeAvailable(wallet)) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: MooviColors2.peach,
          borderRadius: BorderRadius.circular(16),
          boxShadow: MooviShape.softShadow,
        ),
        child: Row(children: [
          const Icon(Icons.support_agent_rounded, color: MooviColors2.orange),
          const SizedBox(width: 10),
          Expanded(
            child: Text(rechargeUnavailableText(wallet),
                style: const TextStyle(fontSize: 12.5, height: 1.35)),
          ),
          TextButton(
            onPressed: _openSupport,
            style: TextButton.styleFrom(foregroundColor: MooviColors2.orange),
            child: const Text('Assistance',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      );
    }
    return Center(
      child: SizedBox(
        width: 260,
        child: OrangeButton(
            label: 'Recharger le solde', height: 52, onPressed: _recharge),
      ),
    );
  }

  /// Légende de la commission : prélèvement à chaque course ou, pendant le
  /// mois gratuit, taux appliqué à partir du premier jour payant.
  static String _commissionCaption(WalletInfo w) {
    final first = w.freePeriod.endsOn;
    if (!w.freePeriod.active) {
      return 'Prélevée automatiquement sur chaque course terminée';
    }
    return first == null
        ? 'Mois gratuit : aucune commission pour le moment'
        : 'Mois gratuit, puis ${formatRate(w.commissionRate)} à partir du '
            '${formatDayMonth(first)}';
  }

  Widget _content(WalletInfo w) {
    final entries = walletEntries(w.transactions).take(5).toList();
    final active = w.serviceActive;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, 0, 20, _bottomInset + 84),
      children: [
        // Service actif / suspendu + pays
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: active ? MooviColors2.chipGrey : MooviColors2.dangerSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: active ? MooviColors2.action : MooviColors2.danger,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MonoLabel(
                active
                    ? 'Service actif • Prêt pour les courses'
                    : w.isBlocked
                        ? 'Service suspendu • Solde insuffisant'
                        : 'Service suspendu • Dossier non validé',
                size: 11.5,
                weight: FontWeight.w600,
                color: MooviColors2.ink,
              ),
            ),
            const SizedBox(width: 8),
            MonoLabel(w.countryName,
                size: 11.5,
                weight: FontWeight.w700,
                color: MooviColors2.action),
          ]),
        ),
        // Mois gratuit : jours restants, taux appliqué ensuite.
        if (w.freePeriod.active) ...[
          const SizedBox(height: 12),
          FreePeriodBanner(
            wallet: w,
            rechargeLabel: rechargeAvailable(w) ? 'Recharger' : 'Assistance',
            onRecharge: rechargeAvailable(w) ? _recharge : _openSupport,
          ),
        ],
        if (w.isBlocked || w.isLow) ...[
          const SizedBox(height: 12),
          WalletAlertBanner(
            wallet: w,
            rechargeLabel: rechargeAvailable(w) ? 'Recharger' : 'Assistance',
            onRecharge: rechargeAvailable(w) ? _recharge : _openSupport,
          ),
        ],
        const SizedBox(height: 14),
        Row(children: [
          const _GreyChip(children: [
            Icon(Icons.account_balance_wallet_outlined,
                size: 18, color: MooviColors2.orange),
            SizedBox(width: 8),
            MonoLabel('SOLDE DISPONIBLE',
                size: 11, color: MooviColors2.ink),
          ]),
          const Spacer(),
          _GreyChip(children: [
            Icon(Icons.circle,
                size: 7,
                color: active ? MooviColors2.orange : MooviColors2.danger),
            const SizedBox(width: 6),
            Text(active ? 'Compte actif' : 'Compte suspendu',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ]),
        ]),
        const SizedBox(height: 14),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(TextSpan(children: [
            TextSpan(
              text: formatNumber(w.balance),
              style: const TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w700,
                color: MooviColors2.ink,
                letterSpacing: -0.5,
              ),
            ),
            TextSpan(
              text: ' ${w.currencyText}',
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w500,
                color: MooviColors2.action,
              ),
            ),
          ])),
        ),
        const SizedBox(height: 4),
        Row(children: [
          const Expanded(
            child: Text('Compte chauffeur MOOvi',
                style: TextStyle(fontSize: 16, color: MooviColors2.textGrey)),
          ),
          MonoLabel('•  ID: #${w.displayCode}',
              size: 12, color: MooviColors2.ink),
        ]),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: MooviColors2.chipGrey,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            const Icon(Icons.verified_user_outlined,
                size: 20, color: MooviColors2.orange),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Seuil de blocage', style: TextStyle(fontSize: 15)),
            ),
            Text(w.money(w.minBalance),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(height: 6),
        Text(
          w.freePeriod.active
              ? 'Mois gratuit : rien n\'est prélevé et un solde vide ne bloque pas. '
                  'Ensuite, les commissions (${formatRate(w.commissionRate)} du prix final) '
                  'seront prélevées sur ce solde à la fin de chaque course ; à '
                  '${w.money(w.minBalance)} ou moins, vous ne recevrez plus de nouvelles courses.'
              : 'Les commissions (${formatRate(w.commissionRate)} du prix final) sont '
                  'prélevées sur ce solde à la fin de chaque course. À ${w.money(w.minBalance)} '
                  'ou moins, vous ne recevez plus de nouvelles courses.',
          style: const TextStyle(
              fontSize: 12, height: 1.35, color: MooviColors2.textGrey),
        ),
        if (w.mobileMoneyEnabled) ...[
          const SizedBox(height: 12),
          MobileMoneyRow(
            phoneNumber: w.mobileMoneyPhone,
            operatorCode: w.mobileMoneyOperator,
            countryCode: w.countryCode ?? w.country?.iso3,
            onSaved: () => _refresh(),
          ),
        ],
        const SizedBox(height: 22),
        const Row(children: [
          Expanded(
            child: MonoLabel('ACTIVITÉ & AVANTAGES',
                size: 11.5, weight: FontWeight.w700, color: MooviColors2.ink),
          ),
          _OrangePill(label: 'Mois en cours'),
        ]),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: _ActivityCard(
                icon: Icons.local_taxi_rounded,
                pill: 'Ce mois',
                value: w.monthRides,
                label: 'Courses effectuées',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActivityCard(
                icon: Icons.confirmation_number_outlined,
                pill: "Aujourd'hui",
                value: w.bonusRemaining,
                label: "Courses bonus restantes (aujourd'hui)",
                caption: w.bonusAmount != null
                    ? 'Prime de ${w.money(w.bonusAmount!)} toutes les '
                        '${w.bonusThreshold ?? 10} courses dans la journée'
                        '${w.todayRides != null ? ' • ${w.todayRides} aujourd\'hui' : ''}'
                    : null,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 18),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Commission par course',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(_commissionCaption(w),
                  style: const TextStyle(fontSize: 12, color: MooviColors2.textGrey)),
            ]),
          ),
          // Mois gratuit : 0 % aujourd'hui, le taux suivant est en légende.
          Text(w.freePeriod.active ? formatRate(0) : formatRate(w.commissionRate),
              style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: MooviColors2.action)),
        ]),
        const SizedBox(height: 22),
        Row(children: [
          const Expanded(
            child: MonoLabel('DERNIÈRES TRANSACTIONS',
                size: 11.5, weight: FontWeight.w700, color: MooviColors2.ink),
          ),
          _OrangePill(label: 'Voir tout', onTap: _openHistory),
        ]),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          const WalletEmptyCard(
            title: 'Aucune opération pour le moment',
            text: 'Vos recharges, commissions et bonus apparaîtront ici.',
          )
        else
          for (final e in entries) ...[
            WalletEntryTile(entry: e, dateInDetail: true),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

class _GreyChip extends StatelessWidget {
  const _GreyChip({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
}

class _OrangePill extends StatelessWidget {
  const _OrangePill({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: MooviColors2.orange,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: MonoLabel(label,
                size: 11, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
      );
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.icon,
    required this.pill,
    required this.value,
    required this.label,
    this.caption,
  });

  final IconData icon;
  final String pill;
  final int? value;
  final String label;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    return WhiteCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: MooviColors2.pill,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: Colors.white, size: 19),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: MooviColors2.pill,
              borderRadius: BorderRadius.circular(20),
            ),
            child: MonoLabel(pill,
                size: 10, weight: FontWeight.w700, color: Colors.white),
          ),
        ]),
        const SizedBox(height: 10),
        Text(value?.toString() ?? '–',
            style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                color: MooviColors2.action)),
        Text(label, style: const TextStyle(fontSize: 14, height: 1.25)),
        if (caption != null) ...[
          const SizedBox(height: 6),
          Text(caption!,
              style: const TextStyle(
                  fontSize: 11.5, color: MooviColors2.textGrey)),
        ],
      ]),
    );
  }
}
