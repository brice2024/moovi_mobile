import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';


/// Avatar rond avec anneau orange et petit badge (crayon / appareil photo).
/// Priorité d'affichage : [file] (aperçu local) > [imageUrl] > icône par défaut.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    this.size = 100,
    this.imageUrl,
    this.file,
    this.badgeIcon = Icons.edit_rounded,
    this.onTap,
    this.ringColor = AppColors.primary,
    this.badgeColor = AppColors.primary,
    this.badgeIconColor = Colors.white,
  });

  /// Couleur de l'anneau autour de la photo.
  final Color ringColor;

  /// Couleurs du petit badge (fond / icône).
  final Color badgeColor;
  final Color badgeIconColor;

  final double size;
  final String? imageUrl;
  final File? file;
  final IconData badgeIcon;

  /// Appelé au clic sur l'avatar ou sur le badge.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final badgeSize = size * 0.28;

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: ringColor, width: 3),
              ),
              child: Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                ),
                padding: const EdgeInsets.all(2),
                child: ClipOval(child: _image()),
              ),
            ),
            if (onTap != null)
              Positioned(
                right: size * 0.02,
                bottom: size * 0.02,
                child: Container(
                  width: badgeSize,
                  height: badgeSize,
                  decoration: BoxDecoration(
                    color: badgeColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.15),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(badgeIcon, size: badgeSize * 0.5, color: badgeIconColor),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _image() {
    if (file != null) {
      return Image.file(file!, fit: BoxFit.cover, width: double.infinity, height: double.infinity);
    }
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return Image.network(
        imageUrl!,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => _placeholder(),
        // Apparition en fondu une fois la photo téléchargée.
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            wasSynchronouslyLoaded
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 250),
                    child: child,
                  ),
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _loading(progress),
      );
    }
    return _placeholder();
  }

  /// Loader affiché pendant le téléchargement de la photo (progression réelle
  /// quand la taille du fichier est connue).
  Widget _loading(ImageChunkEvent progress) {
    final total = progress.expectedTotalBytes;
    return Container(
      color: AppColors.cream.withValues(alpha: 0.6),
      alignment: Alignment.center,
      child: SizedBox(
        width: size * 0.32,
        height: size * 0.32,
        child: CircularProgressIndicator(
          strokeWidth: 3,
          color: ringColor == Colors.white ? AppColors.primary : ringColor,
          value: total != null && total > 0
              ? progress.cumulativeBytesLoaded / total
              : null,
        ),
      ),
    );
  }

  Widget _placeholder() => Container(
        color: AppColors.cream.withValues(alpha: 0.6),
        child: Icon(Icons.person_rounded, size: size * 0.5, color: AppColors.primary),
      );
}
