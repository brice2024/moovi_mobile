// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/driversScreens/wallet/moovi_format.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../widgets/moovi_refresh.dart';
import '../../widgets/user_bottom_nav_bar.dart';
import '../settings/settings_widgets.dart';

const _green = Color(0xFF1FA45B);

/// Onglet « WALLET » côté client : courses payées
/// (`GET /api/users/me/rides?status=completed`, filtrées sur `isPaid`).
class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  final _refresh = LiveRefresh();
  late Stream<List<Map<String, dynamic>>> _payments = _open();

  Stream<List<Map<String, dynamic>>> _open() => liveApi(
        _load,
        refresh: _refresh,
        events: const {'ride:paid'},
        fallback: const Duration(seconds: 30),
        safety: const Duration(seconds: 120),
      );

  Future<List<Map<String, dynamic>>> _load() async {
    final data = await ApiClient.instance.request('GET', '/api/users/me/rides',
        query: {'perPage': 50, 'status': 'completed'});
    final rides = (data['rides'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((r) => r['isPaid'] == true)
        .toList();
    rides.sort((a, b) => _dateOf(b).compareTo(_dateOf(a)));
    return rides;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MooviGradient.start,
      body: MooviGradientBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const MooviHeader(title: 'Mes paiements', showBack: false),
              Expanded(
                child: MooviRefresh(
                  onRefresh: _refresh.call,
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _payments,
                    builder: (context, snap) {
                      if (snap.hasError && !snap.hasData) {
                        return RefreshableFill(
                          child: _Empty(
                            icon: Icons.error_outline_rounded,
                            title: 'Impossible de charger vos paiements',
                            text: errorMessage(snap.error!),
                            onRetry: () => setState(() => _payments = _open()),
                          ),
                        );
                      }
                      if (!snap.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        );
                      }
                      final rides = snap.data!;
                      if (rides.isEmpty) {
                        return const RefreshableFill(
                          child: _Empty(
                            icon: Icons.receipt_long_rounded,
                            title: 'Aucun paiement pour le moment',
                            text:
                                'Les courses que vous avez réglées apparaîtront ici.',
                          ),
                        );
                      }

                      final total =
                          rides.fold<num>(0, (acc, r) => acc + _amountOf(r));

                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                            20, 4, 20, mooviNavBarInset(context)),
                        children: [
                          _TotalCard(total: total, count: rides.length),
                          const SizedBox(height: 22),
                          const Text(
                            'Historique',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 12),
                          for (final r in rides) ...[
                            _PaymentCard(data: r),
                            const SizedBox(height: 12),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

DateTime _dateOf(Map<String, dynamic> d) =>
    asDate(d['paidAt']) ??
    asDate(d['completedAt']) ??
    asDate(d['createdAt']) ??
    DateTime.fromMillisecondsSinceEpoch(0);

num _amountOf(Map<String, dynamic> d) =>
    asNum(d['paidAmount']) ??
    asNum(d['finalPrice']) ??
    asNum(d['agreedPrice']) ??
    asNum(d['price']) ??
    0;

(String, IconData) _methodOf(Map<String, dynamic> d) {
  final method = d['paymentMethod']?.toString();
  final provider = d['paymentProvider']?.toString().toUpperCase() ?? '';
  if (method == 'cash') return ('Espèces', Icons.payments_rounded);
  if (method == 'moovi_promo') {
    return ('Offert par Moovi', Icons.card_giftcard_rounded);
  }
  final label = provider.contains('AIRTEL')
      ? 'Airtel Money'
      : provider.contains('MOOV')
          ? 'Moov Money'
          : 'Mobile Money';
  return (label, Icons.phone_android_rounded);
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.total, required this.count});
  final num total;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MooviGradient.brownCard,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total dépensé',
                    style: TextStyle(fontSize: 13, color: Color(0xD9FFFFFF))),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatFcfa(total),
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$count course${count > 1 ? 's' : ''} payée${count > 1 ? 's' : ''}',
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xD9FFFFFF)),
                ),
              ],
            ),
          ),
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.account_balance_wallet_rounded,
                color: Colors.white, size: 26),
          ),
        ],
      ),
    );
  }
}

class _PaymentCard extends StatelessWidget {
  const _PaymentCard({required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final from = data['departureAddress']?.toString() ?? 'Point de départ';
    final to = data['destinationAddress']?.toString() ?? 'Destination';
    final (method, methodIcon) = _methodOf(data);
    final date = _dateOf(data);
    final hasDate = date.millisecondsSinceEpoch > 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MooviGradient.cardStrong,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIconBox(
                icon: data['rideType'] == 'moto'
                    ? Icons.two_wheeler_rounded
                    : Icons.directions_car_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  formatRelativeDate(hasDate ? date : null),
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w600,
                    color: kMooviInk.withValues(alpha: 0.7),
                  ),
                ),
              ),
              Text(
                formatFcfa(_amountOf(data)),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: MooviGradient.brownCard,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _Place(icon: Icons.radio_button_checked_rounded, text: from),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Container(
                width: 1.5,
                height: 10,
                color: kMooviInk.withValues(alpha: 0.25)),
          ),
          _Place(icon: Icons.location_on_rounded, text: to),
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF0E0D0)),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(methodIcon, size: 16, color: MooviGradient.end),
              const SizedBox(width: 6),
              Text(
                method,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: kMooviInk,
                ),
              ),
              const Spacer(),
              const Icon(Icons.check_circle_rounded, size: 15, color: _green),
              const SizedBox(width: 4),
              const Text(
                'PAYÉ',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _green,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Place extends StatelessWidget {
  const _Place({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: MooviGradient.end),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: kMooviInk,
            ),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.text,
    this.onRetry,
  });
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(32, 0, 32, mooviNavBarInset(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 40, color: Colors.white),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: onRetry,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Réessayer'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
