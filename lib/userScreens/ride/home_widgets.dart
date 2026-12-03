// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../theme/moovi_tokens.dart';
import 'ride_style.dart';

/// Barre du haut de l'accueil (maquette 77) : pilule orange douce
/// « Où aller ? » contenant la puce grise « Maintenant » (planification), et
/// bouton profil carré orange.
class HomeSearchBar extends StatelessWidget {
  const HomeSearchBar({
    super.key,
    required this.onSearchTap,
    required this.onScheduleTap,
    required this.scheduleLabel,
    this.onProfileTap,
  });

  final VoidCallback onSearchTap;
  final VoidCallback onScheduleTap;
  final String scheduleLabel;
  final VoidCallback? onProfileTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Material(
            color: MooviColors2.soft,
            elevation: 5,
            shadowColor: Colors.black.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              onTap: onSearchTap,
              child: SizedBox(
                height: 54,
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    const Icon(Icons.near_me_outlined,
                        color: Colors.white, size: 19),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Où aller ?',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(5),
                      child: Material(
                        color: const Color(0xFFEDEDED),
                        borderRadius: BorderRadius.circular(22),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(22),
                          onTap: onScheduleTap,
                          child: Container(
                            height: 44,
                            constraints: const BoxConstraints(maxWidth: 176),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.watch_later_rounded,
                                    color: MooviColors2.action, size: 18),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    scheduleLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: MooviColors2.action,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                const Icon(Icons.keyboard_arrow_down_rounded,
                                    color: MooviColors2.action, size: 18),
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
        ),
        const SizedBox(width: 10),
        MapSquareButton(
          icon: Icons.person_outline_rounded,
          tooltip: 'Profil',
          onTap: onProfileTap,
          size: 50,
        ),
      ],
    );
  }
}

/// Bouton carré arrondi orange doux posé sur la carte (profil, recentrer).
class MapSquareButton extends StatelessWidget {
  const MapSquareButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.size = 50,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: MooviColors2.soft,
      elevation: 5,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(MooviShape.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(MooviShape.radius),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: Colors.white, size: size * 0.56),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Puce « Course prévue le 01/12 à 08:30 » : prochaine course programmée
/// (`scheduledRide` de `GET /api/rides/active`), affichée sur l'accueil.
class ScheduledRideChip extends StatelessWidget {
  const ScheduledRideChip({super.key, required this.at, this.onTap});

  final DateTime at;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.event_available_rounded,
                  color: MooviColors2.action, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Course prévue le ${formatDayMonthHour(at)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: MooviColors2.brown,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded,
                    color: MooviColors2.textGrey, size: 18),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Mode « choisir un point sur la carte » : viseur central + confirmation.
class MapPickOverlay extends StatelessWidget {
  const MapPickOverlay({
    super.key,
    required this.title,
    required this.addressLabel,
    required this.loading,
    required this.onConfirm,
    required this.onCancel,
    this.bottomInset = 0,
    this.outsideServiceArea = false,
  });

  final String title;
  final String addressLabel;
  final bool loading;

  /// Point hors de la zone de service : libellé en rouge, confirmation
  /// impossible.
  final bool outsideServiceArea;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Stack(
      children: [
        // Viseur : la pointe de l'épingle est au centre exact de la carte.
        IgnorePointer(
          child: Center(
            child: Transform.translate(
              offset: const Offset(0, -22),
              child: const Icon(Icons.location_on_rounded,
                  size: 46, color: MooviColors2.action),
            ),
          ),
        ),
        IgnorePointer(
          child: Center(
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: MooviColors2.action, width: 2),
              ),
            ),
          ),
        ),
        Positioned(
          top: top + 12,
          left: 16,
          right: 16,
          child: Material(
            color: Colors.white,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
              child: Row(
                children: [
                  IconButton(
                    onPressed: onCancel,
                    tooltip: 'Retour',
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: MooviColors2.action),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: MooviColors2.textGrey,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          loading ? 'Recherche de l\'adresse…' : addressLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                loading ? FontWeight.w400 : FontWeight.w600,
                            color: loading
                                ? MooviColors2.textGrey
                                : outsideServiceArea
                                    ? MooviColors2.danger
                                    : MooviColors2.brown,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: bottomInset + 8,
          child: SizedBox(
            height: 56,
            child: ElevatedButton.icon(
              onPressed: loading || outsideServiceArea ? null : onConfirm,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Confirmer ce point', style: MooviText.button),
              style: ElevatedButton.styleFrom(
                backgroundColor: MooviColors2.action,
                foregroundColor: Colors.white,
                disabledBackgroundColor:
                    MooviColors2.action.withValues(alpha: 0.45),
                disabledForegroundColor: Colors.white,
                shape: const StadiumBorder(),
                elevation: 4,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
