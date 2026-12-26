import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_models.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/l10n/ar.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/providers/locale_provider.dart';
import 'package:paper_factory_mobile/providers/owner_session_provider.dart';
import 'package:paper_factory_mobile/providers/theme_mode_provider.dart';
import 'package:paper_factory_mobile/screens/license/app_updates_screen.dart';
import 'package:paper_factory_mobile/screens/license/lease_subscription_status_screen.dart';
import 'package:paper_factory_mobile/screens/settings_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/drive_backup_service.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/subscription_policy.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DriveGateway implements DriveAuthGateway {
  @override
  bool get isConfigured => false;

  @override
  String get configurationHintKey => 'driveNotConfigured';

  @override
  Future<DriveAccount?> connect() async => null;

  @override
  Future<DriveAccessToken?> accessToken() async => null;

  @override
  Future<void> clearToken(String token) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> storedAccountLabel() async => null;
}

class _PreviewOwner extends OwnerSessionProvider {
  _PreviewOwner()
    : super(
        OwnerAccountService(
          database: LocalDatabase(),
          secretStore: InMemorySecretStore(),
          crypto: EntitlementCrypto(),
          clock: FixedClock(DateTime.utc(2026, 1, 15, 12)),
        ),
      );

  @override
  OwnerSession? get session => OwnerSession(
    accountId: 'account-1',
    factoryId: 'factory-1',
    ownerName: 'Owner One',
    ownerEmail: 'owner@factory.example',
    factoryName: 'Alpha Paper Factory',
    subscriptionStart: DateTime.utc(2026, 1, 15),
    subscriptionEnd: DateTime.utc(2026, 2, 14),
    entitlementState: EntitlementState.active,
    entitlementRevision: 1,
    state: SubscriptionState.active,
    lastVerifiedAt: DateTime.utc(2026, 1, 15, 12),
    role: 'OWNER',
  );
}

Future<Widget> _harness({
  required bool owner,
  Locale locale = const Locale('en'),
}) async {
  final storage = StorageService(
    await SharedPreferences.getInstance(),
    InMemoryTokenStore(),
  );
  final auth = AuthProvider(
    AuthService(
      apiClient: ApiClient(storageService: storage),
      storageService: storage,
    ),
  );
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<LocaleProvider>.value(
          value: LocaleProvider(storage),
        ),
        ChangeNotifierProvider<ThemeModeProvider>.value(
          value: ThemeModeProvider(storage),
        ),
        Provider<DriveAuthGateway>.value(value: _DriveGateway()),
        if (owner)
          ChangeNotifierProvider<OwnerSessionProvider>.value(
            value: _PreviewOwner(),
          ),
      ],
      child: const SettingsScreen(),
    ),
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  String label(String key) => enTranslations[key]!;

  Future<void> pump(
    WidgetTester tester, {
    required bool owner,
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(await _harness(owner: owner, locale: locale));
    await tester.pumpAndSettle();
  }

  testWidgets('rows are ordered and logout is the last action', (tester) async {
    await pump(tester, owner: true);

    final titles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title as Text).data)
        .toList();
    expect(titles, [
      label('ownerAccount'),
      label('subscriptionStatus'),
      label('language'),
      label('mode'),
      label('updatesTitle'),
      label('serverUrl'),
    ]);

    final logout = find.widgetWithText(ElevatedButton, label('logout'));
    expect(logout, findsOneWidget);
    expect(
      tester.getTopLeft(logout).dy,
      greaterThan(tester.getBottomLeft(find.byType(ListTile).last).dy),
    );
  });

  testWidgets('language row opens the existing selector', (tester) async {
    await pump(tester, owner: false);

    await tester.tap(find.text(label('language')));
    await tester.pumpAndSettle();

    expect(find.text('العربية (RTL)'), findsOneWidget);
    expect(find.text('English (LTR)'), findsOneWidget);
  });

  testWidgets('server address row opens the existing URL editor', (
    tester,
  ) async {
    await pump(tester, owner: false);

    await tester.tap(find.text(label('serverUrl')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text(label('presets')), findsOneWidget);
  });

  testWidgets('app updates row opens the updates screen', (tester) async {
    await pump(tester, owner: false);

    await tester.tap(find.text(label('updatesTitle')));
    await tester.pumpAndSettle();

    expect(find.byType(AppUpdatesScreen), findsOneWidget);
  });

  testWidgets('profile row is owner-only', (tester) async {
    await pump(tester, owner: false);
    expect(find.text(label('ownerAccount')), findsNothing);

    await pump(tester, owner: true);
    expect(find.text(label('ownerAccount')), findsOneWidget);
  });

  testWidgets('every setting and logout are independent cards', (tester) async {
    await pump(tester, owner: true);

    expect(find.byType(ListTile), findsNWidgets(6));
    // Six settings cards plus the separated destructive logout card.
    expect(find.byType(Card), findsNWidgets(7));
  });

  testWidgets('no overflow on a small phone screen', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pump(tester, owner: true);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic renders right-to-left', (tester) async {
    await pump(tester, owner: true, locale: const Locale('ar'));

    final language = find.text(arTranslations['language']!);
    expect(language, findsOneWidget);
    expect(Directionality.of(tester.element(language)), TextDirection.rtl);
  });

  testWidgets('subscription status entry is owner-only and opens the screen',
      (tester) async {
    await pump(tester, owner: false);
    expect(find.text(label('subscriptionStatus')), findsNothing);

    await pump(tester, owner: true);
    final entry = find.text(label('subscriptionStatus'));
    expect(entry, findsOneWidget);

    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(LeaseSubscriptionStatusScreen), findsOneWidget);
  });
}
