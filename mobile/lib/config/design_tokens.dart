import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Raw brand palette for the Modern Premium Business ERP identity.
///
/// Screens should consume semantic roles from [AppSemanticColors] or
/// [ColorScheme] rather than these raw colors directly.
class AppPalette {
  const AppPalette._();

  // Brand identity.
  static const Color primaryBlue = Color(0xFF2457A7);
  static const Color primaryBlueDark = Color(0xFF173F7C);
  static const Color secondaryTeal = Color(0xFF0F8B8D);
  // Slightly deepened for 4.5:1 text/button contrast on light surfaces.
  static const Color secondaryTealAccessible = Color(0xFF0B7779);
  static const Color accentGold = Color(0xFFE5A000);
  // Accessible gold foreground for text/icons on light surfaces.
  static const Color accentGoldAccessible = Color(0xFF8B5E00);

  // Light surfaces and text.
  static const Color lightBackground = Color(0xFFF2F6FC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightElevated = Color(0xFFEAF0F8);
  static const Color lightTextPrimary = Color(0xFF182538);
  // Slightly deepened from #64748B to keep >= 4.5:1 on elevated/background.
  static const Color lightTextSecondary = Color(0xFF5A6B80);
  static const Color lightBorder = Color(0xFFDCE5EF);

  // Dark surfaces and text.
  static const Color darkBackground = Color(0xFF101B2B);
  static const Color darkSurface = Color(0xFF18283B);
  static const Color darkElevated = Color(0xFF21364D);
  static const Color darkPrimary = Color(0xFF76A9FF);
  static const Color darkOnPrimary = Color(0xFF0B1F3A);
  static const Color darkSecondary = Color(0xFF55C7BE);
  static const Color darkOnSecondary = Color(0xFF052B2A);
  static const Color darkAccent = Color(0xFFF2B84B);
  static const Color darkOnAccent = Color(0xFF2A1B00);
  static const Color darkTextPrimary = Color(0xFFF1F5FB);
  static const Color darkTextSecondary = Color(0xFFC0CCDA);
  static const Color darkBorder = Color(0xFF34485F);

  // Status colors.
  static const Color success = Color(0xFF147A3D);
  static const Color warning = Color(0xFF9A5B00);
  static const Color danger = Color(0xFFB42318);
  static const Color info = Color(0xFF1D4ED8);

  // Legacy names preserved for compatibility with existing imports.
  static const Color graphite = darkSurface;
  static const Color deepNavy = primaryBlue;
  static const Color secondaryNavy = darkElevated;
  static const Color electricCyan = secondaryTealAccessible;
  static const Color lightCyan = lightElevated;
  static const Color white = lightSurface;
  static const Color primaryText = lightTextPrimary;
  static const Color secondaryText = lightTextSecondary;
  static const Color border = lightBorder;
}

/// Semantic color roles for one brightness.
///
/// Standard roles are mapped into the [ColorScheme] in [AppDesignSystem].
/// Extension roles such as success/warning/info/accent are accessed through
/// [AppSemanticColors.of] or `context.appColors`.
@immutable
class AppSemanticColors {
  const AppSemanticColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.secondary,
    required this.onSecondary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.divider,
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.error,
    required this.onError,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.info,
    required this.onInfo,
    required this.infoContainer,
    required this.onInfoContainer,
    required this.disabled,
    required this.focus,
    required this.selection,
  });

  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color secondary;
  final Color onSecondary;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color accent;
  final Color onAccent;
  final Color accentText;
  final Color accentContainer;
  final Color onAccentContainer;
  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color divider;
  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color onWarningContainer;
  final Color error;
  final Color onError;
  final Color errorContainer;
  final Color onErrorContainer;
  final Color info;
  final Color onInfo;
  final Color infoContainer;
  final Color onInfoContainer;
  final Color disabled;
  final Color focus;
  final Color selection;

  static const AppSemanticColors light = AppSemanticColors(
    primary: AppPalette.primaryBlue,
    onPrimary: AppPalette.lightSurface,
    primaryContainer: Color(0xFFDCE8FF),
    onPrimaryContainer: Color(0xFF123566),
    secondary: AppPalette.secondaryTealAccessible,
    onSecondary: AppPalette.lightSurface,
    secondaryContainer: Color(0xFFD5F4F2),
    onSecondaryContainer: Color(0xFF064747),
    accent: AppPalette.accentGold,
    onAccent: AppPalette.lightTextPrimary,
    accentText: AppPalette.accentGoldAccessible,
    accentContainer: Color(0xFFFFF0CC),
    onAccentContainer: Color(0xFF4A3100),
    background: AppPalette.lightBackground,
    surface: AppPalette.lightSurface,
    surfaceAlt: AppPalette.lightElevated,
    textPrimary: AppPalette.lightTextPrimary,
    textSecondary: AppPalette.lightTextSecondary,
    border: AppPalette.lightBorder,
    divider: AppPalette.lightBorder,
    success: AppPalette.success,
    onSuccess: AppPalette.lightSurface,
    successContainer: Color(0xFFE4F5EA),
    onSuccessContainer: Color(0xFF0B4A25),
    warning: AppPalette.warning,
    onWarning: AppPalette.lightSurface,
    warningContainer: Color(0xFFFFF3D6),
    onWarningContainer: Color(0xFF5A3600),
    error: AppPalette.danger,
    onError: AppPalette.lightSurface,
    errorContainer: Color(0xFFFDECEA),
    onErrorContainer: Color(0xFF7A1B12),
    info: AppPalette.info,
    onInfo: AppPalette.lightSurface,
    infoContainer: Color(0xFFE5EEFF),
    onInfoContainer: Color(0xFF143A7A),
    disabled: Color(0xFF7B8A9E),
    focus: AppPalette.primaryBlue,
    selection: Color(0x242457A7),
  );

  static const AppSemanticColors dark = AppSemanticColors(
    primary: AppPalette.darkPrimary,
    onPrimary: AppPalette.darkOnPrimary,
    primaryContainer: Color(0xFF1E3A5F),
    onPrimaryContainer: Color(0xFFD9E8FF),
    secondary: AppPalette.darkSecondary,
    onSecondary: AppPalette.darkOnSecondary,
    secondaryContainer: Color(0xFF123F42),
    onSecondaryContainer: Color(0xFFC8F5F1),
    accent: AppPalette.darkAccent,
    onAccent: AppPalette.darkOnAccent,
    accentText: AppPalette.darkAccent,
    accentContainer: Color(0xFF4A3510),
    onAccentContainer: Color(0xFFFFE3A3),
    background: AppPalette.darkBackground,
    surface: AppPalette.darkSurface,
    surfaceAlt: AppPalette.darkElevated,
    textPrimary: AppPalette.darkTextPrimary,
    textSecondary: AppPalette.darkTextSecondary,
    border: AppPalette.darkBorder,
    divider: AppPalette.darkBorder,
    success: Color(0xFF4ADE80),
    onSuccess: Color(0xFF062A13),
    successContainer: Color(0xFF143D27),
    onSuccessContainer: Color(0xFFB7F7CE),
    warning: Color(0xFFFBBF24),
    onWarning: Color(0xFF3A2600),
    warningContainer: Color(0xFF4A3510),
    onWarningContainer: Color(0xFFFFE7B0),
    error: Color(0xFFFF8A80),
    onError: Color(0xFF2D0A06),
    errorContainer: Color(0xFF4E1F1D),
    onErrorContainer: Color(0xFFFFDAD6),
    info: Color(0xFF93C5FD),
    onInfo: Color(0xFF0B2545),
    infoContainer: Color(0xFF1C3554),
    onInfoContainer: Color(0xFFD6E6FF),
    disabled: Color(0xFF8796AA),
    focus: AppPalette.darkPrimary,
    selection: Color(0x3876A9FF),
  );

  static AppSemanticColors fromBrightness(Brightness brightness) {
    return brightness == Brightness.dark ? dark : light;
  }

  static AppSemanticColors of(BuildContext context) {
    return fromBrightness(Theme.of(context).brightness);
  }
}

extension AppSemanticColorsContext on BuildContext {
  AppSemanticColors get appColors => AppSemanticColors.of(this);
}

class AppSpacing {
  const AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

class AppRadii {
  const AppRadii._();

  static const double xs = 4;
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
  static const double xl = 20;
  static const double pill = 999;
}

class AppElevation {
  const AppElevation._();

  static const double none = 0;
  static const double low = 1;
  static const double medium = 3;
}

/// Typography scale built on the platform text theme.
class AppTypography {
  const AppTypography._();

  static TextTheme textTheme(TextTheme base) {
    return base.copyWith(
      displaySmall: base.displaySmall?.copyWith(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleLarge: base.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: base.titleMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: base.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 15),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 14),
      bodySmall: base.bodySmall?.copyWith(fontSize: 12.5),
      labelLarge: base.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      labelSmall: base.labelSmall?.copyWith(fontSize: 11),
    );
  }
}

/// The single authoritative theme builder for both brightnesses.
class AppDesignSystem {
  const AppDesignSystem._();

  static const Color _transparent = Color(0x00000000);
  static const Color _shadow = Color(0xFF0A1220);

  static ThemeData theme(Brightness brightness, {required String fontFamily}) {
    final colors = AppSemanticColors.fromBrightness(brightness);
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: colors.primary,
      brightness: brightness,
    ).copyWith(
      primary: colors.primary,
      onPrimary: colors.onPrimary,
      primaryContainer: colors.primaryContainer,
      onPrimaryContainer: colors.onPrimaryContainer,
      secondary: colors.secondary,
      onSecondary: colors.onSecondary,
      secondaryContainer: colors.secondaryContainer,
      onSecondaryContainer: colors.onSecondaryContainer,
      tertiary: colors.accentText,
      onTertiary: isDark ? colors.onAccent : colors.onPrimary,
      tertiaryContainer: colors.accentContainer,
      onTertiaryContainer: colors.onAccentContainer,
      error: colors.error,
      onError: colors.onError,
      errorContainer: colors.errorContainer,
      onErrorContainer: colors.onErrorContainer,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      onSurfaceVariant: colors.textSecondary,
      surfaceDim: colors.background,
      surfaceBright: colors.surface,
      surfaceContainerLowest: colors.surface,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.surface,
      surfaceContainerHigh: colors.surfaceAlt,
      surfaceContainerHighest: colors.surfaceAlt,
      outline: colors.border,
      outlineVariant: colors.divider,
      shadow: _shadow,
      scrim: _shadow,
      inverseSurface: colors.textPrimary,
      onInverseSurface: colors.surface,
      inversePrimary: colors.primaryContainer,
      surfaceTint: _transparent,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: scheme,
    );
    final textTheme = AppTypography.textTheme(base.textTheme).apply(
      bodyColor: colors.textPrimary,
      displayColor: colors.textPrimary,
      decorationColor: colors.textSecondary,
    );
    final radius = BorderRadius.circular(AppRadii.md);
    final appBarBackground = isDark ? colors.surfaceAlt : colors.primary;
    final appBarForeground = isDark ? colors.textPrimary : colors.onPrimary;

    return base.copyWith(
      scaffoldBackgroundColor: colors.background,
      textTheme: textTheme,
      iconTheme: IconThemeData(color: colors.textSecondary, size: 24),
      primaryIconTheme: IconThemeData(color: colors.primary, size: 24),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.primary,
        selectionColor: colors.selection,
        selectionHandleColor: colors.primary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: appBarBackground,
        foregroundColor: appBarForeground,
        surfaceTintColor: _transparent,
        scrolledUnderElevation: AppElevation.none,
        elevation: AppElevation.none,
        centerTitle: false,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        iconTheme: IconThemeData(color: appBarForeground),
        actionsIconTheme: IconThemeData(color: appBarForeground),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: appBarForeground,
        ),
      ),
      cardTheme: CardThemeData(
        color: colors.surface,
        surfaceTintColor: _transparent,
        shadowColor: _shadow.withValues(alpha: isDark ? 0.35 : 0.08),
        elevation: isDark ? AppElevation.none : AppElevation.low,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: colors.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceAlt,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.focus, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.error, width: 2),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: colors.disabled),
        ),
        labelStyle: TextStyle(color: colors.textSecondary, fontSize: 14),
        floatingLabelStyle: TextStyle(
          color: colors.primary,
          fontWeight: FontWeight.w600,
        ),
        hintStyle: TextStyle(color: colors.textSecondary, fontSize: 14),
        helperStyle: TextStyle(color: colors.textSecondary, fontSize: 12),
        errorStyle: TextStyle(color: colors.error, fontSize: 12),
        prefixIconColor: colors.textSecondary,
        suffixIconColor: colors.textSecondary,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.disabled,
          disabledForegroundColor: colors.surface,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.disabled,
          disabledForegroundColor: colors.surface,
          elevation: AppElevation.none,
          shadowColor: _transparent,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.primary,
          disabledForegroundColor: colors.disabled,
          side: BorderSide(color: colors.primary),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.primary,
          disabledForegroundColor: colors.disabled,
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
      ),
      dividerTheme: DividerThemeData(
        color: colors.divider,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: _transparent,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colors.textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: BorderSide(color: colors.border),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.surface,
        modalBackgroundColor: colors.surface,
        surfaceTintColor: _transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: _transparent,
        indicatorColor: colors.primaryContainer,
        elevation: AppElevation.none,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? colors.primary : colors.textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? colors.primary : colors.textSecondary,
          );
        }),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: colors.surface,
        selectedItemColor: colors.primary,
        unselectedItemColor: colors.textSecondary,
        selectedLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        type: BottomNavigationBarType.fixed,
        elevation: AppElevation.none,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colors.surface,
        indicatorColor: colors.primaryContainer,
        selectedIconTheme: IconThemeData(color: colors.primary),
        unselectedIconTheme: IconThemeData(color: colors.textSecondary),
        selectedLabelTextStyle: TextStyle(
          color: colors.primary,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: TextStyle(color: colors.textSecondary),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: _transparent,
        elevation: AppElevation.none,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: appBarForeground,
        unselectedLabelColor: isDark
            ? colors.textSecondary
            : colors.onPrimary.withValues(alpha: 0.82),
        indicatorColor: appBarForeground,
        dividerColor: isDark
            ? colors.divider
            : colors.onPrimary.withValues(alpha: 0.24),
        indicatorSize: TabBarIndicatorSize.label,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
      ),
      listTileTheme: ListTileThemeData(
        tileColor: colors.surface,
        textColor: colors.textPrimary,
        iconColor: colors.primary,
        selectedColor: colors.primary,
        selectedTileColor: colors.selection,
        subtitleTextStyle: TextStyle(
          color: colors.textSecondary,
          fontSize: 13,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return colors.disabled;
          if (states.contains(WidgetState.selected)) return colors.primary;
          return colors.surface;
        }),
        checkColor: WidgetStatePropertyAll(colors.onPrimary),
        side: BorderSide(color: colors.textSecondary, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return colors.disabled;
          if (states.contains(WidgetState.selected)) return colors.primary;
          return colors.textSecondary;
        }),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return colors.surface;
          if (states.contains(WidgetState.selected)) return colors.onPrimary;
          return colors.surface;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return colors.disabled;
          if (states.contains(WidgetState.selected)) return colors.primary;
          return colors.surfaceAlt;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return colors.primary;
          return colors.border;
        }),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: colors.surfaceAlt,
        selectedColor: colors.primaryContainer,
        secondarySelectedColor: colors.secondaryContainer,
        disabledColor: colors.surfaceAlt,
        checkmarkColor: colors.primary,
        labelStyle: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: TextStyle(color: colors.textPrimary),
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: Border.all(color: colors.border),
        ),
        textStyle: TextStyle(color: colors.textPrimary, fontSize: 12),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.primary,
        linearTrackColor: colors.surfaceAlt,
        circularTrackColor: colors.surfaceAlt,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.surfaceAlt,
        contentTextStyle: TextStyle(color: colors.textPrimary),
        actionTextColor: colors.primary,
        elevation: AppElevation.medium,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(color: colors.border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.surface,
        surfaceTintColor: _transparent,
        textStyle: TextStyle(color: colors.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(color: colors.border),
        ),
      ),
      bottomAppBarTheme: BottomAppBarThemeData(
        color: colors.surface,
        surfaceTintColor: _transparent,
        elevation: AppElevation.none,
      ),
    );
  }
}
