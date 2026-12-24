// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../driversScreens/choose_vehicle_page.dart';
import '../../driversScreens/driver_docs_verification_page.dart';
import '../../driversScreens/test/offers_page.dart';
import '../../driversScreens/wallet/driver_wallet_page.dart';
import '../../driversScreens/wallet/moovi_format.dart';
import '../../driversScreens/wallet/wallet_widgets.dart' show WalletInfo;
import '../../services/api_client.dart';
import '../../services/auth.dart';
import '../../services/driver_service.dart';
import '../../services/driver_presence.dart';
import '../../services/realtime_service.dart' show LiveRefresh;
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/driver_availability.dart';
import '../../widgets/moovi_refresh.dart';
import '../../widgets/referral_page.dart';
import '../../widgets/user_bottom_nav_bar.dart';
import '../settings/language_page.dart';
import '../settings/notifications_settings_page.dart';
import '../settings/security_page.dart';
import '../settings/settings_widgets.dart';
import 'edit_profile_page.dart';
import 'profile_avatar.dart';
import 'user_profile.dart';

/// Onglet « Profil » : maquette 93 pour un client, 94 pour un chauffeur
/// inscrit (wallet, statut des documents, accès à l'espace chauffeur).
/// Données : session (`GET /api/auth/me`), `GET /api/wallet` et
/// `GET /api/drivers/me/documents` pour le chauffeur.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.onBack, this.onOpenWallet});

  /// Conservé pour la barre d'onglets (le nouveau design n'a plus de flèche
  /// retour sur cet onglet).
  final VoidCallback? onBack;

  /// « Voir détails » du wallet : bascule sur l'onglet « Solde » si fourni,
  /// sinon ouvre le wallet en plein écran.
  final VoidCallback? onOpenWallet;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _walletRefresh = LiveRefresh();
  Stream<Map<String, dynamic>>? _wallet;
  Future<Map<String, dynamic>>? _documents;

  @override
  void initState() {
    super.initState();
    // Profil à jour (note, nombre de courses, statut chauffeur).
    AuthService.instance.refreshProfile().then((_) {}, onError: (_) {});
  }

  /// Flux du wallet et état des documents, créés pour un chauffeur inscrit.
  void _ensureDriverData() {
    _wallet ??= DriverService.instance
        .streamDriverWallet(refresh: _walletRefresh, perPage: 1);
    _documents ??= DriverService.instance.getDocuments();
  }

  /// Tirer pour rafraîchir : profil (`GET /api/auth/me`), wallet et documents.
  Future<void> _refreshAll() async {
    try {
      final isDriver = AppSession.instance.currentUser?.isDriver ?? false;
      final docs = isDriver ? DriverService.instance.getDocuments() : null;
      if (docs != null) setState(() => _documents = docs);
      await Future.wait([
        AuthService.instance.refreshProfile(),
        if (_wallet != null) _walletRefresh(),
        if (docs != null) docs.then((_) {}, onError: (_) {}),
      ]);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(errorMessage(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: MooviRefresh(
          onRefresh: _refreshAll,
          child: StreamBuilder<AppUser?>(
            stream: AppSession.instance.changes,
            initialData: AppSession.instance.currentUser,
            builder: (context, snapshot) {
              final user = snapshot.data;
              if (user == null) {
                return const RefreshableFill(
                  child: Center(child: Text('Vous devez être connecté.')),
                );
              }
              if (user.isDriver) _ensureDriverData();
              return _ProfileContent(
                user: user,
                profile: UserProfile.fromMap(user.id, user.raw),
                wallet: _wallet,
                documents: _documents,
                onOpenWallet: widget.onOpenWallet,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ProfileContent extends StatefulWidget {
  const _ProfileContent({
    required this.user,
    required this.profile,
    required this.wallet,
    required this.documents,
    required this.onOpenWallet,
  });

  final AppUser user;
  final UserProfile profile;
  final Stream<Map<String, dynamic>>? wallet;
  final Future<Map<String, dynamic>>? documents;
  final VoidCallback? onOpenWallet;

  @override
  State<_ProfileContent> createState() => _ProfileContentState();
}

class _ProfileContentState extends State<_ProfileContent> {
  bool _openingDriverMode = false;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  /// Non inscrit -> choix du véhicule ; inscrit mais dossier non validé ->
  /// vérification des documents ; validé -> espace chauffeur.
  Future<void> _openDriverMode() async {
    if (_openingDriverMode) return;
    setState(() => _openingDriverMode = true);
    Map<String, dynamic>? driver;
    try {
      driver = await DriverService.instance.getMyDriver();
    } catch (e) {
      _snack(errorMessage(e));
      return;
    } finally {
      if (mounted) setState(() => _openingDriverMode = false);
    }
    if (!mounted) return;
    if (driver == null) {
      _push(const ChooseVehiclePage());
    } else if (driver['verificationStatus'] != 'approved') {
      _push(const DriverVerificationPage());
    } else {
      _push(const OffersPage());
    }
  }

  void _openWallet() {
    final open = widget.onOpenWallet;
    if (open != null) {
      open();
    } else {
      _push(const DriverWalletPage());
    }
  }

  String? get _verificationStatus {
    final driver = widget.user.raw['driver'];
    return driver is Map ? driver['verificationStatus']?.toString() : null;
  }

  String get _driverSubtitle {
    final driver = widget.user.raw['driver'];
    if (driver is! Map) return "Gagnez de l'argent avec Moovi";
    switch (driver['verificationStatus']) {
      case 'approved':
        return 'Accédez aux courses disponibles';
      case 'rejected':
        return 'Dossier refusé : renvoyez vos documents';
      default:
        return 'Complétez ou suivez votre dossier chauffeur';
    }
  }

  /// « +241 77 12 34 56 » à partir du numéro international.
  static String _formatPhone(String phone) {
    final compact = phone.replaceAll(RegExp(r'\s'), '');
    final country = countryForPhone(compact);
    if (country == null) return phone;
    final local = compact.substring(country.dialCode.length);
    final groups = <String>[];
    for (var i = 0; i < local.length; i += 2) {
      groups.add(local.substring(i, (i + 2).clamp(0, local.length)));
    }
    return '${country.dialCode} ${groups.join(' ')}';
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final isDriver = widget.user.isDriver;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(22, 20, 22, mooviNavBarInset(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ProfileAvatar(
              size: 120,
              imageUrl: profile.photoUrl,
              badgeIcon: Icons.edit_rounded,
              ringColor: MooviColors2.action,
              badgeColor: MooviColors2.action,
              badgeIconColor: Colors.white,
              onTap: () => _push(EditProfilePage(profile: profile)),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            profile.fullName,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: MooviText.family,
              fontSize: 25,
              fontWeight: FontWeight.w700,
              color: MooviColors2.ink,
            ),
          ),
          if (profile.phone.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              _formatPhone(profile.phone),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, color: MooviColors2.action),
            ),
          ],
          const SizedBox(height: 10),
          Center(
            child: SizedBox(
              height: 40,
              child: OutlinedButton(
                onPressed: () => _push(EditProfilePage(profile: profile)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: MooviColors2.ink,
                  side:
                      const BorderSide(color: MooviColors2.action, width: 1.2),
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Modifier profil',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  icon: Icons.star_rounded,
                  value: profile.rating > 0
                      ? profile.rating.toStringAsFixed(1)
                      : '–',
                  label: 'NOTE',
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _StatCard(
                  icon: Icons.directions_car_rounded,
                  value: '${profile.ridesCount}',
                  label: 'COURSES',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (isDriver)
            ..._driverSection()
          else
            _driverBanner(
              title: 'Passer en mode chauffeur',
              subtitle: _driverSubtitle,
              color: MooviColors2.action,
              icon: Icons.trending_up_rounded,
            ),
          const SizedBox(height: 18),
          SettingsCard(
            children: [
              SettingsTile(
                icon: Icons.notifications_none_rounded,
                title: 'Notifications',
                onTap: () => _push(const NotificationsSettingsPage()),
              ),
              SettingsTile(
                icon: Icons.shield_outlined,
                title: 'Sécurité',
                onTap: () => _push(const SecurityPage()),
              ),
              SettingsTile(
                icon: Icons.language_rounded,
                title: 'Langue',
                trailingText: 'Français',
                onTap: () => _push(const LanguagePage()),
              ),
              SettingsTile(
                icon: Icons.card_giftcard_rounded,
                title: 'Parraine tes amis',
                onTap: () => _push(const ReferralPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Chauffeur inscrit (maquette 94)
  // ---------------------------------------------------------------------------

  List<Widget> _driverSection() {
    return [
      // Disponibilité activable sans entrer dans l'espace chauffeur.
      if (DriverPresence.instance.isDriver) ...[
        const DriverAvailabilityCard(),
        const SizedBox(height: 16),
      ],
      Row(children: [
        const Expanded(
          child: Text('MON WALLET',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
                color: MooviColors2.ink,
              )),
        ),
        TextButton(
          onPressed: _openWallet,
          style: TextButton.styleFrom(
            foregroundColor: MooviColors2.orange,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
          child: const Text('Voir détails',
              style: TextStyle(fontWeight: FontWeight.w600)),
        ),
      ]),
      const SizedBox(height: 8),
      StreamBuilder<Map<String, dynamic>>(
        stream: widget.wallet,
        builder: (context, snap) {
          final w = snap.data == null ? null : WalletInfo(snap.data!);
          return _WalletCard(wallet: w, onTap: _openWallet);
        },
      ),
      const SizedBox(height: 16),
      FutureBuilder<Map<String, dynamic>>(
        future: widget.documents,
        builder: (context, snap) {
          final items = driverDocItems(snap.data);
          final loading = snap.connectionState != ConnectionState.done;
          final license = driverDocStatus(DriverDoc.license, items);
          final vehicle = _aggregate([
            driverDocStatus(DriverDoc.vehicle, items),
            driverDocStatus(DriverDoc.plate, items),
            driverDocStatus(DriverDoc.registration, items),
          ]);
          return SettingsCard(children: [
            SettingsTile(
              icon: Icons.badge_outlined,
              title: 'Permis de conduire',
              trailing: _DocChip(status: loading ? null : license),
              onTap: () => _push(const DriverVerificationPage()),
            ),
            SettingsTile(
              icon: Icons.directions_car_outlined,
              title: 'Véhicule',
              trailing: _DocChip(status: loading ? null : vehicle),
              onTap: () => _push(const DriverVerificationPage()),
            ),
          ]);
        },
      ),
      const SizedBox(height: 16),
      _driverBanner(
        title: 'Espace chauffeur',
        subtitle: _verificationStatus == 'approved'
            ? 'Passez en ligne et recevez des courses'
            : _driverSubtitle,
        color: MooviColors2.orange,
        icon: Icons.local_taxi_rounded,
      ),
    ];
  }

  static DocStatus _aggregate(List<DocStatus> statuses) {
    if (statuses.contains(DocStatus.rejected)) return DocStatus.rejected;
    if (statuses.every((s) => s == DocStatus.verified)) {
      return DocStatus.verified;
    }
    if (statuses.contains(DocStatus.missing)) return DocStatus.missing;
    return DocStatus.pending;
  }

  Widget _driverBanner({
    required String title,
    required String subtitle,
    required Color color,
    required IconData icon,
  }) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(26),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: _openingDriverMode ? null : _openDriverMode,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 26, 20, 26),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                          fontFamily: MooviText.family,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        )),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 12.5, color: Color(0xE6FFFFFF))),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 50,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _openingDriverMode
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        ),
                      )
                    : Icon(icon, color: Colors.white, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard(
      {required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: MooviColors2.peach,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: MooviColors2.action),
              const SizedBox(width: 4),
              Text(value,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: MooviColors2.action,
                  )),
            ],
          ),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: MooviColors2.brown,
              )),
        ],
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({required this.wallet, required this.onTap});

  final WalletInfo? wallet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.fromLTRB(22, 20, 18, 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFF0F1F3)),
            boxShadow: MooviShape.softShadow,
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Solde disponible',
                        style:
                            TextStyle(fontSize: 14, color: MooviColors2.ink)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                          TextSpan(children: [
                            TextSpan(
                              text: w == null ? '–' : formatNumber(w.balance),
                              style: const TextStyle(
                                  fontSize: 30, fontWeight: FontWeight.w800),
                            ),
                            TextSpan(
                              text: ' ${w?.currencyText ?? currencyLabel()}',
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w700),
                            ),
                          ]),
                          style: const TextStyle(color: MooviColors2.ink)),
                    ),
                    if (w != null && !w.serviceActive) ...[
                      const SizedBox(height: 4),
                      // Pendant le mois gratuit, le solde ne suspend pas :
                      // la raison est alors le dossier (comme « Mon Wallet »).
                      Text(
                          w.isBlocked
                              ? 'Service suspendu • Solde insuffisant'
                              : 'Service suspendu • Dossier non validé',
                          style: const TextStyle(
                              fontSize: 12, color: MooviColors2.danger)),
                    ],
                  ]),
            ),
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: MooviColors2.chipGrey,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.account_balance_wallet_outlined,
                  color: MooviColors2.ink, size: 24),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Puce de statut d'un document (VÉRIFIÉ / EN ATTENTE / REFUSÉ / À ENVOYER).
class _DocChip extends StatelessWidget {
  const _DocChip({required this.status});

  /// null = chargement.
  final DocStatus? status;

  @override
  Widget build(BuildContext context) {
    final s = status;
    if (s == null) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(
            strokeWidth: 2, color: MooviColors2.action),
      );
    }
    final (String label, Color fg, Color bg) = switch (s) {
      DocStatus.verified => (
          'VÉRIFIÉ',
          MooviColors2.success,
          const Color(0xFFE3F6EC)
        ),
      DocStatus.pending => (
          'EN ATTENTE',
          const Color(0xFFB2600A),
          MooviColors2.peach
        ),
      DocStatus.rejected => (
          'REFUSÉ',
          MooviColors2.danger,
          MooviColors2.dangerSoft
        ),
      DocStatus.missing => (
          'À ENVOYER',
          MooviColors2.textGrey,
          MooviColors2.chipGrey
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(label,
          style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: fg)),
    );
  }
}
