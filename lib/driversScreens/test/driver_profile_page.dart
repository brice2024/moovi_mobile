// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../functions.dart' show RideType;
import '../../services/api_client.dart';
import '../../services/auth.dart';
import '../../services/driver_service.dart';
import '../../services/messaging_service.dart';
import '../../theme/moovi_tokens.dart';
import '../../userScreens/settings/security_page.dart'
    show kLogoutDuringRideText;
import '../../widgets/account_pages.dart';
import '../../widgets/notifications_page.dart';
import '../wallet/driver_wallet_page.dart';
import 'driver_theme.dart';
import 'offers_page.dart';

/// Profil de l'espace chauffeur (maquette 106).
///
/// Ouvert depuis l'accueil chauffeur, il reçoit l'état « en ligne » et
/// l'action de bascule de [OffersPage]. Sans [onToggleOnline] :
/// - [online] fourni (course en cours) : l'interrupteur est figé ;
/// - [online] absent (hors espace chauffeur) : l'interrupteur ouvre l'espace
///   chauffeur, qui passe en ligne.
///
/// [duringActiveRide] : ouvert depuis une course en cours. La déconnexion
/// est alors désactivée (elle fermerait la course côté application alors
/// qu'elle resterait en cours côté serveur).
class DriverProfilePage extends StatefulWidget {
  const DriverProfilePage({
    super.key,
    this.online,
    this.busy,
    this.onToggleOnline,
    this.duringActiveRide = false,
  });

  final ValueNotifier<bool>? online;
  final ValueNotifier<bool>? busy;
  final Future<void> Function()? onToggleOnline;
  final bool duringActiveRide;

  @override
  State<DriverProfilePage> createState() => _DriverProfilePageState();
}

class _DriverProfilePageState extends State<DriverProfilePage> {
  late Future<Map<String, dynamic>?> _driver = DriverService.instance.getMyDriver();

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Future<void> _toggle() async {
    final toggle = widget.onToggleOnline;
    if (toggle != null) {
      await toggle();
      return;
    }
    if (widget.online != null) {
      showDriverSnack(context,
          'Course en cours : vous repasserez en ligne automatiquement à la fin.');
      return;
    }
    // Hors espace chauffeur : l'accueil chauffeur passe en ligne à l'ouverture.
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const OffersPage()));
    if (mounted) setState(() => _driver = DriverService.instance.getMyDriver());
  }

  Future<void> _logout() async {
    if (widget.duringActiveRide) {
      showDriverSnack(context, kLogoutDuringRideText);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Déconnexion'),
        content: const Text('Voulez-vous vraiment vous déconnecter ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Déconnexion', style: TextStyle(color: MooviColors2.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // On quitte l'espace chauffeur (passage hors ligne) avant de fermer la
    // session ; l'AuthWrapper affiche ensuite l'écran de connexion.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await AuthService.instance.logout();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>?>(
          future: _driver,
          builder: (context, snap) {
            final d = snap.data ?? DriverService.instance.cachedDriver;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: RoundOrangeButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Retour',
                    onTap: () => Navigator.maybePop(context),
                  ),
                ),
                _header(d),
                const SizedBox(height: 26),
                _ProfileTile(
                  icon: Icons.settings_outlined,
                  label: 'Paramètres',
                  onTap: () => _push(
                      SettingsPage(duringActiveRide: widget.duringActiveRide)),
                ),
                _ProfileTile(
                  icon: Icons.directions_car_outlined,
                  label: 'Informations du véhicule',
                  onTap: () => _push(const VehicleInfoPage()),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: MessagingService.instance.unreadCount,
                  builder: (context, unread, _) => _ProfileTile(
                    icon: Icons.notifications_none_rounded,
                    label: 'Notifications',
                    badge: unread,
                    onTap: () => _push(const NotificationsPage()),
                  ),
                ),
                _ProfileTile(
                  icon: Icons.account_balance_wallet_outlined,
                  label: 'Mon Wallet',
                  onTap: () => _push(const DriverWalletPage()),
                ),
                _ProfileTile(
                  icon: Icons.help_outline_rounded,
                  label: 'Assistance',
                  onTap: () => _push(const SupportPage()),
                ),
                const SizedBox(height: 22),
                _logoutTile(),
              ],
            );
          },
        ),
      ),
    );
  }

  /// « Déconnexion » ; grisée avec une explication pendant une course.
  Widget _logoutTile() {
    final locked = widget.duringActiveRide;
    final color = locked ? MooviColors2.textGrey : const Color(0xFFB3261E);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: _logout,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: MooviShape.softShadow,
            color: Colors.white,
          ),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                  color: locked ? MooviColors2.chipGrey : const Color(0xFFFFF1EE),
                  shape: BoxShape.circle),
              child: Icon(locked ? Icons.lock_outline_rounded : Icons.logout_rounded,
                  color: color, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Déconnexion',
                      style: TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w500, color: color)),
                  if (locked) ...[
                    const SizedBox(height: 2),
                    const Text(kLogoutDuringRideText,
                        style: TextStyle(fontSize: 12.5, color: MooviColors2.textGrey)),
                  ],
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header(Map<String, dynamic>? driver) {
    final d = driver ?? const <String, dynamic>{};
    final name = (d['driverName'] ?? '').toString().trim();
    final vehicle = d['vehicle'] is Map ? d['vehicle'] as Map : const {};
    final model = [vehicle['brand'], vehicle['model']]
        .where((e) => e != null && e.toString().trim().isNotEmpty)
        .join(' ');
    final vehicleLabel =
        model.isNotEmpty ? model : (d['vehicleLabel'] ?? '').toString().trim();
    final plate = (vehicle['plate'] ?? d['plate'] ?? '').toString().trim();
    // Véhicule Confort : catégorie affichée après le modèle.
    final category = RideType.tryParse(d['vehicleType']) == RideType.confort
        ? RideType.confort.label
        : '';
    final subtitle =
        [vehicleLabel, category, plate].where((e) => e.isNotEmpty).join(' • ');
    final rating = asNum(d['rating'])?.toDouble() ?? 0;
    final level = (d['level'] ?? '').toString().trim();
    final photo = (d['photoUrl'] ?? '').toString();

    return Column(children: [
      SizedBox(
        width: 112,
        height: 112,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: 112,
            height: 112,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: MooviColors2.border, width: 4),
            ),
            child: ClipOval(
              child: photo.isNotEmpty
                  ? Image.network(photo,
                      headers: ApiClient.instance.authHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _avatarPlaceholder())
                  : _avatarPlaceholder(),
            ),
          ),
          Positioned(
            right: -6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: MooviColors2.orange,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.star_rounded, size: 12, color: Colors.white),
                const SizedBox(width: 3),
                MonoLabel(rating > 0 ? rating.toStringAsFixed(2) : '–',
                    size: 10, weight: FontWeight.w700, color: Colors.white),
              ]),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      Text(name.isNotEmpty ? name : 'Chauffeur Moovi',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
      if (subtitle.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(subtitle,
            style: const TextStyle(fontSize: 16, color: MooviColors2.textGrey)),
      ],
      const SizedBox(height: 12),
      Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Column(children: [
          _onlineToggle(d['isAvailable'] == true),
          const SizedBox(height: 4),
          const SizedBox(
            width: 150,
            child: Text('Appuyez pour passer en ligne / hors ligne',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9.5, color: MooviColors2.textGrey)),
          ),
        ]),
        if (level.isNotEmpty) ...[
          const SizedBox(width: 18),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: MooviColors2.orange,
                borderRadius: BorderRadius.circular(20),
              ),
              child: MonoLabel('PARTENAIRE ${level.toUpperCase()}',
                  size: 10, weight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ],
      ]),
    ]);
  }

  Widget _onlineToggle(bool fallbackOnline) {
    final online = widget.online;
    final busy = widget.busy;
    if (online == null) {
      return OnlineChip(online: fallbackOnline, onTap: _toggle);
    }
    return ValueListenableBuilder<bool>(
      valueListenable: online,
      builder: (context, isOnline, _) => busy == null
          ? OnlineChip(online: isOnline, onTap: _toggle)
          : ValueListenableBuilder<bool>(
              valueListenable: busy,
              builder: (context, isBusy, _) =>
                  OnlineChip(online: isOnline, busy: isBusy, onTap: _toggle),
            ),
    );
  }

  Widget _avatarPlaceholder() => Container(
        color: MooviColors2.peach,
        child: const Icon(Icons.person_rounded, size: 52, color: MooviColors2.orange),
      );
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: MooviColors2.orange,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
              child: Row(children: [
                SizedBox(
                  width: 50,
                  height: 50,
                  child: Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: const BoxDecoration(
                          color: Color(0xFFF4F4F4), shape: BoxShape.circle),
                      child: Icon(icon,
                          color: badge > 0 ? MooviColors2.ink : MooviColors2.orange,
                          size: 24),
                    ),
                    if (badge > 0)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: MooviColors2.orange,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: badge > 9
                              ? const Text('9+',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 8,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700))
                              : null,
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                ),
                const Icon(Icons.chevron_right_rounded, color: Color(0xCC3A2208), size: 24),
              ]),
            ),
          ),
        ),
      );
}
