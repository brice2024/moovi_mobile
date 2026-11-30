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
const _red = Color(0xFFC62828);

/// Onglet « HISTORIQUE » : courses du passager (`GET /api/users/me/rides`),
/// actualisées en temps réel.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _refresh = LiveRefresh();
  late Stream<List<Map<String, dynamic>>> _rides = _open();

  Stream<List<Map<String, dynamic>>> _open() => liveApi(
        _load,
        refresh: _refresh,
        events: const {
          'ride:status_changed',
          'ride:paid',
          'ride:cancelled',
          'ride:expired',
          'ride:accepted',
        },
        fallback: const Duration(seconds: 20),
        safety: const Duration(seconds: 60),
      );

  Future<List<Map<String, dynamic>>> _load() async {
    final data = await ApiClient.instance
        .request('GET', '/api/users/me/rides', query: {'perPage': 50});
    return (data['rides'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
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
              const MooviHeader(
                  title: 'Historique des courses', showBack: false),
              Expanded(
                child: MooviRefresh(
                  onRefresh: _refresh.call,
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _rides,
                    builder: (context, snapshot) {
                      if (snapshot.hasError && !snapshot.hasData) {
                        return RefreshableFill(
                          child: _Info(
                            icon: Icons.error_outline_rounded,
                            title: "Impossible de charger l'historique",
                            text: errorMessage(snapshot.error!),
                            onRetry: () => setState(() => _rides = _open()),
                          ),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        );
                      }

                      final rides = snapshot.data!;
                      if (rides.isEmpty) {
                        return const RefreshableFill(
                          child: _Info(
                            icon: Icons.history_toggle_off_rounded,
                            title: 'Aucune course effectuée',
                            text:
                                'Vos prochains trajets au Gabon apparaîtront ici.',
                          ),
                        );
                      }

                      return ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                            20, 4, 20, mooviNavBarInset(context)),
                        itemCount: rides.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, i) => _RideCard(data: rides[i]),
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

(String, Color) _statusOf(Map<String, dynamic> d) {
  if (d['isPaid'] == true) {
    final label = switch (d['paymentMethod']?.toString()) {
      'cash' => 'PAYÉ · ESPÈCES',
      'mobile_money' => 'PAYÉ · MOBILE MONEY',
      'moovi_promo' => 'OFFERT PAR MOOVI',
      _ => 'PAYÉ',
    };
    return (label, _green);
  }
  return switch (d['status']?.toString()) {
    'searching' => ('RECHERCHE CHAUFFEUR', MooviGradient.end),
    'accepted' => ('ACCEPTÉE', MooviGradient.end),
    'driver_arrived' => ('CHAUFFEUR ARRIVÉ', MooviGradient.end),
    'in_progress' => ('EN COURS', MooviGradient.end),
    'completed' => ('À RÉGLER', MooviGradient.end),
    'cancelled' => ('ANNULÉE', _red),
    'expired' => ('EXPIRÉE', const Color(0xFF8A7A6A)),
    _ => ('EN ATTENTE', MooviGradient.end),
  };
}

class _RideCard extends StatelessWidget {
  const _RideCard({required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final from = data['departureAddress']?.toString() ?? 'Point de départ';
    final to = data['destinationAddress']?.toString() ?? 'Destination';
    final price = asNum(data['paidAmount']) ??
        asNum(data['finalPrice']) ??
        asNum(data['agreedPrice']) ??
        asNum(data['price']) ??
        0;
    final (status, statusColor) = _statusOf(data);
    final rawStatus = data['status']?.toString();
    final inactive = rawStatus == 'cancelled' || rawStatus == 'expired';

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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatFcfa(price),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: inactive
                            ? kMooviInk.withValues(alpha: 0.45)
                            : MooviGradient.brownCard,
                      ),
                    ),
                    Text(
                      formatRelativeDate(asDate(data['createdAt'])),
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w600,
                        color: kMooviInk.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _Place(icon: Icons.radio_button_checked_rounded, text: from),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Container(
                width: 1.5,
                height: 10,
                color: kMooviInk.withValues(alpha: 0.25)),
          ),
          _Place(icon: Icons.location_on_rounded, text: to),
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

class _Info extends StatelessWidget {
  const _Info({
    required this.icon,
    required this.title,
    this.text,
    this.onRetry,
  });
  final IconData icon;
  final String title;
  final String? text;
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
            if (text != null) ...[
              const SizedBox(height: 6),
              Text(
                text!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ],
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
