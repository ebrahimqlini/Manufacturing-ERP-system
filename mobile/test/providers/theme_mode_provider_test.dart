import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/app_dark_theme.dart';
import 'package:paper_factory_mobile/config/app_theme.dart';
import 'package:paper_factory_mobile/config/design_tokens.dart';
import 'package:paper_factory_mobile/providers/theme_mode_provider.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<StorageService> storage() async => StorageService(
    await SharedPreferences.getInstance(),
    InMemoryTokenStore(),
  );

  test('defaults to system and persists every selection across restarts',
      () async {
    final service = await storage();
    final provider = ThemeModeProvider(service);
    expect(provider.themeMode, ThemeMode.system);

    await provider.setThemeMode(ThemeMode.dark);
    expect(provider.themeMode, ThemeMode.dark);
    expect((await storage()).getThemeMode(), 'dark');

    final restored = ThemeModeProvider(await storage());
    expect(restored.themeMode, ThemeMode.dark);

    await restored.setThemeMode(ThemeMode.light);
    expect((await storage()).getThemeMode(), 'light');
    expect(
      ThemeModeProvider(await storage()).themeMode,
      ThemeMode.light,
    );

    await restored.setThemeMode(ThemeMode.system);
    expect((await storage()).getThemeMode(), 'system');
    expect(
      ThemeModeProvider(await storage()).themeMode,
      ThemeMode.system,
    );
  });

  test('changing the mode notifies listeners', () async {
    final provider = ThemeModeProvider(await storage());
    var notifications = 0;
    provider.addListener(() => notifications++);

    await provider.setThemeMode(ThemeMode.dark);
    expect(notifications, 1);

    await provider.setThemeMode(ThemeMode.dark);
    expect(notifications, 1);

    await provider.setThemeMode(ThemeMode.light);
    expect(notifications, 2);
  });

  test('dark theme uses a dark color scheme and surface', () {
    final theme = darkTheme('en');
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor.computeLuminance(), lessThan(0.2));
    expect(theme.scaffoldBackgroundColor, AppSemanticColors.dark.background);
  });

  testWidgets('theme switching re-themes the MaterialApp in place',
      (tester) async {
    final provider = ThemeModeProvider(await storage());

    await tester.pumpWidget(
      AnimatedBuilder(
        animation: provider,
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme('en'),
          darkTheme: darkTheme('en'),
          themeMode: provider.themeMode,
          home: Builder(
            builder: (context) => Scaffold(
              body: Text(
                Theme.of(context).brightness.name,
                key: const ValueKey('brightness'),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('light'), findsOneWidget);

    await provider.setThemeMode(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(find.text('dark'), findsOneWidget);
    final darkContext = tester.element(find.byKey(const ValueKey('brightness')));
    expect(Theme.of(darkContext).brightness, Brightness.dark);
    expect(
      Theme.of(darkContext).scaffoldBackgroundColor,
      AppSemanticColors.dark.background,
    );

    await provider.setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();
    expect(find.text('light'), findsOneWidget);
    final lightContext = tester.element(
      find.byKey(const ValueKey('brightness')),
    );
    expect(
      Theme.of(lightContext).scaffoldBackgroundColor,
      AppSemanticColors.light.background,
    );

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(
      tester.platformDispatcher.clearPlatformBrightnessTestValue,
    );
    await provider.setThemeMode(ThemeMode.system);
    await tester.pumpAndSettle();
    expect(find.text('dark'), findsOneWidget);
  });
}
