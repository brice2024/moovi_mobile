// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'moovi_tokens.dart';

/// Thème global du nouveau design (maquettes 21-27, 77-116) : fonds blancs
/// unis, police Poppins, orange-rouge [MooviColors2.action] pour les actions.
///
/// Les champs de saisie sont lisibles sur fond blanc : titres sombres, fond
/// blanc, bordure gris clair, bordure orange-rouge au focus. (L'ancien thème
/// remplissait les champs en orange avec des titres blancs, invisibles sur
/// les fenêtres et écrans blancs.)
class AppTheme {
  AppTheme._();

  static final ThemeData lightTheme = _build();

  static const _ink = MooviColors2.ink;
  static const _action = MooviColors2.action;
  static const _grey = MooviColors2.textGrey;
  static const _hint = Color(0xFFA9AEB5);

  static final _buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
  );

  static const _buttonPadding =
      EdgeInsets.symmetric(horizontal: 20, vertical: 14);

  static const _buttonText = TextStyle(
    fontFamily: MooviText.family,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
  );

  static ThemeData _build() {
    const scheme = ColorScheme.light(
      primary: _action,
      onPrimary: Colors.white,
      primaryContainer: MooviColors2.peach,
      onPrimaryContainer: MooviColors2.brown,
      secondary: MooviColors2.orange,
      onSecondary: Colors.white,
      secondaryContainer: MooviColors2.peachStrong,
      onSecondaryContainer: MooviColors2.brown,
      tertiary: MooviColors2.accent,
      onTertiary: Colors.white,
      surface: Colors.white,
      onSurface: _ink,
      onSurfaceVariant: _grey,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Colors.white,
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Colors.white,
      surfaceContainerHighest: MooviColors2.chipGrey,
      surfaceTint: Colors.transparent,
      outline: MooviColors2.border,
      outlineVariant: MooviColors2.border,
      error: MooviColors2.danger,
      onError: Colors.white,
      errorContainer: MooviColors2.dangerSoft,
      onErrorContainer: MooviColors2.danger,
      inverseSurface: MooviColors2.pill,
      onInverseSurface: Colors.white,
      inversePrimary: MooviColors2.orange,
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: MooviText.family,
      colorScheme: scheme,
      primaryColor: _action,
      scaffoldBackgroundColor: MooviColors2.background,
      canvasColor: Colors.white,
      dividerColor: MooviColors2.border,
      splashColor: _action.withValues(alpha: 0.08),
      highlightColor: _action.withValues(alpha: 0.05),

      textTheme: const TextTheme(
        displayLarge: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        displayMedium: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        displaySmall: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        headlineLarge: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        headlineMedium: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        headlineSmall: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        titleLarge: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(color: _ink, fontWeight: FontWeight.w600),
        titleSmall: TextStyle(color: _ink, fontWeight: FontWeight.w600),
        bodyLarge: TextStyle(color: _ink),
        bodyMedium: TextStyle(color: _ink),
        bodySmall: TextStyle(color: _grey),
        labelLarge: TextStyle(fontWeight: FontWeight.w600),
      ),

      iconTheme: const IconThemeData(color: _ink),

      appBarTheme: const AppBarThemeData(
        backgroundColor: Colors.white,
        foregroundColor: _ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        iconTheme: IconThemeData(color: _ink),
        titleTextStyle: TextStyle(
          fontFamily: MooviText.family,
          color: _ink,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),

      // --- Boutons : orange-rouge plein, rayon 12.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _action,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _action.withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: _buttonShape,
          padding: _buttonPadding,
          textStyle: _buttonText,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _action,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _action.withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white,
          shape: _buttonShape,
          padding: _buttonPadding,
          textStyle: _buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: _action,
          side: const BorderSide(color: _action, width: 1.2),
          shape: _buttonShape,
          padding: _buttonPadding,
          textStyle: _buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: _action,
          textStyle: const TextStyle(
            fontFamily: MooviText.family,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: _action,
        foregroundColor: Colors.white,
      ),

      // --- Champs : fond blanc (transparent sur les pages blanches), bordure
      // gris clair, focus orange-rouge, erreur rouge.
      //
      // Seule [border] est définie : Material 3 en déduit la couleur selon
      // l'état (colorScheme.outline / primary / error). Définir ici
      // enabledBorder ou focusedBorder écraserait les champs qui demandent
      // `border: InputBorder.none` (montants, champs posés sur une carte).
      inputDecorationTheme: InputDecorationThemeData(
        filled: false,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        hintStyle: const TextStyle(color: _hint, fontSize: 15),
        labelStyle: const TextStyle(color: _grey, fontSize: 15),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
          final color = states.contains(WidgetState.error)
              ? MooviColors2.danger
              : states.contains(WidgetState.focused)
                  ? _action
                  : _ink;
          return TextStyle(color: color, fontWeight: FontWeight.w600);
        }),
        helperStyle: const TextStyle(color: _grey, fontSize: 12),
        errorStyle: const TextStyle(color: MooviColors2.danger, fontSize: 12),
        prefixIconColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.focused) ? _action : _grey),
        suffixIconColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.focused) ? _action : _grey),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
        ),
      ),

      textSelectionTheme: TextSelectionThemeData(
        cursorColor: _action,
        selectionColor: _action.withValues(alpha: 0.25),
        selectionHandleColor: _action,
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? _action : Colors.white),
        checkColor: const WidgetStatePropertyAll(Colors.white),
        side: const BorderSide(color: _action, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? _action : _grey),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? _action
                : MooviColors2.border),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: _action,
        linearTrackColor: MooviColors2.peach,
        circularTrackColor: Colors.transparent,
      ),
      dividerTheme: const DividerThemeData(
        color: MooviColors2.border,
        thickness: 1,
        space: 1,
      ),

      // --- Surfaces
      cardTheme: CardThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: Colors.black12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MooviShape.radius),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
        ),
        titleTextStyle: const TextStyle(
          fontFamily: MooviText.family,
          color: _ink,
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: const TextStyle(
          fontFamily: MooviText.family,
          color: _grey,
          fontSize: 14,
          height: 1.45,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        modalBackgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: MooviColors2.border,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
              top: Radius.circular(MooviShape.radiusLarge)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: MooviColors2.pill,
        actionTextColor: MooviColors2.orange,
        closeIconColor: Colors.white,
        elevation: 4,
        contentTextStyle: const TextStyle(
          fontFamily: MooviText.family,
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: _ink,
        textColor: _ink,
      ),

      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: _action,
        selectedItemColor: Colors.white,
        unselectedItemColor: Colors.white,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
    );
  }
}
