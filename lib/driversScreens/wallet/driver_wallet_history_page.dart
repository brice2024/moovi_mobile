// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import 'moovi_format.dart';
import 'wallet_widgets.dart';

/// « Voir tout » du wallet : revenus du jour / de la semaine / du mois
/// (`GET /api/drivers/me/rides` → `statistics`) et liste complète des
/// opérations du portefeuille (`GET /api/wallet`, paginée).
class DriverWalletHistoryPage extends StatefulWidget {
  const DriverWalletHistoryPage({super.key});

  @override
  State<DriverWalletHistoryPage> createState() =>
      _DriverWalletHistoryPageState();
}

class _DriverWalletHistoryPageState extends State<DriverWalletHistoryPage> {
  static const _perPage = 30;

  final List<WalletTx> _txs = [];
  Map<String, dynamic>? _stats;
  int _page = 0;
  int _pages = 1;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _txs.clear();
      _page = 0;
      _pages = 1;
      _error = null;
    });
    DriverService.instance.getMyDriverRides(perPage: 1).then((data) {
      final stats = data['statistics'];
      if (mounted && stats is Map) {
        setState(() => _stats = Map<String, dynamic>.from(stats));
      }
    }, onError: (_) {});
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _page >= _pages) return;
    setState(() => _loading = true);
    try {
      final data = await DriverService.instance
          .getWallet(perPage: _perPage, page: _page + 1);
      final items = (data['transactions'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => WalletTx(Map<String, dynamic>.from(e)));
      final pagination = data['pagination'];
      if (!mounted) return;
      setState(() {
        _page++;
        _pages =
            (pagination is Map ? asNum(pagination['pages']) : null)?.toInt() ??
                _page;
        _txs.addAll(items);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MooviGradient.start,
      body: MooviGradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              const MooviHeader(title: 'Historique'),
              Expanded(
                child: RefreshIndicator(
                  color: MooviGradient.end,
                  onRefresh: _reload,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    children: [
                      if (_stats != null) ...[
                        _StatsRow(stats: _stats!),
                        const SizedBox(height: 18),
                      ],
                      if (_txs.isEmpty && _loading)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(
                            child:
                                CircularProgressIndicator(color: Colors.white),
                          ),
                        )
                      else if (_txs.isEmpty && _error != null)
                        WalletEmptyCard(
                          icon: Icons.cloud_off_rounded,
                          title: "Impossible de charger l'historique",
                          text: errorMessage(_error!),
                        )
                      else if (_txs.isEmpty)
                        const WalletEmptyCard(
                          title: 'Aucune opération pour le moment',
                          text:
                              'Vos courses et recharges Mobile Money apparaîtront ici.',
                        )
                      else ...[
                        ...buildWalletCards(_txs,
                            includePayouts: true, spacing: 12),
                        if (_page < _pages)
                          Center(
                            child: _loading
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: CircularProgressIndicator(
                                        color: Colors.white),
                                  )
                                : TextButton.icon(
                                    onPressed: _loadMore,
                                    style: TextButton.styleFrom(
                                        foregroundColor: Colors.white),
                                    icon: const Icon(Icons.expand_more_rounded),
                                    label: Text(_error != null
                                        ? 'Réessayer'
                                        : 'Charger plus'),
                                  ),
                          ),
                      ],
                    ],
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

/// Revenus nets du jour, de la semaine et du mois (courses payées).
class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.stats});
  final Map<String, dynamic> stats;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, String key) {
      final s = stats[key];
      final m = s is Map ? s : const {};
      final net = asNum(m['netRevenue']) ?? 0;
      final count = asNum(m['ridesCount'])?.toInt() ?? 0;
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: MooviGradient.card,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: kWalletInk.withValues(alpha: 0.75),
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatFcfa(net),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: MooviGradient.brownCard,
                  ),
                ),
              ),
              Text(
                '$count course${count > 1 ? 's' : ''}',
                style: TextStyle(
                    fontSize: 11, color: kWalletInk.withValues(alpha: 0.7)),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        cell("AUJOURD'HUI", 'today'),
        const SizedBox(width: 10),
        cell('SEMAINE', 'thisWeek'),
        const SizedBox(width: 10),
        cell('MOIS', 'thisMonth'),
      ],
    );
  }
}
