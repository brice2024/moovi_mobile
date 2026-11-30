// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../theme/moovi_tokens.dart';
import '../../widgets/moovi_scaffold.dart' show MooviHeader;

/// Brun foncé des textes et icônes des cartes de réglages (maquettes 93-94).
const Color kMooviInk = MooviColors2.brown;

/// Carte blanche bordée regroupant des lignes de réglages (maquette 93).
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(const Divider(height: 1, thickness: 1, color: Color(0xFFF2EEEA)));
      }
      rows.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: MooviColors2.border),
        boxShadow: MooviShape.softShadow,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      child: Column(children: rows),
    );
  }
}

/// Petit carré pêche contenant une icône brune.
class SettingsIconBox extends StatelessWidget {
  const SettingsIconBox({super.key, required this.icon, this.color = kMooviInk});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: MooviColors2.peach,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 22, color: color),
    );
  }
}

/// Ligne de réglage : icône, titre, texte optionnel à droite et chevron.
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.onTap,
    this.showChevron = true,
    this.titleColor = kMooviInk,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final Color titleColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SettingsIconBox(icon: icon, color: titleColor),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: MooviText.family,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: titleColor,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: const TextStyle(fontSize: 12.5, color: MooviColors2.textGrey),
                    ),
                  ],
                ],
              ),
            ),
            if (trailingText != null) ...[
              Text(
                trailingText!,
                style: TextStyle(fontSize: 13.5, color: kMooviInk.withValues(alpha: 0.85)),
              ),
              const SizedBox(width: 4),
            ],
            if (trailing != null) trailing!,
            if (showChevron && trailing == null)
              Icon(Icons.chevron_right_rounded,
                  size: 24, color: kMooviInk.withValues(alpha: 0.6)),
          ],
        ),
      ),
    );
  }
}

/// Indicateur de chargement des pages blanches.
class SettingsLoader extends StatelessWidget {
  const SettingsLoader({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator(color: MooviColors2.action)),
      );
}

/// Squelette commun des pages de réglages : fond blanc, en-tête (retour rond
/// orange + titre centré), contenu défilant.
class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            MooviHeader(title: title, trailing: trailing),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                children: [
                  if (subtitle != null) ...[
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: MooviColors2.textGrey,
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Texte d'information sur fond blanc (état vide, erreur).
class SettingsMessage extends StatelessWidget {
  const SettingsMessage({super.key, required this.text, this.icon, this.onRetry});

  final String text;
  final IconData? icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
      child: Column(children: [
        if (icon != null) ...[
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(color: MooviColors2.peach, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: MooviColors2.action),
          ),
          const SizedBox(height: 14),
        ],
        Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14.5, height: 1.4, color: MooviColors2.ink)),
        if (onRetry != null)
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(foregroundColor: MooviColors2.action),
            child: const Text('Réessayer', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
      ]),
    );
  }
}
