import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/authScreens/number_verified_page.dart';
import 'package:moovi/authScreens/sign_or_login.dart';
import 'package:moovi/userScreens/pages_manager.dart';
import 'services/auth.dart';
import 'services/session.dart';
import 'widgets/in_app_notifications.dart';

/// Affiche l'accueil si une session API est active, sinon l'écran de connexion.
/// La session est restaurée dans `main()` avant le premier affichage ; cet
/// écran est ouvert par le splash (`SplashScreen`).
///
/// Juste après une connexion depuis les écrans d'authentification (session
/// « déconnecté » → « connecté » et [AuthService.consumeFreshLogin]), il
/// affiche d'abord « Numéro de téléphone vérifié » (maquette 27, fond blanc et
/// logo orange) : ~1,5 s, nom demandé si le compte n'en a pas, puis fondu vers
/// l'accueil. La transition fait donc partie de la bascule automatique au lieu
/// de lutter contre elle, quel que soit le mode de connexion (OTP ou numéro
/// seul).
class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  late StreamSubscription<AppUser?> _sub;
  AppUser? _user = AppSession.instance.currentUser;

  /// Vrai entre la connexion et l'ouverture de l'accueil.
  bool _justSignedIn = false;

  @override
  void initState() {
    super.initState();
    // Application ouverte par une notification : l'écran demandé peut
    // maintenant s'empiler au-dessus de l'accueil.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => InAppNotifications.instance.markReady());
    _sub = AppSession.instance.changes.listen((user) {
      if (!mounted) return;
      final loggedOut = _user != null && user == null;
      // « Numéro vérifié » uniquement après une connexion lancée depuis les
      // écrans d'authentification : un `setUser` tardif de la restauration
      // de session (refreshProfile après son délai) n'est pas une connexion.
      final freshLogin =
          user != null && AuthService.instance.consumeFreshLogin();
      final signedIn = _user == null && user != null && freshLogin;
      setState(() {
        _user = user;
        if (signedIn) _justSignedIn = true;
        if (loggedOut) _justSignedIn = false;
      });
      if (loggedOut) {
        // Ferme les écrans empilés (mode chauffeur, profil…) après déconnexion.
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  void _openHome() {
    if (mounted && _justSignedIn) setState(() => _justSignedIn = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_user == null) return const Signorlogin();
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: _justSignedIn
          ? NumberVerifiedPage(
              key: const ValueKey('number-verified'),
              onDone: _openHome,
            )
          : const Pagesmanager(key: ValueKey('home')),
    );
  }
}
