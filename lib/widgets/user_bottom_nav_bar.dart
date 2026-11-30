// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/theme/moovi_tokens.dart';

/// Hauteur de la barre (hors zone de sécurité du bas). Les pages affichées
/// derrière la barre ajoutent cette valeur à leur marge basse.
const double kMooviNavBarHeight = 78;

/// Marge à laisser en bas d'une page affichée sous la barre d'onglets.
double mooviNavBarInset(BuildContext context) =>
    MediaQuery.of(context).padding.bottom + kMooviNavBarHeight + 16;

/// Un onglet de la barre du bas.
class MooviNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const MooviNavItem(this.icon, this.activeIcon, this.label);

  static const home = MooviNavItem(
      Icons.directions_car_outlined, Icons.directions_car, 'ACCUEIL');
  static const rides =
      MooviNavItem(Icons.history_rounded, Icons.history_rounded, 'COURSES');
  static const wallet =
      MooviNavItem(Icons.payments_outlined, Icons.payments_rounded, 'SOLDE');
  static const profile = MooviNavItem(
      Icons.person_outline_rounded, Icons.person_rounded, 'PROFIL');

  /// Client (non chauffeur) : Accueil, Courses, Profil.
  static const List<MooviNavItem> clientTabs = [home, rides, profile];

  /// Chauffeur inscrit : Accueil, Courses, Solde, Profil.
  static const List<MooviNavItem> driverTabs = [home, rides, wallet, profile];
}

/// Barre d'onglets du bas (maquettes 77, 92-94) : fond orange-rouge, coins
/// hauts arrondis ; onglet actif = pilule blanche avec icône et libellé
/// orange-rouge ; onglets inactifs en blanc.
///
/// [items] vaut [MooviNavItem.clientTabs] par défaut ; [selectedIndex] est
/// l'indice dans [items].
class CustomNavbar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onItemSelected;
  final List<MooviNavItem> items;

  const CustomNavbar({
    super.key,
    required this.selectedIndex,
    required this.onItemSelected,
    this.items = MooviNavItem.clientTabs,
  });

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      height: kMooviNavBarHeight + bottom,
      padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottom),
      decoration: BoxDecoration(
        color: MooviColors2.action,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(child: _navItem(items[i], i == selectedIndex, i)),
        ],
      ),
    );
  }

  Widget _navItem(MooviNavItem item, bool isSelected, int index) {
    final color = isSelected ? MooviColors2.action : Colors.white;

    return Semantics(
      button: true,
      selected: isSelected,
      label: item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onItemSelected(index),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minWidth: 70),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isSelected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.max,
              children: [
                Icon(isSelected ? item.activeIcon : item.icon,
                    size: 22, color: color),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    item.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: MooviText.family,
                      color: color,
                      fontSize: 10.5,
                      letterSpacing: 0.4,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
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
