import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/app_dark_theme.dart';
import 'package:paper_factory_mobile/config/app_theme.dart';
import 'package:paper_factory_mobile/config/design_tokens.dart';

double _contrastRatio(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  final lighter = a > b ? a : b;
  final darker = a > b ? b : a;
  return (lighter + 0.05) / (darker + 0.05);
}

void _expectContrast(
  Color foreground,
  Color background,
  String label, {
  double minimum = 4.5,
}) {
  expect(
    _contrastRatio(foreground, background),
    greaterThanOrEqualTo(minimum),
    reason: '$label should meet $minimum:1 contrast',
  );
}

void main() {
  test('central palette exposes the requested brand and surface identity', () {
    expect(AppPalette.primaryBlue, const Color(0xFF2457A7));
    expect(AppPalette.secondaryTeal, const Color(0xFF0F8B8D));
    expect(AppPalette.accentGold, const Color(0xFFE5A000));

    expect(AppPalette.lightBackground, const Color(0xFFF2F6FC));
    expect(AppPalette.lightSurface, const Color(0xFFFFFFFF));
    expect(AppPalette.lightElevated, const Color(0xFFEAF0F8));
    expect(AppPalette.lightTextPrimary, const Color(0xFF182538));
    expect(AppPalette.lightTextSecondary, const Color(0xFF5A6B80));
    expect(AppPalette.lightBorder, const Color(0xFFDCE5EF));

    expect(AppPalette.darkBackground, const Color(0xFF101B2B));
    expect(AppPalette.darkSurface, const Color(0xFF18283B));
    expect(AppPalette.darkElevated, const Color(0xFF21364D));
    expect(AppPalette.darkPrimary, const Color(0xFF76A9FF));
    expect(AppPalette.darkSecondary, const Color(0xFF55C7BE));
    expect(AppPalette.darkAccent, const Color(0xFFF2B84B));
    expect(AppPalette.darkTextPrimary, const Color(0xFFF1F5FB));
    expect(AppPalette.darkTextSecondary, const Color(0xFFC0CCDA));
    expect(AppPalette.darkBorder, const Color(0xFF34485F));
  });

  test('light theme is constructed from the shared design system', () {
    final theme = AppTheme.lightTheme('en');
    final semantic = AppSemanticColors.light;

    expect(theme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, AppPalette.lightBackground);
    expect(theme.colorScheme.primary, AppPalette.primaryBlue);
    expect(theme.colorScheme.secondary, semantic.secondary);
    expect(theme.colorScheme.surface, AppPalette.lightSurface);
    expect(theme.colorScheme.onSurface, AppPalette.lightTextPrimary);
    expect(theme.colorScheme.onSurfaceVariant, semantic.textSecondary);
    expect(theme.appBarTheme.backgroundColor, AppPalette.primaryBlue);
    expect(theme.cardTheme.color, AppPalette.lightSurface);
    expect(theme.textTheme.bodyMedium, isNotNull);
    expect(theme.filledButtonTheme.style, isNotNull);
    expect(theme.elevatedButtonTheme.style, isNotNull);
    expect(theme.outlinedButtonTheme.style, isNotNull);
    expect(theme.inputDecorationTheme.filled, isTrue);
    expect(theme.inputDecorationTheme.fillColor, semantic.surfaceAlt);
    expect(theme.cardTheme.shape, isNotNull);
    expect(theme.dialogTheme.shape, isNotNull);
  });

  test('dark theme is constructed from the shared design system', () {
    final theme = darkTheme('ar');
    final semantic = AppSemanticColors.dark;

    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, semantic.background);
    expect(theme.colorScheme.primary, AppPalette.darkPrimary);
    expect(theme.colorScheme.secondary, AppPalette.darkSecondary);
    expect(theme.colorScheme.surface, semantic.surface);
    expect(theme.colorScheme.onSurface, semantic.textPrimary);
    expect(theme.colorScheme.onSurfaceVariant, semantic.textSecondary);
    expect(theme.cardTheme.color, semantic.surface);
    expect(theme.appBarTheme.backgroundColor, semantic.surfaceAlt);
    expect(theme.appBarTheme.foregroundColor, semantic.textPrimary);
    expect(theme.dialogTheme.backgroundColor, semantic.surface);
    expect(theme.bottomSheetTheme.backgroundColor, semantic.surface);
    expect(theme.navigationBarTheme.backgroundColor, semantic.surface);
    expect(theme.textTheme.titleLarge, isNotNull);
    expect(theme.inputDecorationTheme.fillColor, semantic.surfaceAlt);
  });

  test('neither theme uses unintended pure-black surfaces', () {
    const pureBlack = Color(0xFF000000);
    for (final theme in [AppTheme.lightTheme('en'), darkTheme('en')]) {
      final surfaces = <String, Color?>{
        'scaffold': theme.scaffoldBackgroundColor,
        'surface': theme.colorScheme.surface,
        'surfaceAlt': theme.colorScheme.surfaceContainerHighest,
        'card': theme.cardTheme.color,
        'dialog': theme.dialogTheme.backgroundColor,
        'bottomSheet': theme.bottomSheetTheme.backgroundColor,
        'modalSheet': theme.bottomSheetTheme.modalBackgroundColor,
        'navigationBar': theme.navigationBarTheme.backgroundColor,
        'bottomNavigationBar': theme.bottomNavigationBarTheme.backgroundColor,
        'appBar': theme.appBarTheme.backgroundColor,
        'inputFill': theme.inputDecorationTheme.fillColor,
        'drawer': theme.drawerTheme.backgroundColor,
        'popupMenu': theme.popupMenuTheme.color,
        'snackBar': theme.snackBarTheme.backgroundColor,
      };
      for (final entry in surfaces.entries) {
        expect(
          entry.value,
          isNot(pureBlack),
          reason: '${theme.brightness.name} ${entry.key} is pure black',
        );
      }
    }

    final dark = darkTheme('en');
    expect(dark.scaffoldBackgroundColor.computeLuminance(), lessThan(0.1));
    expect(dark.colorScheme.surface.computeLuminance(), lessThan(0.1));
    expect(dark.colorScheme.surface.computeLuminance(), greaterThan(0));
  });

  test('semantic text and container colors meet contrast targets', () {
    for (final colors in [AppSemanticColors.light, AppSemanticColors.dark]) {
      final mode = colors.surface == AppPalette.darkSurface ? 'dark' : 'light';
      for (final background in [
        colors.background,
        colors.surface,
        colors.surfaceAlt,
      ]) {
        _expectContrast(colors.textPrimary, background, '$mode primary text');
        _expectContrast(
          colors.textSecondary,
          background,
          '$mode secondary text',
        );
        _expectContrast(colors.accentText, background, '$mode accent text');
      }

      _expectContrast(colors.onPrimary, colors.primary, '$mode onPrimary');
      _expectContrast(colors.onSecondary, colors.secondary, '$mode onSecondary');
      _expectContrast(colors.onAccent, colors.accent, '$mode onAccent');
      _expectContrast(colors.onSuccess, colors.success, '$mode onSuccess');
      _expectContrast(colors.onWarning, colors.warning, '$mode onWarning');
      _expectContrast(colors.onError, colors.error, '$mode onError');
      _expectContrast(colors.onInfo, colors.info, '$mode onInfo');

      _expectContrast(
        colors.onPrimaryContainer,
        colors.primaryContainer,
        '$mode primary container',
      );
      _expectContrast(
        colors.onSecondaryContainer,
        colors.secondaryContainer,
        '$mode secondary container',
      );
      _expectContrast(
        colors.onAccentContainer,
        colors.accentContainer,
        '$mode accent container',
      );
      _expectContrast(
        colors.onSuccessContainer,
        colors.successContainer,
        '$mode success container',
      );
      _expectContrast(
        colors.onWarningContainer,
        colors.warningContainer,
        '$mode warning container',
      );
      _expectContrast(
        colors.onErrorContainer,
        colors.errorContainer,
        '$mode error container',
      );
      _expectContrast(
        colors.onInfoContainer,
        colors.infoContainer,
        '$mode info container',
      );

      _expectContrast(
        colors.disabled,
        colors.surface,
        '$mode disabled control',
        minimum: 3,
      );
      _expectContrast(
        colors.surface,
        colors.disabled,
        '$mode disabled label',
        minimum: 3,
      );
    }
  });

  test('dark surfaces keep text, inputs and navigation readable', () {
    final theme = darkTheme('en');
    final scheme = theme.colorScheme;

    for (final surface in [
      scheme.surface,
      scheme.surfaceContainerHighest,
      theme.scaffoldBackgroundColor,
    ]) {
      _expectContrast(scheme.onSurface, surface, 'dark onSurface');
      _expectContrast(scheme.onSurfaceVariant, surface, 'dark onSurfaceVariant');
    }
    _expectContrast(
      scheme.onPrimary,
      scheme.primary,
      'dark filled control label',
    );
    _expectContrast(
      scheme.primary,
      scheme.surface,
      'dark primary icon/link',
      minimum: 3,
    );
    _expectContrast(
      scheme.error,
      scheme.surface,
      'dark error text',
    );

    final dialogBackground = theme.dialogTheme.backgroundColor!;
    _expectContrast(
      theme.dialogTheme.titleTextStyle!.color!,
      dialogBackground,
      'dark dialog title',
    );
    _expectContrast(
      theme.dialogTheme.contentTextStyle!.color!,
      dialogBackground,
      'dark dialog content',
    );

    final cardColor = theme.cardTheme.color!;
    final listTile = theme.listTileTheme;
    _expectContrast(listTile.textColor!, cardColor, 'dark list tile text');
    _expectContrast(
      listTile.subtitleTextStyle!.color!,
      cardColor,
      'dark list tile subtitle',
    );

    final inputFill = theme.inputDecorationTheme.fillColor!;
    _expectContrast(
      theme.inputDecorationTheme.hintStyle!.color!,
      inputFill,
      'dark input hint',
    );
    _expectContrast(
      theme.inputDecorationTheme.labelStyle!.color!,
      inputFill,
      'dark input label',
    );
    _expectContrast(
      theme.inputDecorationTheme.errorStyle!.color!,
      inputFill,
      'dark input error',
    );

    final appBarBackground = theme.appBarTheme.backgroundColor!;
    _expectContrast(
      theme.appBarTheme.foregroundColor!,
      appBarBackground,
      'dark app bar foreground',
    );
    _expectContrast(
      theme.tabBarTheme.labelColor!,
      appBarBackground,
      'dark selected tab',
    );
    _expectContrast(
      theme.tabBarTheme.unselectedLabelColor!,
      appBarBackground,
      'dark unselected tab',
    );

    final navBackground = theme.navigationBarTheme.backgroundColor!;
    for (final states in [
      <WidgetState>{WidgetState.selected},
      <WidgetState>{},
    ]) {
      final labelStyle = theme.navigationBarTheme.labelTextStyle!.resolve(
        states,
      );
      _expectContrast(
        labelStyle!.color!,
        navBackground,
        'dark navigation ${states.isEmpty ? 'unselected' : 'selected'}',
      );
    }

    _expectContrast(
      theme.snackBarTheme.contentTextStyle!.color!,
      theme.snackBarTheme.backgroundColor!,
      'dark snackbar text',
    );
  });

  test('light navigation and input roles also stay readable', () {
    final theme = AppTheme.lightTheme('en');
    final appBarBackground = theme.appBarTheme.backgroundColor!;
    _expectContrast(
      theme.appBarTheme.foregroundColor!,
      appBarBackground,
      'light app bar foreground',
    );
    _expectContrast(
      theme.tabBarTheme.labelColor!,
      appBarBackground,
      'light selected tab',
    );
    _expectContrast(
      Color.alphaBlend(
        theme.tabBarTheme.unselectedLabelColor!,
        appBarBackground,
      ),
      appBarBackground,
      'light unselected tab',
    );

    final inputFill = theme.inputDecorationTheme.fillColor!;
    _expectContrast(
      theme.inputDecorationTheme.hintStyle!.color!,
      inputFill,
      'light input hint',
    );
    _expectContrast(
      theme.inputDecorationTheme.labelStyle!.color!,
      inputFill,
      'light input label',
    );
  });

  test('spacing, radii and elevation scales are centralized', () {
    expect(AppSpacing.xs, lessThan(AppSpacing.sm));
    expect(AppSpacing.md, 12);
    expect(AppSpacing.xxl, greaterThan(AppSpacing.xl));
    expect(AppRadii.sm, lessThan(AppRadii.lg));
    expect(AppRadii.pill, greaterThan(100));
    expect(AppElevation.none, 0);
  });

  test('legacy AppTheme constants still resolve to tokens', () {
    expect(AppTheme.primaryBlue, AppPalette.primaryBlue);
    expect(AppTheme.primaryVariant, AppPalette.primaryBlueDark);
    expect(AppTheme.accentTeal, AppSemanticColors.light.secondary);
    expect(AppTheme.statusDanger, AppPalette.danger);
    expect(AppTheme.backgroundLight, AppPalette.lightBackground);
  });

  test('light and dark are deliberately different, not inverted defaults', () {
    final light = AppTheme.lightTheme('en');
    final dark = darkTheme('en');

    expect(light.cardTheme.color, isNot(dark.cardTheme.color));
    expect(
      light.inputDecorationTheme.fillColor,
      isNot(dark.inputDecorationTheme.fillColor),
    );
    expect(dark.colorScheme.primary, AppPalette.darkPrimary);
    expect(light.colorScheme.primary, AppPalette.primaryBlue);
  });
}
