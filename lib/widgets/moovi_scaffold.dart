// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/theme/moovi_tokens.dart';

/// ANCIENNES couleurs du dégradé, conservées pour que les écrans pas encore
/// migrés compilent. Le nouveau design n'a plus de dégradé : utiliser
/// [MooviColors2] (`lib/theme/moovi_tokens.dart`).
///
/// [end], employé comme couleur d'accent, suit désormais l'orange-rouge
/// d'action ; [start] et [background] ne servent plus de fond d'écran.
class MooviGradient {
  static const Color start = Color(0xFFA9560B);
  static const Color end = MooviColors2.action;

  static const LinearGradient background = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [start, end],
  );

  /// Crème des cartes.
  static const Color card = Color(0xFFFFE9D6);
  static const Color cardStrong = Color(0xFFFFF4EA);
  static const Color brownCard = Color(0xFF7A3E05);
}

/// Fond d'écran du nouveau design : blanc uni (le nom est conservé pour les
/// écrans existants). Les textes et icônes sans couleur explicite passent en
/// encre sombre pour rester lisibles.
class MooviGradientBackground extends StatelessWidget {
  final Widget child;
  const MooviGradientBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: MooviColors2.background,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: MooviColors2.ink),
        child: IconTheme.merge(
          data: const IconThemeData(color: MooviColors2.ink),
          child: child,
        ),
      ),
    );
  }
}

/// En-tête du nouveau design (maquettes 25-26) : bouton retour rond
/// orange-rouge à gauche, titre orange-rouge centré, action facultative à
/// droite. Plus de texte « MOOVI » au-dessus.
class MooviHeader extends StatelessWidget {
  final String? title;
  final VoidCallback? onBack;
  final bool showBack;

  /// Conservé pour compatibilité : le nouveau design n'affiche plus de logo
  /// dans l'en-tête (utiliser [MooviLogo] dans la page si besoin).
  final bool showLogo;
  final Widget? trailing;

  const MooviHeader({
    super.key,
    this.title,
    this.onBack,
    this.showBack = true,
    this.showLogo = true,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final hasBack = showBack && (onBack != null || canPop);
    if (!hasBack && title == null && trailing == null) {
      return const SizedBox(height: 8);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: SizedBox(
        height: 44,
        child: NavigationToolbar(
          centerMiddle: true,
          middleSpacing: 12,
          leading: hasBack
              ? Center(
                  child: MooviBackButton(
                    onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                  ),
                )
              : null,
          middle: title == null
              ? null
              : Text(
                  title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: MooviText.family,
                    color: MooviColors2.action,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
          trailing: trailing,
        ),
      ),
    );
  }
}

/// Logo « MOOVI » orange (en haut des écrans d'authentification).
class MooviLogo extends StatelessWidget {
  final double width;
  const MooviLogo({super.key, this.width = 190});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/icon/MooviOrange.png',
      width: width,
      fit: BoxFit.contain,
      semanticLabel: 'Moovi',
    );
  }
}

/// Bouton retour rond orange-rouge avec chevron blanc (maquettes 25-26).
class MooviBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final double size;
  const MooviBackButton({super.key, this.onPressed, this.size = 34});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Retour',
      child: Material(
        color: MooviColors2.action,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed ?? () => Navigator.of(context).maybePop(),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              Icons.chevron_left_rounded,
              color: Colors.white,
              size: size * 0.7,
            ),
          ),
        ),
      ),
    );
  }
}

/// Bouton principal pleine largeur orange-rouge, rayon 12 (maquette 24).
/// Désactivé quand [onPressed] est null ; [loading] affiche un indicateur et
/// ignore les appuis.
class MooviPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final double height;

  const MooviPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.icon,
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    final tap = onPressed;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: FilledButton(
        onPressed: tap == null ? null : (loading ? () {} : tap),
        style: FilledButton.styleFrom(
          backgroundColor: MooviColors2.action,
          foregroundColor: Colors.white,
          disabledBackgroundColor: MooviColors2.action.withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
          ),
          textStyle: MooviText.button.copyWith(fontWeight: FontWeight.w600),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Colors.white,
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (icon != null) ...[
                    const SizedBox(width: 8),
                    Icon(icon, size: 20),
                  ],
                ],
              ),
      ),
    );
  }
}
