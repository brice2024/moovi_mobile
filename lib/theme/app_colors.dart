// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Couleurs de l'ANCIEN design, conservées pour les écrans pas encore migrés
/// (et le splash, déjà conforme, qui utilise [primary]).
///
/// Pour tout nouveau code, utiliser [MooviColors2], [MooviText] et
/// [MooviShape] de `lib/theme/moovi_tokens.dart`.
class AppColors {
  static const Color primary = Color(0xFFFF6B00);
  static const Color primaryDark = Color(0xFF8C4A00);
  static const Color darkBrown = Color(0xFF452800);

  static const Color background = Color(0xFF111111);
  static const Color darkBlue = Color(0xFF0E1824);

  static const Color surface = Color(0xFF1C1C1C);
  static const Color surfaceVariant = Color(0xFF252525);

  static const Color cream = Color(0xFFFFE4C9);
  static const Color yellow = Color(0xFFFFD709);

  static const Color grey = Color(0xFF6E6E6E);
  static const Color white = Color(0xFFFFFFFF);
  static const Color inputBorder = Color(0xFF2E2E2E);
  static const Color divider = Color(0xFF2A2A2A);

  static const Color error = Color(0xFFFF4444);
  static const Color success = Color(0xFF4CAF50);
}
