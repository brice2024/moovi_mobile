// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../driversScreens/driver_docs_verification_page.dart';
import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../services/driver_service.dart';
import '../userScreens/settings/language_page.dart';
import '../userScreens/settings/notifications_settings_page.dart';
import '../userScreens/settings/security_page.dart';
import '../userScreens/settings/settings_widgets.dart';
import 'notifications_page.dart';

/// Paramètres généraux (notifications, sécurité, langue) — accès depuis le
/// profil chauffeur. Les pages détaillées sont dans `userScreens/settings`.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Paramètres',
      children: [
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.notifications_none_rounded,
              title: 'Notifications',
              onTap: () => _push(context, const NotificationsSettingsPage()),
            ),
            SettingsTile(
              icon: Icons.inbox_rounded,
              title: 'Mes notifications',
              onTap: () => _push(context, const NotificationsPage()),
            ),
            SettingsTile(
              icon: Icons.shield_rounded,
              title: 'Sécurité',
              onTap: () => _push(context, const SecurityPage()),
            ),
            SettingsTile(
              icon: Icons.language_rounded,
              title: 'Langue',
              trailingText: 'Français',
              onTap: () => _push(context, const LanguagePage()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Assistance : FAQ et contacts du service client fournis par l'API
/// (`GET /api/support`).
class SupportPage extends StatefulWidget {
  const SupportPage({super.key});

  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  late final Future<Map<String, dynamic>> _support =
      ApiClient.instance.request('GET', '/api/support', authenticated: false);

  static const _faq = [
    (
      'Comment est fixé le prix ?',
      'Vous proposez un prix dans la fourchette indiquée ; les chauffeurs '
          'peuvent accepter ou faire une contre-offre.'
    ),
    (
      'Comment payer ma course ?',
      "En espèces au chauffeur, ou par Airtel Money / Moov Money depuis "
          "l'application à la fin de la course."
    ),
    (
      'Comment devenir chauffeur ?',
      'Depuis votre profil, « Passer en mode chauffeur » : renseignez votre '
          'véhicule puis envoyez les 5 pièces demandées (photo du véhicule, '
          "plaque, carte grise, permis, carte d'identité). Votre dossier est "
          "validé par l'équipe Moovi."
    ),
    (
      'Pourquoi je ne peux pas me mettre en ligne ?',
      'Votre dossier doit être validé et votre portefeuille ne doit pas être '
          'bloqué (solde insuffisant pour la commission).'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Assistance',
      subtitle: 'Une question ? Notre équipe vous répond.',
      children: [
        FutureBuilder<Map<String, dynamic>>(
          future: _support,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                    child: CircularProgressIndicator(color: Colors.white)),
              );
            }
            final d = snap.data ?? const <String, dynamic>{};
            final phone = d['phone']?.toString();
            final whatsapp = d['whatsapp']?.toString();
            final email = d['email']?.toString();
            final tiles = <Widget>[
              if (whatsapp != null && whatsapp.isNotEmpty)
                SettingsTile(
                  icon: Icons.chat_rounded,
                  title: 'WhatsApp',
                  subtitle: whatsapp,
                  onTap: () => ContactService.open(context,
                      'https://wa.me/${whatsapp.replaceAll(RegExp(r'[^0-9]'), '')}'),
                ),
              if (phone != null && phone.isNotEmpty)
                SettingsTile(
                  icon: Icons.call_rounded,
                  title: 'Appeler le service client',
                  subtitle: phone,
                  onTap: () => ContactService.call(context, phone),
                ),
              if (email != null && email.isNotEmpty)
                SettingsTile(
                  icon: Icons.mail_outline_rounded,
                  title: 'E-mail',
                  subtitle: email,
                  onTap: () => ContactService.open(context, 'mailto:$email'),
                ),
            ];
            if (tiles.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: SettingsCard(children: tiles),
            );
          },
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            'Questions fréquentes',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Column(
              children: [
                for (final (q, a) in _faq)
                  ExpansionTile(
                    iconColor: MooviGradient.end,
                    collapsedIconColor: kMooviInk,
                    title: Text(
                      q,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: kMooviInk,
                      ),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    children: [
                      Text(
                        a,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: kMooviInk.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Véhicule du chauffeur et état de validation du dossier
/// (`GET /api/drivers/me`).
class VehicleInfoPage extends StatefulWidget {
  const VehicleInfoPage({super.key});

  @override
  State<VehicleInfoPage> createState() => _VehicleInfoPageState();
}

class _VehicleInfoPageState extends State<VehicleInfoPage> {
  // Créé une fois (et non à chaque reconstruction de l'écran).
  late Future<Map<String, dynamic>?> _driver =
      DriverService.instance.getMyDriver();

  static const _status = {
    'approved': ('Validé', Color(0xFF1FA45B)),
    'pending': ('En attente de validation', Color(0xFFE07B00)),
    'rejected': ('Refusé', Color(0xFFC62828)),
  };

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Mon véhicule',
      children: [
        FutureBuilder<Map<String, dynamic>?>(
          future: _driver,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                    child: CircularProgressIndicator(color: Colors.white)),
              );
            }
            if (snap.hasError) {
              return Column(
                children: [
                  Text(errorMessage(snap.error!),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white)),
                  TextButton(
                    onPressed: () => setState(
                        () => _driver = DriverService.instance.getMyDriver()),
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('Réessayer'),
                  ),
                ],
              );
            }
            final d = snap.data;
            if (d == null) {
              return const Text('Profil chauffeur introuvable.',
                  style: TextStyle(color: Colors.white));
            }
            final v = d['vehicle'] is Map
                ? Map<String, dynamic>.from(d['vehicle'] as Map)
                : <String, dynamic>{};
            final status = _status[d['verificationStatus']] ??
                (d['verificationStatus']?.toString() ?? '—', kMooviInk);
            final docs = d['documents'] is Map
                ? d['documents'] as Map
                : const <String, dynamic>{};
            String val(dynamic x) =>
                (x == null || x.toString().isEmpty) ? '—' : x.toString();
            final isMoto = d['vehicleType'] == 'moto';

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsCard(
                  children: [
                    SettingsTile(
                      icon: isMoto
                          ? Icons.two_wheeler_rounded
                          : Icons.directions_car_rounded,
                      title: '${val(v['brand'])} ${v['model'] ?? ''}'.trim(),
                      subtitle: isMoto ? 'Moto' : 'Voiture',
                      showChevron: false,
                    ),
                    SettingsTile(
                      icon: Icons.palette_outlined,
                      title: 'Couleur',
                      trailingText: val(v['color']),
                      showChevron: false,
                    ),
                    SettingsTile(
                      icon: Icons.workspace_premium_outlined,
                      title: 'Plaque',
                      trailingText: val(v['plate'] ?? d['plate']),
                      showChevron: false,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SettingsCard(
                  children: [
                    SettingsTile(
                      icon: Icons.verified_user_rounded,
                      title: 'Statut du dossier',
                      trailing: Text(
                        status.$1,
                        style: TextStyle(
                          color: status.$2,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    SettingsTile(
                      icon: Icons.folder_open_rounded,
                      title: 'Mes documents',
                      subtitle: docs.isEmpty
                          ? null
                          : '${docs['uploaded'] ?? 0}/${docs['total'] ?? 5} envoyés · '
                              '${docs['verified'] ?? 0} vérifiés',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const DriverVerificationPage()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  "Pour changer de véhicule, contactez l'assistance : le "
                  'nouveau véhicule doit être validé avant de reprendre des '
                  'courses.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
