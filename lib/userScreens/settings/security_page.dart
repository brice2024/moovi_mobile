// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../services/auth.dart';
import '../../services/api_client.dart';
import '../../services/session.dart';
import '../../theme/moovi_tokens.dart';
import 'blocked_users_page.dart';
import 'settings_widgets.dart';

const _red = MooviColors2.danger;

/// Déconnexion refusée pendant une course chauffeur en cours (elle fermerait
/// la course dans l'application alors qu'elle resterait en cours côté API).
const kLogoutDuringRideText =
    'Terminez ou annulez la course avant de vous déconnecter.';

/// Sécurité du compte : numéro de connexion (code à usage unique, sans mot
/// de passe), déconnexion et suppression du compte (`DELETE /api/users/me`).
class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key, this.duringActiveRide = false});

  /// Ouverte pendant une course chauffeur : déconnexion et suppression du
  /// compte désactivées.
  final bool duringActiveRide;

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> {
  bool _busy = false;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    bool destructive = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action,
                style: destructive ? const TextStyle(color: _red) : null),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Ferme la session puis revient à la racine : l'AuthWrapper affiche alors
  /// l'écran de connexion.
  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    try {
      await action();
      nav.popUntil((route) => route.isFirst);
    } catch (e) {
      _snack(errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Vrai (avec un message) si une course en cours interdit de fermer la
  /// session.
  bool _blockedByRide() {
    if (!widget.duringActiveRide) return false;
    _snack(kLogoutDuringRideText);
    return true;
  }

  Future<void> _signOut() async {
    if (_blockedByRide()) return;
    final ok = await _confirm(
      title: 'Se déconnecter',
      message: 'Voulez-vous vraiment vous déconnecter ?',
      action: 'Se déconnecter',
    );
    if (ok && mounted) await _run(AuthService.instance.logout);
  }

  Future<void> _deleteAccount() async {
    if (_blockedByRide()) return;
    final ok = await _confirm(
      title: 'Supprimer mon compte',
      message: 'Votre compte sera désactivé et vos données personnelles '
          'anonymisées. Cette action est définitive.',
      action: 'Supprimer',
      destructive: true,
    );
    if (ok && mounted) await _run(AuthService.instance.deleteAccount);
  }

  @override
  Widget build(BuildContext context) {
    final phone = AppSession.instance.currentUser?.phoneNumber;

    return SettingsScaffold(
      title: 'Sécurité',
      subtitle: 'Gérez la connexion à votre compte Moovi.',
      children: [
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.phone_iphone_rounded,
              title: 'Numéro de connexion',
              subtitle: (phone == null || phone.isEmpty) ? '—' : phone,
              showChevron: false,
            ),
            const SettingsTile(
              icon: Icons.verified_user_rounded,
              title: 'Connexion par code de vérification',
              subtitle: 'Aucun mot de passe : un code à usage unique vous est '
                  'envoyé sur WhatsApp ou par SMS à chaque connexion.',
              showChevron: false,
            ),
          ],
        ),
        const SizedBox(height: 16),
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.block_rounded,
              title: 'Utilisateurs bloqués',
              subtitle: 'Gérer les personnes que vous avez bloquées',
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const BlockedUsersPage())),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.logout_rounded,
              title: 'Se déconnecter',
              subtitle: widget.duringActiveRide ? kLogoutDuringRideText : null,
              showChevron: false,
              trailing: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: MooviColors2.action),
                    )
                  : null,
              onTap: _busy ? null : _signOut,
            ),
            SettingsTile(
              icon: Icons.delete_outline_rounded,
              title: 'Supprimer mon compte',
              titleColor: _red,
              showChevron: false,
              onTap: _busy ? null : _deleteAccount,
            ),
          ],
        ),
      ],
    );
  }
}
