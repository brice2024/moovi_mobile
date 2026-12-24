// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../driversScreens/choose_vehicle_page.dart';
import '../driversScreens/driver_docs_verification_page.dart';
import '../driversScreens/wallet/mobile_money_sheet.dart' show MobileMoneyRow;
import '../functions.dart' show RideType;
import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../services/driver_service.dart';
import '../services/session.dart';
import '../theme/moovi_countries.dart';
import '../theme/moovi_tokens.dart';
import '../userScreens/settings/language_page.dart';
import '../userScreens/settings/notifications_settings_page.dart';
import '../userScreens/settings/security_page.dart';
import '../userScreens/settings/settings_widgets.dart';
import 'notifications_page.dart';

/// Paramètres généraux (notifications, sécurité, langue) — accès depuis le
/// profil chauffeur. Pour un chauffeur d'un pays Mobile Money : numéro
/// Mobile Money enregistré pour les recharges. Les pages détaillées sont
/// dans `userScreens/settings`.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.duringActiveRide = false});

  /// Ouverte pendant une course chauffeur : la page Sécurité n'autorise pas
  /// la déconnexion.
  final bool duringActiveRide;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Future<Map<String, dynamic>?>? _driver;

  @override
  void initState() {
    super.initState();
    if (AppSession.instance.currentUser?.isDriver ?? false) {
      _driver = DriverService.instance.getMyDriver();
    }
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Paramètres',
      children: [
        if (_driver != null)
          FutureBuilder<Map<String, dynamic>?>(
            future: _driver,
            builder: (context, snap) {
              final d = snap.data;
              if (d == null) return const SizedBox.shrink();
              final user = AppSession.instance.currentUser;
              final countryCode = d['country']?.toString() ??
                  countryForPhone(user?.phoneNumber)?.iso3;
              final enabled = d['mobileMoneyEnabled'] is bool
                  ? d['mobileMoneyEnabled'] as bool
                  : countryForCode(countryCode)?.mobileMoney ?? true;
              if (!enabled) return const SizedBox.shrink();
              final mm = d['mobileMoney'] is Map ? d['mobileMoney'] as Map : const {};
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: MobileMoneyRow(
                  phoneNumber: mm['phoneNumber']?.toString(),
                  operatorCode: mm['operatorCode']?.toString(),
                  countryCode: countryCode,
                  onSaved: () => setState(
                      () => _driver = DriverService.instance.getMyDriver()),
                ),
              );
            },
          ),
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.notifications_none_rounded,
              title: 'Notifications',
              onTap: () => _push(const NotificationsSettingsPage()),
            ),
            SettingsTile(
              icon: Icons.inbox_rounded,
              title: 'Mes notifications',
              onTap: () => _push(const NotificationsPage()),
            ),
            SettingsTile(
              icon: Icons.shield_rounded,
              title: 'Sécurité',
              onTap: () => _push(
                  SecurityPage(duringActiveRide: widget.duringActiveRide)),
            ),
            SettingsTile(
              icon: Icons.language_rounded,
              title: 'Langue',
              trailingText: 'Français',
              onTap: () => _push(const LanguagePage()),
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
      "En espèces au chauffeur, ou par Mobile Money depuis l'application "
          "à la fin de la course, selon les moyens disponibles dans votre pays."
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
      'Votre dossier doit être validé et votre wallet doit avoir un solde '
          'positif : la commission Moovi (part du prix final) y est '
          'prélevée à la fin de chaque course. À 0 ou moins, rechargez-le. '
          "Pendant le mois gratuit annoncé par Moovi, rien n'est prélevé et "
          'un solde vide ne bloque pas.'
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
              return const SettingsLoader();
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
              color: MooviColors2.ink,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: MooviColors2.border),
            boxShadow: MooviShape.softShadow,
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Column(
              children: [
                for (final (q, a) in _faq)
                  ExpansionTile(
                    iconColor: MooviColors2.action,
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

/// Véhicule du chauffeur (Voiture, Confort ou Moto), état de validation du
/// dossier (`GET /api/drivers/me`) et changement de véhicule.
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
    'approved': ('Validé', MooviColors2.success),
    'pending': ('En attente de validation', Color(0xFFE07B00)),
    'rejected': ('Refusé', MooviColors2.danger),
  };

  /// Changement de véhicule (ex. passage en Confort) : même parcours que
  /// l'inscription (`POST /api/drivers/register`), après confirmation. Le
  /// profil est relu au retour.
  Future<void> _changeVehicle(VehicleType? current) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Changer de véhicule ?'),
        content: const Text(
          'Vous passerez hors ligne et votre dossier repassera en '
          'validation : vous recevrez de nouveau des courses une fois le '
          'nouveau véhicule validé.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChooseVehiclePage(initial: current)));
    if (mounted) {
      setState(() => _driver = DriverService.instance.getMyDriver());
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Mon véhicule',
      children: [
        FutureBuilder<Map<String, dynamic>?>(
          future: _driver,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SettingsLoader();
            }
            if (snap.hasError) {
              return SettingsMessage(
                icon: Icons.cloud_off_rounded,
                text: errorMessage(snap.error!),
                onRetry: () => setState(
                    () => _driver = DriverService.instance.getMyDriver()),
              );
            }
            final d = snap.data;
            if (d == null) {
              return const SettingsMessage(
                  icon: Icons.directions_car_outlined,
                  text: 'Profil chauffeur introuvable.');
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
            final type = RideType.fromApi(d['vehicleType']);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsCard(
                  children: [
                    SettingsTile(
                      icon: type.isMoto
                          ? Icons.two_wheeler_rounded
                          : Icons.directions_car_rounded,
                      title: '${val(v['brand'])} ${v['model'] ?? ''}'.trim(),
                      subtitle: type.label,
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
                SettingsCard(
                  children: [
                    SettingsTile(
                      icon: Icons.swap_horiz_rounded,
                      title: 'Changer de véhicule',
                      subtitle: 'Voiture, Confort ou Moto',
                      onTap: () =>
                          _changeVehicle(VehicleType.fromApi(d['vehicleType'])),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Le nouveau véhicule doit être validé avant de reprendre '
                  "des courses : vous passez hors ligne pendant l'examen "
                  'du dossier.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: MooviColors2.textGrey,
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
