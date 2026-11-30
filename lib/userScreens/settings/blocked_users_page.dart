// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../theme/moovi_tokens.dart';
import 'settings_widgets.dart';

/// Utilisateur bloqué (`GET /api/users/me/blocks`).
class _BlockedUser {
  _BlockedUser(Map<String, dynamic> d)
      : id = _id(d),
        name = _name(d),
        photoUrl = _user(d)['photoUrl']?.toString() ?? d['photoUrl']?.toString(),
        blockedAt = asDate(d['createdAt'] ?? d['blockedAt']);

  final String id;
  final String name;
  final String? photoUrl;
  final DateTime? blockedAt;

  static Map<String, dynamic> _user(Map<String, dynamic> d) {
    final u = d['user'] ?? d['blockedUser'];
    return u is Map ? Map<String, dynamic>.from(u) : const {};
  }

  static String _id(Map<String, dynamic> d) =>
      (d['blockedUserId'] ?? d['userId'] ?? _user(d)['id'] ?? d['id'] ?? '').toString();

  static String _name(Map<String, dynamic> d) {
    final u = _user(d);
    final direct = (d['name'] ?? d['fullName'] ?? u['name'] ?? u['fullName'])?.toString();
    if (direct != null && direct.trim().isNotEmpty) return direct.trim();
    final first = (d['firstName'] ?? u['firstName'] ?? '').toString();
    final last = (d['lastName'] ?? u['lastName'] ?? '').toString();
    final full = '$first $last'.trim();
    return full.isEmpty ? 'Utilisateur Moovi' : full;
  }
}

/// « Utilisateurs bloqués » (Sécurité) : liste et déblocage
/// (`DELETE /api/users/<id>/block`).
class BlockedUsersPage extends StatefulWidget {
  const BlockedUsersPage({super.key});

  @override
  State<BlockedUsersPage> createState() => _BlockedUsersPageState();
}

class _BlockedUsersPageState extends State<BlockedUsersPage> {
  List<_BlockedUser>? _users;
  Object? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await ApiClient.instance.request('GET', '/api/users/me/blocks');
      final raw = data['blocks'] ?? data['users'] ?? data['blockedUsers'] ?? data['items'];
      final list = (raw is List ? raw : const [])
          .whereType<Map>()
          .map((e) => _BlockedUser(Map<String, dynamic>.from(e)))
          .where((u) => u.id.isNotEmpty)
          .toList();
      if (mounted) {
        setState(() {
          _users = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _unblock(_BlockedUser user) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Débloquer'),
        content: Text('Débloquer ${user.name} ? Vous pourrez de nouveau échanger '
            'avec cette personne pendant une course.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Débloquer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy.add(user.id));
    try {
      await ApiClient.instance.request('DELETE', '/api/users/${user.id}/block');
      if (!mounted) return;
      setState(() => _users = [...?_users]..removeWhere((u) => u.id == user.id));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${user.name} a été débloqué(e).')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(errorMessage(e))));
    } finally {
      if (mounted) setState(() => _busy.remove(user.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    final Widget body;
    if (users == null && _error != null) {
      body = SettingsMessage(
        icon: Icons.cloud_off_rounded,
        text: errorMessage(_error!),
        onRetry: _load,
      );
    } else if (users == null) {
      body = const SettingsLoader();
    } else if (users.isEmpty) {
      body = const SettingsMessage(
        icon: Icons.block_rounded,
        text: 'Aucun utilisateur bloqué.',
      );
    } else {
      body = SettingsCard(children: [
        for (final u in users)
          SettingsTile(
            icon: Icons.person_off_outlined,
            title: u.name,
            subtitle: 'Bloqué(e)',
            trailing: _busy.contains(u.id)
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: MooviColors2.action),
                  )
                : TextButton(
                    onPressed: () => _unblock(u),
                    style: TextButton.styleFrom(foregroundColor: MooviColors2.action),
                    child: const Text('Débloquer',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
          ),
      ]);
    }

    return SettingsScaffold(
      title: 'Utilisateurs bloqués',
      subtitle: 'Les personnes bloquées ne peuvent plus vous écrire pendant une course.',
      children: [body],
    );
  }
}
