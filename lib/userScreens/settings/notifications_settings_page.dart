// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../../services/auth.dart';
import '../../services/api_client.dart';
import '../../services/local_notifications.dart';
import '../../services/session.dart';
import '../../widgets/notifications_page.dart';
import 'settings_widgets.dart';

/// Préférences de notifications : `notificationsEnabled` du profil
/// (`PATCH /api/users/me`), autorisation système du téléphone et accès à la
/// liste des notifications reçues.
class NotificationsSettingsPage extends StatefulWidget {
  const NotificationsSettingsPage({super.key});

  @override
  State<NotificationsSettingsPage> createState() =>
      _NotificationsSettingsPageState();
}

class _NotificationsSettingsPageState extends State<NotificationsSettingsPage> {
  bool _saving = false;

  /// Valeur affichée pendant l'enregistrement (optimiste).
  bool? _pending;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _setEnabled(bool value) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _pending = value;
    });
    try {
      final user = await ApiClient.instance.request('PATCH', '/api/users/me',
          body: {'notificationsEnabled': value});
      AuthService.instance.updateUserFromJson(user);
      if (value) await LocalNotifications.instance.requestPermission();
    } catch (e) {
      _snack("Impossible d'enregistrer la préférence : ${errorMessage(e)}");
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _pending = null;
        });
      }
    }
  }

  Future<void> _requestPermission() async {
    try {
      await LocalNotifications.instance.requestPermission();
      _snack(
          'Si les notifications restent bloquées, autorisez-les dans les réglages du téléphone.');
    } catch (_) {
      _snack("Impossible de demander l'autorisation sur cet appareil.");
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppUser?>(
      stream: AppSession.instance.changes,
      initialData: AppSession.instance.currentUser,
      builder: (context, snap) {
        final user = snap.data;
        final enabled =
            _pending ?? (user?.raw['notificationsEnabled'] != false);

        return SettingsScaffold(
          title: 'Notifications',
          subtitle: 'Choisissez les notifications que vous souhaitez recevoir.',
          children: [
            if (user == null)
              const Text('Vous devez être connecté.',
                  style: TextStyle(color: Colors.white))
            else ...[
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.notifications_active_rounded,
                    title: 'Notifications Moovi',
                    subtitle:
                        'Offres des chauffeurs, arrivée, paiement, fin de course',
                    onTap: _saving ? null : () => _setEnabled(!enabled),
                    trailing: Switch(
                      value: enabled,
                      onChanged: _saving ? null : _setEnabled,
                      activeThumbColor: Colors.white,
                      activeTrackColor: MooviGradient.end,
                    ),
                  ),
                  SettingsTile(
                    icon: Icons.phone_iphone_rounded,
                    title: 'Autoriser sur ce téléphone',
                    subtitle: 'Recevoir les alertes même application fermée',
                    onTap: _requestPermission,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.inbox_rounded,
                    title: 'Mes notifications',
                    subtitle: 'Historique des notifications reçues',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const NotificationsPage())),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}
