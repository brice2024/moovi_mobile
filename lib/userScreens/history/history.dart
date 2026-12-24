// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/driversScreens/wallet/moovi_format.dart';
import 'package:moovi/widgets/moovi_scaffold.dart' show MooviHeader;

import '../../driversScreens/test/driver_theme.dart' show MonoLabel, RouteLine;
import '../../functions.dart' show RideType, confirmSponsoredRide;
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/moovi_refresh.dart';
import '../../widgets/user_bottom_nav_bar.dart';
import '../ride/vehicle_markers.dart' show RideTypeIcon;

/// Onglet « Courses » : courses du passager (`GET /api/users/me/rides`),
/// actualisées en temps réel et par « tirer pour rafraîchir ».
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
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const MooviHeader(title: 'Mes courses', showBack: false),
            Expanded(
              child: MooviRefresh(
                onRefresh: _refresh.call,
                child: StreamBuilder<List<Map<String, dynamic>>>(
                  stream: _rides,
                  builder: (context, snapshot) {
                    if (snapshot.hasError && !snapshot.hasData) {
                      return RefreshableFill(
                        child: _Info(
                          icon: Icons.cloud_off_rounded,
                          title: "Impossible de charger l'historique",
                          text: errorMessage(snapshot.error!),
                          onRetry: () => setState(() => _rides = _open()),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(
                        child: CircularProgressIndicator(color: MooviColors2.action),
                      );
                    }

                    final rides = snapshot.data!;
                    if (rides.isEmpty) {
                      return const RefreshableFill(
                        child: _Info(
                          icon: Icons.history_toggle_off_rounded,
                          title: 'Aucune course effectuée',
                          text: 'Vos prochains trajets apparaîtront ici.',
                        ),
                      );
                    }

                    return ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(20, 4, 20, mooviNavBarInset(context)),
                      itemCount: rides.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, i) =>
                          _RideCard(data: rides[i], onChanged: _refresh.call),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Moovi Free Ride : course sponsorisée terminée que le passager n'a pas
/// encore confirmée (condition du versement au chauffeur par Moovi).
bool _awaitsSponsoredConfirmation(Map<String, dynamic> d) =>
    d['sponsored'] == true &&
    d['sponsoredConfirmed'] != true &&
    d['status']?.toString() == 'completed';

(String, Color) _statusOf(Map<String, dynamic> d) {
  const pending = Color(0xFFE07B00);
  if (_awaitsSponsoredConfirmation(d)) return ('À CONFIRMER', pending);
  if (d['sponsored'] == true && d['status']?.toString() == 'completed') {
    return ('OFFERT PAR MOOVI', MooviColors2.success);
  }
  if (d['isPaid'] == true) {
    final label = switch (d['paymentMethod']?.toString()) {
      'cash' => 'PAYÉ · ESPÈCES',
      'mobile_money' => 'PAYÉ · MOBILE MONEY',
      'moovi_promo' || 'sponsored' => 'OFFERT PAR MOOVI',
      _ => 'PAYÉ',
    };
    return (label, MooviColors2.success);
  }
  return switch (d['status']?.toString()) {
    'searching' => ('RECHERCHE CHAUFFEUR', pending),
    'accepted' => ('ACCEPTÉE', MooviColors2.action),
    'driver_arrived' => ('CHAUFFEUR ARRIVÉ', MooviColors2.action),
    'in_progress' => ('EN COURS', MooviColors2.action),
    'completed' => ('À RÉGLER', pending),
    'cancelled' => ('ANNULÉE', MooviColors2.danger),
    'expired' => ('EXPIRÉE', MooviColors2.textGrey),
    _ => ('EN ATTENTE', pending),
  };
}

class _RideCard extends StatelessWidget {
  const _RideCard({required this.data, required this.onChanged});
  final Map<String, dynamic> data;

  /// Recharge la liste (course sponsorisée confirmée).
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final from = data['departureAddress']?.toString() ?? 'Point de départ';
    final to = data['destinationAddress']?.toString() ?? 'Destination';
    num? positive(dynamic v) {
      final n = asNum(v);
      return n != null && n > 0 ? n : null;
    }

    final price = positive(data['paidAmount']) ??
        positive(data['finalPrice']) ??
        positive(data['agreedPrice']) ??
        asNum(data['price']) ??
        0;
    final (status, statusColor) = _statusOf(data);
    final rawStatus = data['status']?.toString();
    final inactive = rawStatus == 'cancelled' || rawStatus == 'expired';
    final type = RideType.fromApi(data['rideType']);
    final date = formatRelativeDate(asDate(data['createdAt']));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF0F1F3)),
        boxShadow: MooviShape.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: MooviColors2.peach,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: RideTypeIcon(type, color: MooviColors2.action, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatMoney(price, currency: data['currency']?.toString()),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: inactive ? MooviColors2.textGrey : MooviColors2.ink,
                        decoration: inactive ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    // Course Confort : catégorie avant la date.
                    MonoLabel(
                        type == RideType.confort
                            ? '${type.label.toUpperCase()} · $date'
                            : date,
                        size: 10,
                        color: MooviColors2.textGrey),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: MonoLabel(status, size: 9, weight: FontWeight.w700, color: statusColor),
              ),
            ],
          ),
          const SizedBox(height: 14),
          RouteLine(from: from, to: to, addressSize: 14),
          // Course sponsorisée pas encore confirmée (application fermée
          // avant la confirmation) : le passager peut la confirmer ici.
          if (_awaitsSponsoredConfirmation(data) && data['id'] != null) ...[
            const SizedBox(height: 14),
            Text(
              'Confirmez la course pour que Moovi paie votre chauffeur. '
              "Vous n'avez rien à payer.",
              style: MooviText.muted.copyWith(fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            _ConfirmSponsoredButton(
              rideId: data['id'].toString(),
              onConfirmed: onChanged,
            ),
          ],
        ],
      ),
    );
  }
}

/// « Confirmer la course » (Moovi Free Ride) depuis l'historique.
class _ConfirmSponsoredButton extends StatefulWidget {
  const _ConfirmSponsoredButton({required this.rideId, required this.onConfirmed});
  final String rideId;
  final VoidCallback onConfirmed;

  @override
  State<_ConfirmSponsoredButton> createState() => _ConfirmSponsoredButtonState();
}

class _ConfirmSponsoredButtonState extends State<_ConfirmSponsoredButton> {
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await confirmSponsoredRide(widget.rideId);
      messenger.showSnackBar(const SnackBar(
        content: Text("Merci, course confirmée. Vous n'avez rien à payer."),
      ));
      widget.onConfirmed();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorMessage(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: ValueKey('history-confirm-${widget.rideId}'),
        onPressed: _busy ? null : _confirm,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: MooviColors2.action),
              )
            : const Icon(Icons.check_circle_outline_rounded, size: 18),
        label: const Text('Confirmer la course',
            style: TextStyle(fontWeight: FontWeight.w700)),
        style: OutlinedButton.styleFrom(
          foregroundColor: MooviColors2.action,
          side: const BorderSide(color: MooviColors2.action),
          shape: const StadiumBorder(),
        ),
      ),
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
              decoration: const BoxDecoration(
                color: MooviColors2.peach,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 40, color: MooviColors2.action),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: MooviColors2.ink,
              ),
            ),
            if (text != null) ...[
              const SizedBox(height: 6),
              Text(text!, textAlign: TextAlign.center, style: MooviText.muted),
            ],
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: onRetry,
                style: OutlinedButton.styleFrom(
                  foregroundColor: MooviColors2.action,
                  side: const BorderSide(color: MooviColors2.action),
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
