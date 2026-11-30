// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/moovi_tokens.dart';

/// « Tirer pour rafraîchir » aux couleurs de Moovi (pages principales).
///
/// [child] doit défiler : une liste avec [AlwaysScrollableScrollPhysics], ou
/// un contenu fixe enveloppé dans [RefreshableFill].
class MooviRefresh extends StatelessWidget {
  const MooviRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.color = MooviColors2.action,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// Couleur de l'indicateur (orange-rouge par défaut).
  final Color color;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: color,
      backgroundColor: Colors.white,
      child: child,
    );
  }
}

/// Rend un contenu qui ne défile pas (chargement, liste vide, erreur)
/// compatible avec [MooviRefresh] : il occupe toute la hauteur et peut être tiré.
class RefreshableFill extends StatelessWidget {
  const RefreshableFill({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: child,
        ),
      ),
    );
  }
}
