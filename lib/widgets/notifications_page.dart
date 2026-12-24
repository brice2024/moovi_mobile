// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart' show MooviHeader;

import '../driversScreens/driver_docs_verification_page.dart';
import '../driversScreens/wallet/driver_wallet_page.dart';
import '../services/api_client.dart';
import '../services/driver_presence.dart';
import '../services/messaging_service.dart';
import '../theme/moovi_tokens.dart';
import 'referral_page.dart';

const _ink = MooviColors2.ink;

/// Notifications de l'utilisateur (`GET /api/notifications`), mises à jour
/// en temps réel (`notification:new`).
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  late Stream<List<Map<String, dynamic>>> _stream =
      MessagingService.instance.notificationsStream();
  final _readLocally = <String>{};

  static IconData _icon(String? type) {
    switch (type) {
      case 'ride_offer':
      case 'offer_accepted':
        return Icons.local_offer_rounded;
      case 'ride_paid':
      case 'wallet_recharged':
      case 'wallet_adjustment':
      case 'wallet_low':
      case 'wallet_blocked':
      case 'free_period_started':
      case 'free_period_ending':
      case 'free_period_ended':
        return Icons.account_balance_wallet_rounded;
      case 'document_reviewed':
      case 'driver_verification':
        return Icons.verified_user_rounded;
      case 'ride_cancelled':
      case 'ride_expired':
        return Icons.cancel_rounded;
      case 'demand_zone':
        return Icons.local_fire_department_rounded;
      case final t? when referralNotificationTypes.contains(t):
        return Icons.card_giftcard_rounded;
      default:
        return Icons.directions_car_rounded;
    }
  }

  static String _when(dynamic iso) {
    final d = asDate(iso);
    if (d == null) return '';
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return "À l'instant";
    if (diff.inMinutes < 60) return 'Il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Il y a ${diff.inHours} h';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  /// Marque comme lue puis ouvre l'écran lié (dossier chauffeur, wallet).
  Future<void> _open(Map<String, dynamic> n) async {
    final id = n['id']?.toString();
    if (id != null && n['isRead'] != true && !_readLocally.contains(id)) {
      setState(() => _readLocally.add(id));
      MessagingService.instance.markRead(id).catchError((_) {});
    }
    if (n['type'] == 'demand_zone') {
      DriverPresence.instance.openDriverSpace();
      return;
    }
    final Widget? page = switch (n['type']?.toString()) {
      'document_reviewed' ||
      'driver_verification' =>
        const DriverVerificationPage(),
      'wallet_recharged' ||
      'wallet_adjustment' ||
      'wallet_low' ||
      'wallet_blocked' ||
      'free_period_started' ||
      'free_period_ending' ||
      'free_period_ended' =>
        const DriverWalletPage(),
      final t? when referralNotificationTypes.contains(t) =>
        const ReferralPage(),
      _ => null,
    };
    if (page != null && mounted) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    }
  }

  Future<void> _markAll() async {
    try {
      await MessagingService.instance.markAllRead();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      return;
    }
    if (mounted) setState(() => _readLocally.add('*'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            MooviHeader(
              title: 'Notifications',
              trailing: TextButton(
                onPressed: _markAll,
                style:
                    TextButton.styleFrom(foregroundColor: MooviColors2.action),
                child: const Text('Tout lire',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _stream,
                builder: (context, snap) {
                  if (snap.hasError && !snap.hasData) {
                    return _Message(
                      icon: Icons.cloud_off_rounded,
                      text: errorMessage(snap.error!),
                      onRetry: () => setState(() => _stream =
                          MessagingService.instance.notificationsStream()),
                    );
                  }
                  if (!snap.hasData) {
                    return const Center(
                        child: CircularProgressIndicator(
                            color: MooviColors2.action));
                  }
                  final items = snap.data!;
                  if (items.isEmpty) {
                    return const _Message(
                      icon: Icons.notifications_off_rounded,
                      text: 'Aucune notification',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, i) {
                      final n = items[i];
                      final unread = n['isRead'] != true &&
                          !_readLocally.contains('*') &&
                          !_readLocally.contains(n['id']?.toString());
                      return _NotificationCard(
                        icon: _icon(n['type']?.toString()),
                        title: n['title']?.toString() ?? '',
                        body: n['body']?.toString() ?? '',
                        when: _when(n['createdAt']),
                        unread: unread,
                        onTap: () => _open(n),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.when,
    required this.unread,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final String when;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: unread ? Colors.white : const Color(0xFFF8F9FA),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: unread ? MooviColors2.peachStrong : MooviColors2.border,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: MooviColors2.peach,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 21, color: MooviColors2.brown),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 14,
                              color: _ink,
                              fontWeight:
                                  unread ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ),
                        if (unread)
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(left: 6),
                            decoration: const BoxDecoration(
                              color: MooviColors2.action,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        body,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: _ink.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                    if (when.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        when,
                        style: TextStyle(
                          fontSize: 11,
                          color: _ink.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.onRetry});
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                  color: MooviColors2.peach, shape: BoxShape.circle),
              child: Icon(icon, size: 34, color: MooviColors2.action),
            ),
            const SizedBox(height: 14),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _ink, fontSize: 15)),
            if (onRetry != null)
              TextButton(
                onPressed: onRetry,
                style:
                    TextButton.styleFrom(foregroundColor: MooviColors2.action),
                child: const Text('Réessayer'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Icône cloche avec le nombre de notifications non lues.
class NotificationBell extends StatelessWidget {
  final Color color;
  const NotificationBell({super.key, this.color = Colors.black});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: MessagingService.instance.unreadCount,
      builder: (context, count, _) => IconButton(
        tooltip: 'Notifications',
        onPressed: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const NotificationsPage())),
        icon: Badge(
          backgroundColor: MooviColors2.action,
          isLabelVisible: count > 0,
          label: Text(count > 99 ? '99+' : '$count'),
          child: Icon(Icons.notifications_none, color: color),
        ),
      ),
    );
  }
}
