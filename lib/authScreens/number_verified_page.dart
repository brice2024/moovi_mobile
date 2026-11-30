import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/services/auth.dart';
import 'package:moovi/services/session.dart';
import 'package:moovi/theme/moovi_tokens.dart';
import 'package:moovi/widgets/animations/fade_slide_in.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

/// « Numéro de téléphone vérifié » (maquette 27), affiché juste après une
/// connexion réussie (code OTP ou, temporairement, numéro seul).
///
/// C'est l'[AuthWrapper] qui l'affiche, à la place de l'accueil, dès que la
/// session passe de « déconnecté » à « connecté » : la page ne lutte donc pas
/// avec la bascule automatique vers l'accueil, elle en fait partie. Après
/// [duration], elle demande le nom si le compte n'en a pas encore
/// ([showNameDialog]), puis appelle [onDone] (l'AuthWrapper affiche alors
/// l'accueil).
class NumberVerifiedPage extends StatefulWidget {
  const NumberVerifiedPage({
    super.key,
    required this.onDone,
    this.duration = const Duration(milliseconds: 1600),
  });

  final VoidCallback onDone;
  final Duration duration;

  @override
  State<NumberVerifiedPage> createState() => _NumberVerifiedPageState();
}

class _NumberVerifiedPageState extends State<NumberVerifiedPage> {
  Timer? _timer;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _finish);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _finish() async {
    if (!mounted || _finishing) return;
    _finishing = true;
    // Nouveau compte sans nom : le demander avant d'ouvrir l'accueil (il est
    // affiché aux chauffeurs et aux passagers).
    final user = AppSession.instance.currentUser;
    if (user != null && user.firstName.trim().isEmpty) {
      await showNameDialog(context);
      if (!mounted) return;
    }
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: PopScope(
        // Simple transition de ~1,5 s : le retour ne doit pas fermer l'app.
        canPop: false,
        child: Scaffold(
          backgroundColor: MooviColors2.background,
          body: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 4),
                const Center(child: MooviLogo()),
                Expanded(
                  child: Align(
                    alignment: const Alignment(0, -0.25),
                    child: FadeSlideIn(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Numéro de téléphone vérifié',
                              textAlign: TextAlign.center,
                              style: MooviText.heading.copyWith(
                                color: MooviColors2.action,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Vous serez redirigé vers la page principale '
                              'dans quelques instants',
                              textAlign: TextAlign.center,
                              style: MooviText.body.copyWith(
                                color: MooviColors2.action,
                                fontSize: 15,
                                fontWeight: FontWeight.w300,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ouvre la fenêtre « Bienvenue » (prénom obligatoire, nom facultatif) pour
/// un compte qui n'a pas encore de nom.
Future<void> showNameDialog(BuildContext context) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _NameDialog(),
    );

/// Les champs appartiennent à ce widget et sont libérés dans [dispose], une
/// fois la fenêtre réellement retirée (après son animation de fermeture).
class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_first.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez au moins votre prénom.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AuthService.instance
          .updateName(firstName: _first.text, lastName: _last.text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = errorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: MooviLogo(width: 120)),
            const SizedBox(height: 8),
            Text(
              'Bienvenue sur Moovi',
              textAlign: TextAlign.center,
              style: MooviText.heading.copyWith(color: MooviColors2.action),
            ),
            const SizedBox(height: 8),
            const Text(
              'Comment vous appelez-vous ? Votre nom est affiché à votre '
              'chauffeur.',
              textAlign: TextAlign.center,
              style: MooviText.muted,
            ),
            const SizedBox(height: 22),
            TextField(
              controller: _first,
              enabled: !_saving,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              style: MooviText.body.copyWith(fontSize: 16),
              decoration: const InputDecoration(
                labelText: 'Prénom',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _last,
              enabled: !_saving,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              style: MooviText.body.copyWith(fontSize: 16),
              decoration: const InputDecoration(
                labelText: 'Nom (facultatif)',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: MooviText.muted.copyWith(color: MooviColors2.danger),
                ),
              ),
            const SizedBox(height: 22),
            MooviPrimaryButton(
              label: 'Continuer',
              loading: _saving,
              onPressed: _save,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: MooviColors2.textGrey,
              ),
              child: const Text('Plus tard'),
            ),
          ],
        ),
      ),
    );
  }
}
