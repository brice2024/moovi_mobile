// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/moovi_refresh.dart';
import '../test/driver_theme.dart';
import 'moovi_format.dart';
import 'recharge_wallet_page.dart';
import 'wallet_widgets.dart';

/// Historique du wallet (maquette 110) : solde, mois, filtres (`type`,
/// `month` de `GET /api/wallet`) et opérations groupées par jour.
class DriverWalletHistoryPage extends StatefulWidget {
  const DriverWalletHistoryPage({super.key, this.wallet});

  /// Dernier état connu du wallet (affiché pendant le chargement).
  final WalletInfo? wallet;

  @override
  State<DriverWalletHistoryPage> createState() =>
      _DriverWalletHistoryPageState();
}

class _DriverWalletHistoryPageState extends State<DriverWalletHistoryPage> {
  static const _perPage = 30;

  final _scroll = ScrollController();
  final List<WalletTx> _txs = [];
  WalletInfo? _info;
  WalletFilter _filter = WalletFilter.all;
  DateTime? _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _page = 0;
  int _pages = 1;
  int _generation = 0;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _info = widget.wallet;
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 300) _loadMore();
    });
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _generation++;
    setState(() {
      _txs.clear();
      _page = 0;
      _pages = 1;
      _error = null;
      _loading = false;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _page >= _pages) return;
    final generation = _generation;
    setState(() => _loading = true);
    try {
      final data = await DriverService.instance.getWallet(
        perPage: _perPage,
        page: _page + 1,
        type: _filter.api,
        month: _month == null ? null : apiMonth(_month!),
      );
      if (!mounted || generation != _generation) return;
      final info = WalletInfo(data);
      setState(() {
        _info = info;
        _page++;
        _pages = info.pages;
        _txs.addAll(info.transactions);
        _error = null;
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _setFilter(WalletFilter f) {
    if (f == _filter) return;
    setState(() => _filter = f);
    _reload();
  }

  void _setMonth(DateTime? month) {
    setState(() => _month = month);
    _reload();
  }

  Future<void> _recharge() async {
    final ok = await openRechargeWallet(context, wallet: _info);
    if (ok == true && mounted) await _reload();
  }

  /// Lignes du filtre, limitées au mois choisi (au cas où l'API ignorerait
  /// le paramètre `month`).
  List<WalletEntry> get _entries {
    final month = _month;
    final txs = month == null
        ? _txs
        : _txs
            .where((t) =>
                t.date == null ||
                (t.date!.year == month.year && t.date!.month == month.month))
            .toList();
    return walletEntries(txs, filter: _filter);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          const WalletTopBar(title: 'Historique', leading: RoundBackButton()),
          Expanded(
            child: Stack(children: [
              MooviRefresh(
                onRefresh: _reload,
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 96),
                  children: [
                    _balanceCard(),
                    const SizedBox(height: 16),
                    _filters(),
                    const SizedBox(height: 14),
                    ..._list(),
                  ],
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: bottom + 16,
                child: Center(
                  child: SizedBox(
                    width: 260,
                    child: OrangeButton(
                      label: 'Retour au Wallet',
                      height: 52,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _balanceCard() {
    final info = _info;
    final active = info?.serviceActive ?? true;
    final now = DateTime.now();
    final months = [
      for (var i = 0; i < 12; i++) DateTime(now.year, now.month - i),
    ];

    return WhiteCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
      child: Column(children: [
        Row(children: [
          const MonoLabel('SOLDE\nDISPONIBLE',
              size: 11, weight: FontWeight.w700, color: MooviColors2.action),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.circle,
                  size: 6,
                  color: active ? MooviColors2.action : MooviColors2.danger),
              const SizedBox(width: 5),
              Text(active ? 'Compte\nactif' : 'Compte\nsuspendu',
                  style: const TextStyle(fontSize: 11.5, height: 1.15)),
            ]),
          ),
          const Spacer(),
          PopupMenuButton<DateTime>(
            tooltip: 'Mois',
            color: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            // DateTime(0) = tous les mois (une valeur null vaut annulation).
            onSelected: (m) => _setMonth(m.year == 0 ? null : m),
            itemBuilder: (_) => [
              PopupMenuItem<DateTime>(
                  value: DateTime(0), child: const Text('Tous les mois')),
              for (final m in months)
                PopupMenuItem<DateTime>(value: m, child: Text(formatMonth(m))),
            ],
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
              decoration: BoxDecoration(
                color: MooviColors2.chipGrey,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                MonoLabel(
                  _month == null
                      ? 'Tous les\nmois'
                      : formatMonth(_month!).replaceFirst(' ', '\n'),
                  size: 11,
                  weight: FontWeight.w700,
                  color: MooviColors2.ink,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(width: 6),
                const Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: MooviColors2.action),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(TextSpan(children: [
                TextSpan(
                  text: info == null ? '–' : formatNumber(info.balance),
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: MooviColors2.ink),
                ),
                TextSpan(
                  text: ' ${info?.currencyText ?? ''}',
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w400,
                      color: MooviColors2.action),
                ),
              ])),
            ),
          ),
          const SizedBox(width: 10),
          if (info == null || info.mobileMoneyEnabled)
            Material(
              color: MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _recharge,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.add_circle_outline_rounded,
                        size: 19, color: MooviColors2.action),
                    SizedBox(width: 6),
                    Text('Recharger',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w500)),
                  ]),
                ),
              ),
            ),
        ]),
        if (info != null &&
            (info.totalRecharged != null || info.totalCommissions != null)) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: _TotalTile(
                label: _month == null ? 'Total rechargé' : 'Recharges du mois',
                value: info.money(info.totalRecharged ?? 0),
                icon: Icons.south_west_rounded,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _TotalTile(
                label: _month == null
                    ? 'Total commissions'
                    : 'Commissions du mois',
                value: info.money(info.totalCommissions ?? 0),
                icon: Icons.north_east_rounded,
              ),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _filters() {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: WalletFilter.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final f = WalletFilter.values[i];
          final selected = f == _filter;
          return Material(
            color: selected ? MooviColors2.orange : Colors.white,
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () => _setFilter(f),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                      color:
                          selected ? MooviColors2.orange : MooviColors2.border),
                ),
                child: Text(f.label,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      color: selected ? Colors.white : MooviColors2.ink,
                    )),
              ),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _list() {
    final entries = _entries;
    if (entries.isEmpty) {
      if (_loading) {
        return const [
          Padding(
            padding: EdgeInsets.all(32),
            child: Center(
                child: CircularProgressIndicator(color: MooviColors2.orange)),
          ),
        ];
      }
      if (_error != null) {
        return [
          WalletEmptyCard(
            icon: Icons.cloud_off_rounded,
            title: "Impossible de charger l'historique",
            text: errorMessage(_error!),
            onRetry: _reload,
          ),
        ];
      }
      return const [
        WalletEmptyCard(
          title: 'Aucune opération',
          text: 'Aucune opération pour cette période et ce filtre.',
        ),
      ];
    }

    // Regroupement par jour (les opérations arrivent de la plus récente à la
    // plus ancienne).
    final groups = <DateTime?, List<WalletEntry>>{};
    for (final e in entries) {
      final d = e.date;
      final key = d == null ? null : DateTime(d.year, d.month, d.day);
      groups.putIfAbsent(key, () => []).add(e);
    }
    final out = <Widget>[];
    groups.forEach((day, items) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: Row(children: [
          Expanded(
            child: MonoLabel(day == null ? 'RÉCENT' : formatDayHeader(day),
                size: 11, weight: FontWeight.w700, color: MooviColors2.brown),
          ),
          MonoLabel('${items.length} opération${items.length > 1 ? 's' : ''}',
              size: 11, color: MooviColors2.brown),
        ]),
      ));
      for (final e in items) {
        out
          ..add(WalletEntryTile(entry: e))
          ..add(const SizedBox(height: 10));
      }
    });
    if (_page < _pages || _loading) {
      out.add(Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: _loading
              ? const CircularProgressIndicator(color: MooviColors2.orange)
              : TextButton(
                  onPressed: _loadMore,
                  style: TextButton.styleFrom(
                      foregroundColor: MooviColors2.orange),
                  child: Text(_error != null ? 'Réessayer' : 'Charger plus'),
                ),
        ),
      ));
    }
    return out;
  }
}

/// Total de la période (recharges ou commissions).
class _TotalTile extends StatelessWidget {
  const _TotalTile(
      {required this.label, required this.value, required this.icon});

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 13, color: MooviColors2.orange),
            const SizedBox(width: 4),
            Expanded(
              child: MonoLabel(label.toUpperCase(),
                  size: 9,
                  weight: FontWeight.w700,
                  color: MooviColors2.brown,
                  maxLines: 1),
            ),
          ]),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ]),
      );
}
