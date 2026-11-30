// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Jetons du NOUVEAU design Moovi (maquettes 21-27, 77-88, 90-116) :
/// fonds blancs unis, orange-rouge comme couleur d'action, cartes pêche,
/// pilules noires, petits libellés en police mono.
///
/// Source unique des couleurs et styles de texte : ne pas redéfinir ces
/// valeurs ailleurs, les importer depuis ce fichier.
class MooviColors2 {
  MooviColors2._();

  // --- Actions / marque
  /// Orange-rouge : boutons principaux, barre d'onglets, retours, titres forts,
  /// « Choisir », badge RECOMMANDÉ, puce active.
  static const Color action = Color(0xFFFF4900);

  /// Orange vif de l'espace chauffeur et du wallet (maquettes 102-116).
  static const Color orange = Color(0xFFFF7A00);

  /// Orange doux : pilule « Où aller ? », champs De / Destination, bouton
  /// profil et bouton recentrer de la carte.
  static const Color soft = Color(0xFFED7849);

  /// Catégorie de véhicule sélectionnée (écran d'offre).
  static const Color selected = Color(0xFFED6731);

  /// Accent : bordures, barres de progression, icône itinéraire.
  static const Color accent = Color(0xFFFD8B00);

  /// Logo « oo » / MOOVI.
  static const Color logo = Color(0xFFFF6B00);

  // --- Surfaces
  static const Color background = Colors.white;
  static const Color peach = Color(0xFFFFEEDF);
  static const Color peachStrong = Color(0xFFFFE4C9);
  static const Color peachCard = Color(0xFFFFEAD8);
  static const Color chipGrey = Color(0xFFF2F4F6);
  static const Color border = Color(0xFFE6E8EB);
  static const Color yellowChip = Color(0xFFFFE7A0);

  // --- Encres
  static const Color ink = Color(0xFF191919);
  static const Color pill = Color(0xFF101010);
  static const Color navy = Color(0xFF0E1824);
  static const Color brown = Color(0xFF452800);
  static const Color textGrey = Color(0xFF7A7F87);

  // --- États
  static const Color success = Color(0xFF1FA45B);
  static const Color danger = Color(0xFFE5322D);
  static const Color dangerSoft = Color(0xFFFFE3E2);
}

/// Styles de texte du nouveau design.
/// - Titres / corps : Poppins (embarquée dans assets/fonts).
/// - Petits libellés en majuscules, puces, identifiants, montants
///   (maquettes 102-116) : police mono (JetBrains Mono via google_fonts).
class MooviText {
  MooviText._();

  static const String family = 'Poppins';

  static const TextStyle title = TextStyle(
    fontFamily: family,
    fontSize: 26,
    fontWeight: FontWeight.w700,
    color: MooviColors2.action,
    height: 1.2,
  );

  static const TextStyle heading = TextStyle(
    fontFamily: family,
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: MooviColors2.ink,
  );

  static const TextStyle body = TextStyle(
    fontFamily: family,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: MooviColors2.ink,
  );

  static const TextStyle muted = TextStyle(
    fontFamily: family,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: MooviColors2.textGrey,
  );

  static const TextStyle button = TextStyle(
    fontFamily: family,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: Colors.white,
    letterSpacing: 0.3,
  );

  /// Police mono (libellés MAJUSCULES, puces, ID, montants).
  static TextStyle mono({
    double fontSize = 11,
    FontWeight fontWeight = FontWeight.w600,
    Color color = MooviColors2.textGrey,
    double letterSpacing = 0.8,
  }) =>
      GoogleFonts.jetBrainsMono(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
      );
}

/// Rayons et ombres communs.
class MooviShape {
  MooviShape._();

  static const double radiusSmall = 12;
  static const double radius = 16;
  static const double radiusLarge = 24;

  static const List<BoxShadow> softShadow = [
    BoxShadow(color: Color(0x14000000), blurRadius: 16, offset: Offset(0, 6)),
  ];
}
