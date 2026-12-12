import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/driversScreens/wallet/driver_wallet_page.dart';
import 'package:moovi/services/driver_service.dart';
import 'package:moovi/services/session.dart';
import 'package:moovi/userScreens/map_page.dart';
import 'package:moovi/userScreens/profil/profile_page.dart';

import '../services/driver_presence.dart';
import '../widgets/driver_availability.dart';
import '../widgets/user_bottom_nav_bar.dart';
import 'history/history.dart';

enum _Tab { home, rides, wallet, profile }

/// Onglets principaux (maquettes 77, 92-94), navigation « mixte » :
/// - client : ACCUEIL, COURSES, PROFIL ;
/// - chauffeur inscrit (`/api/auth/me` ou `GET /api/drivers/me`) :
///   ACCUEIL, COURSES, SOLDE (portefeuille chauffeur), PROFIL.
class Pagesmanager extends StatefulWidget {
  const Pagesmanager({super.key});

  @override
  State<Pagesmanager> createState() => _PagesmanagerState();
}

class _PagesmanagerState extends State<Pagesmanager> {
  /// Ordre des pages dans l'[IndexedStack] (fixe, indépendant des onglets
  /// visibles, pour que chaque page garde son état).
  static const _stackOrder = _Tab.values;

  _Tab _current = _Tab.home;

  /// Onglets déjà ouverts : on ne les construit qu'à la première visite,
  /// puis ils restent en mémoire (la carte et la course en cours gardent
  /// leur état).
  final Set<_Tab> _visited = {_Tab.home};

  /// null = statut chauffeur inconnu (onglets client en attendant).
  bool? _isDriver = AppSession.instance.currentUser?.isDriver;

  StreamSubscription<AppUser?>? _sessionSub;

  List<_Tab> get _tabs => _isDriver == true
      ? const [_Tab.home, _Tab.rides, _Tab.wallet, _Tab.profile]
      : const [_Tab.home, _Tab.rides, _Tab.profile];

  static const _items = {
    _Tab.home: MooviNavItem.home,
    _Tab.rides: MooviNavItem.rides,
    _Tab.wallet: MooviNavItem.wallet,
    _Tab.profile: MooviNavItem.profile,
  };

  @override
  void initState() {
    super.initState();
    // Le profil (`/api/auth/me`) indique si l'utilisateur est chauffeur
    // (mis à jour aussi après une inscription chauffeur).
    _sessionSub = AppSession.instance.changes.listen((user) {
      final isDriver = user?.isDriver;
      if (isDriver != null) _setDriver(isDriver);
    });
    // L'onglet SOLDE dépend du statut chauffeur : on le vérifie dès
    // l'ouverture (le profil en cache peut être ancien).
    _refreshDriverStatus();
  }

  @override
  void dispose() {
    _sessionSub?.cancel();
    super.dispose();
  }

  void _setDriver(bool isDriver) {
    if (!mounted || isDriver == _isDriver) return;
    setState(() {
      _isDriver = isDriver;
      // Plus chauffeur : l'onglet SOLDE disparaît, retour à l'accueil.
      if (!isDriver && _current == _Tab.wallet) _current = _Tab.home;
    });
  }

  Future<void> _refreshDriverStatus() async {
    bool isDriver;
    try {
      isDriver = await DriverService.instance.isDriverRegistered();
    } catch (_) {
      // Hors ligne : on garde la dernière valeur connue.
      isDriver =
          _isDriver ?? AppSession.instance.currentUser?.isDriver ?? false;
    }
    _setDriver(isDriver);
  }

  void _select(_Tab tab) {
    if (tab == _Tab.wallet) _refreshDriverStatus();
    setState(() {
      _current = tab;
      _visited.add(tab);
    });
  }

  Widget _buildTab(_Tab tab) {
    if (!_visited.contains(tab)) return const SizedBox.shrink();
    switch (tab) {
      case _Tab.home:
        return MapPage(onProfileTap: () => _select(_Tab.profile));
      case _Tab.rides:
        return const HistoryPage();
      case _Tab.wallet:
        return _isDriver == true
            ? const DriverWalletPage(embedded: true)
            : const SizedBox.shrink();
      case _Tab.profile:
        return ProfilePage(
          onBack: () => _select(_Tab.home),
          // « Voir détails » du wallet (maquette 94) : bascule sur l'onglet
          // SOLDE au lieu d'ouvrir le wallet en plein écran.
          onOpenWallet: _isDriver == true ? () => _select(_Tab.wallet) : null,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final current = tabs.contains(_current) ? _current : _Tab.home;
    final theme = Theme.of(context);
    return PopScope(
      // Le bouton retour Android ramène d'abord à l'onglet « ACCUEIL ».
      canPop: current == _Tab.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(_Tab.home);
      },
      // La barre d'onglets fait partie du corps : les messages (SnackBar
      // flottants) s'affichent au-dessus d'elle.
      child: Theme(
        data: theme.copyWith(
          snackBarTheme: theme.snackBarTheme.copyWith(
            insetPadding:
                const EdgeInsets.fromLTRB(15, 5, 15, kMooviNavBarHeight + 8),
          ),
        ),
        child: _buildScaffold(tabs, current),
      ),
    );
  }

  Widget _buildScaffold(List<_Tab> tabs, _Tab current) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Column(children: [
        // Chauffeur en ligne depuis la partie passager : bandeau permanent.
        const DriverOnlineBar(),
        Expanded(
          child: ValueListenableBuilder<bool>(
            valueListenable: DriverPresence.instance.online,
            // Le bandeau occupe déjà la marge du haut (barre d'état).
            builder: (context, online, child) => MediaQuery.removePadding(
              context: context,
              removeTop: online,
              child: child!,
            ),
            child: Stack(
              children: [
                IndexedStack(
                  index: _stackOrder.indexOf(current),
                  children: [for (final tab in _stackOrder) _buildTab(tab)],
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: CustomNavbar(
                    items: [for (final tab in tabs) _items[tab]!],
                    selectedIndex: tabs.indexOf(current),
                    onItemSelected: (i) => _select(tabs[i]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}
