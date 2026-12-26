import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/providers/locale_provider.dart';
import 'package:paper_factory_mobile/providers/theme_mode_provider.dart';
import 'package:paper_factory_mobile/screens/owner/owner_home_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/drive_backup_service.dart';
import 'package:paper_factory_mobile/services/owner_service.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'owner home keeps local operations reachable during an offline session',
    (tester) async {
      SharedPreferences.setMockInitialValues({'app_language': 'en'});
      final storage = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
      await storage.saveToken('saved-token');
      await storage.saveCachedUser({
        'username': 'owner',
        'first_name': 'Owner',
        'role': 'OWNER',
        'is_owner': true,
        'permissions': <String>[],
      });

      final apiClient = ApiClient(
        storageService: storage,
        httpClient: MockClient((request) async {
          throw http.ClientException('offline', request.url);
        }),
      );
      final auth = AuthProvider(
        AuthService(apiClient: apiClient, storageService: storage),
      );
      await auth.checkAuthStatus();
      expect(auth.isOfflineSession, isTrue);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<LocaleProvider>(
              create: (_) => LocaleProvider(storage),
            ),
            ChangeNotifierProvider<ThemeModeProvider>(
              create: (_) => ThemeModeProvider(storage),
            ),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            Provider<DriveAuthGateway>.value(
              value: const UnavailableDriveAuthGateway(),
            ),
            Provider<OwnerService>.value(value: OwnerService(apiClient)),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const OwnerHomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Local operations'), findsOneWidget);
      expect(
        find.text(
          'The server dashboard is unavailable. Local operations remain available.',
        ),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Language and circular refresh are no longer top-bar shortcuts:
      // language lives in Settings, refresh is pull-to-refresh on the list.
      expect(find.byIcon(Icons.language), findsNothing);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expect(find.text('Language'), findsOneWidget);
      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();
      expect(find.text('العربية (RTL)'), findsOneWidget);
      expect(find.text('English (LTR)'), findsOneWidget);
    },
  );
}
