// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../../driversScreens/choose_vehicle_page.dart';
import '../../driversScreens/driver_docs_verification_page.dart';
import '../../driversScreens/test/offers_page.dart';
import '../../services/auth.dart';
import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../services/session.dart';
import '../../widgets/moovi_refresh.dart';
import '../../widgets/user_bottom_nav_bar.dart';
import '../settings/language_page.dart';
import '../settings/notifications_settings_page.dart';
import '../settings/security_page.dart';
import '../settings/settings_widgets.dart';
import 'edit_profile_page.dart';
import 'profile_avatar.dart';
import 'user_profile.dart';

/// Onglet « PROFIL » (maquette 17). Données : session (`GET /api/auth/me`).
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.onBack});

  /// Flèche retour de l'en-tête (ramène à l'onglet « COURSE »).
  final VoidCallback? onBack;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  @override
  void initState() {
    super.initState();
    // Profil à jour (note, nombre de courses, statut chauffeur).
    AuthService.instance.refreshProfile().then((_) {}, onError: (_) {});
  }

  /// Tirer pour rafraîchir : recharge le profil (`GET /api/auth/me`) ; la page
  /// se met à jour via la session.
  Future<void> _refreshProfile() async {
    try {
      await AuthService.instance.refreshProfile();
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
      backgroundColor: MooviGradient.start,
      body: MooviGradientBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              MooviHeader(title: 'Profil', onBack: widget.onBack),
              Expanded(
                child: MooviRefresh(
                  onRefresh: _refreshProfile,
                  child: StreamBuilder<AppUser?>(
                    stream: AppSession.instance.changes,
                    initialData: AppSession.instance.currentUser,
                    builder: (context, snapshot) {
                      final user = snapshot.data;
                      if (user == null) {
                        return const Center(
                          child: Text('Vous devez être connecté.',
                              style: TextStyle(color: Colors.white)),
                        );
                      }
                      return _ProfileContent(
                        user: user,
                        profile: UserProfile.fromMap(user.id, user.raw),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileContent extends StatefulWidget {
  const _ProfileContent({required this.user, required this.profile});

  final AppUser user;
  final UserProfile profile;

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
  /// vérification des documents ; validé -> offres de courses.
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

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, 0, 20, mooviNavBarInset(context)),
      child: Column(
        children: [
          ProfileAvatar(
            size: 112,
            imageUrl: profile.photoUrl,
            badgeIcon: Icons.edit_rounded,
            ringColor: Colors.white,
            badgeColor: Colors.white,
            badgeIconColor: kMooviInk,
            onTap: () => _push(EditProfilePage(profile: profile)),
          ),
          const SizedBox(height: 12),
          Text(
            profile.fullName,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          if (profile.phone.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              profile.phone,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 38,
            child: OutlinedButton(
              onPressed: () => _push(EditProfilePage(profile: profile)),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white, width: 1.2),
                padding: const EdgeInsets.symmetric(horizontal: 24),
                shape: const StadiumBorder(),
              ),
              child: const Text(
                'Modifier profil',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          const SizedBox(height: 20),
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
          const SizedBox(height: 16),
          _DriverBanner(
            subtitle: _driverSubtitle,
            loading: _openingDriverMode,
            onTap: _openDriverMode,
          ),
          const SizedBox(height: 16),
          SettingsCard(
            children: [
              SettingsTile(
                icon: Icons.notifications_none_rounded,
                title: 'Notifications',
                onTap: () => _push(const NotificationsSettingsPage()),
              ),
              SettingsTile(
                icon: Icons.shield_rounded,
                title: 'Sécurité',
                onTap: () => _push(const SecurityPage()),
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
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: MooviGradient.card,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: MooviGradient.end),
              const SizedBox(width: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: MooviGradient.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: kMooviInk,
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverBanner extends StatelessWidget {
  const _DriverBanner({
    required this.subtitle,
    required this.loading,
    required this.onTap,
  });

  final String subtitle;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MooviGradient.brownCard,
      borderRadius: BorderRadius.circular(26),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: loading ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 26, 20, 26),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Passer en mode chauffeur',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xD9FFFFFF)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 50,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: loading
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        ),
                      )
                    : const Icon(Icons.trending_up_rounded,
                        color: Colors.white, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
