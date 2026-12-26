import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// Legacy compatibility names mapped onto the centralized design system.
///
/// New and updated screens should read `Theme.of(context).colorScheme` or
/// `context.appColors` rather than these constants. Prefer the ThemeData values
/// so both light and dark modes remain consistent.
class AppTheme {
  const AppTheme._();

  static const Color primaryBlue = AppPalette.primaryBlue;
  static const Color primaryVariant = AppPalette.primaryBlueDark;
  static const Color accentTeal = AppPalette.secondaryTealAccessible;
  static const Color backgroundLight = AppPalette.lightBackground;
  static const Color cardLight = AppPalette.lightSurface;
  static const Color borderSubtle = AppPalette.lightBorder;
  static const Color textMain = AppPalette.lightTextPrimary;
  static const Color textMuted = AppPalette.lightTextSecondary;
  static const Color statusSuccess = AppPalette.success;
  static const Color statusWarning = AppPalette.warning;
  static const Color statusDanger = AppPalette.danger;
  static const Color statusInfo = AppPalette.info;

  static ThemeData lightTheme(String localeCode) => AppDesignSystem.theme(
        Brightness.light,
        fontFamily: localeCode == 'ar' ? 'Cairo' : 'Roboto',
      );
}
