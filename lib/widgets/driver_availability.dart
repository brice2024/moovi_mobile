import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../driversScreens/wallet/driver_wallet_page.dart';
import '../services/api_client.dart';
import '../services/driver_presence.dart';
import '../services/realtime_service.dart';

const _green = Color(0xFF2E7D32);

Future<void> _toggle(BuildContext context, bool value) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await DriverPresence.instance.setOnline(value);
    messenger.showSnackBar(SnackBar(
      content: Text(value
          ? 'Vous êtes disponible : les courses proches vous seront proposées.'
          : 'Vous êtes hors ligne.'),
      duration: const Duration(seconds: 2),
    ));
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red));
    if (e.code == 'WALLET_BLOCKED' && context.mounted) {
      // Solde insuffisant : ouvre le portefeuille (recharge Mobile Money).
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DriverWalletPage()));
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
  }
}

/// Carte « Disponible pour des courses » (profil) : interrupteur et accès
/// aux courses, sans entrer dans l'espace chauffeur.
class DriverAvailabilityCard extends StatelessWidget {
  const DriverAvailabilityCard({super.key});

  @override
  Widget build(BuildContext context) {
    final presence = DriverPresence.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([presence.online, presence.switching]),
      builder: (context, _) {
        final online = presence.online.value;
        final busy = presence.switching.value;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          decoration: BoxDecoration(
            color: online ? const Color(0xFFE8F5E9) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: online ? _green : const Color(0xFFE5E5EA)),
          ),
          child: Column(children: [
            Row(children: [
              Icon(online ? Icons.wifi_tethering : Icons.wifi_tethering_off,
                  color: online ? _green : Colors.grey),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(online ? 'Disponible pour des courses' : 'Chauffeur hors ligne',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  Text(
                    online
                        ? 'Vous recevez les courses proches, même en dehors de l\'espace chauffeur.'
                        : 'Activez votre disponibilité sans quitter l\'application passager.',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ]),
              ),
              busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : Switch(
                      value: online,
                      activeThumbColor: _green,
                      onChanged: (v) => _toggle(context, v),
                    ),
            ]),
            if (online)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: presence.openDriverSpace,
                  icon: const Icon(Icons.list_alt, size: 18),
                  label: const Text('Voir les courses disponibles'),
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// Bandeau en haut de l'accueil tant que le chauffeur est en ligne.
class DriverOnlineBar extends StatefulWidget {
  const DriverOnlineBar({super.key});

  @override
  State<DriverOnlineBar> createState() => _DriverOnlineBarState();
}

/// Bandeau « disponible » de l'accueil : il reprend aussi la dernière notice
/// « zone d'affluence » (30 min), pour que le chauffeur la voie hors de
/// l'espace chauffeur.
class _DriverOnlineBarState extends State<DriverOnlineBar> {
  static const _hotZoneLifetime = Duration(minutes: 30);
  StreamSubscription<RealtimeEvent>? _sub;
  String? _hotZone;
  DateTime? _hotZoneAt;

  @override
  void initState() {
    super.initState();
    _sub = RealtimeService.instance
        .on(const {'notification:new'})
        .where((e) => e.data['type'] == 'demand_zone')
        .listen((e) {
      if (!mounted) return;
      setState(() {
        _hotZone = e.data['title']?.toString() ?? 'Forte affluence à proximité';
        _hotZoneAt = DateTime.now();
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String? get _activeHotZone {
    final at = _hotZoneAt;
    if (_hotZone == null || at == null) return null;
    return DateTime.now().difference(at) < _hotZoneLifetime ? _hotZone : null;
  }

  @override
  Widget build(BuildContext context) {
    final presence = DriverPresence.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: presence.online,
      builder: (context, online, _) {
        if (!online) return const SizedBox.shrink();
        final hotZone = _activeHotZone;
        return Material(
          color: _green,
          child: SafeArea(
            bottom: false,
            child: InkWell(
              onTap: presence.openDriverSpace,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                child: Row(children: [
                  hotZone == null
                      ? const Icon(Icons.circle, color: Color(0xFFB4F105), size: 10)
                      : const Icon(Icons.local_fire_department_rounded,
                          color: Color(0xFFFFB74D), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        hotZone ?? 'Vous êtes disponible pour des courses',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                  ),
                  TextButton(
                    onPressed: presence.openDriverSpace,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: Text(hotZone == null ? 'Courses' : 'Voir'),
                  ),
                  TextButton(
                    onPressed: () => _toggle(context, false),
                    style: TextButton.styleFrom(foregroundColor: Colors.white70),
                    child: const Text('Arrêter'),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
