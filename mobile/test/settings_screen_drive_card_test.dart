import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_models.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/providers/locale_provider.dart';
import 'package:paper_factory_mobile/providers/theme_mode_provider.dart';
import 'package:paper_factory_mobile/providers/owner_session_provider.dart';
import 'package:paper_factory_mobile/screens/settings_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/drive_backup_service.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/subscription_policy.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeDriveGateway implements DriveAuthGateway {
  _FakeDriveGateway({required this._isConfigured});

  final bool _isConfigured;

  @override
  bool get isConfigured => _isConfigured;

  @override
  String get configurationHintKey => 'driveNotConfigured';

  @override
  Future<DriveAccount?> connect() async =>
      DriveAccount(id: 'drive-account-1', label: 'owner@example.com');

  @override
  Future<DriveAccessToken?> accessToken() async => null;

  @override
  Future<void> clearToken(String token) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> storedAccountLabel() async => null;
}

class _PreviewOwnerProvider extends OwnerSessionProvider {
  _PreviewOwnerProvider(this._previewSession)
    : super(
        OwnerAccountService(
          database: LocalDatabase(),
          secretStore: InMemorySecretStore(),
          crypto: EntitlementCrypto(),
          clock: FixedClock(DateTime.utc(2026, 1, 15, 12)),
        ),
      );

  final OwnerSession _previewSession;

  @override
  OwnerSession? get session => _previewSession;
}

OwnerSession _previewSession() => OwnerSession(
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

Future<Widget> _settingsHarness({
  required bool driveConfigured,
  required bool localOwnerSignedIn,
}) async {
  final storageService = StorageService(
    await SharedPreferences.getInstance(),
    InMemoryTokenStore(),
  );
  final apiClient = ApiClient(storageService: storageService);
  final authProvider = AuthProvider(
    AuthService(apiClient: apiClient, storageService: storageService),
  );
  final driveGateway = _FakeDriveGateway(isConfigured: driveConfigured);

  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storageService),
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<LocaleProvider>.value(
          value: LocaleProvider(storageService),
        ),
        ChangeNotifierProvider<ThemeModeProvider>.value(
          value: ThemeModeProvider(storageService),
        ),
        Provider<DriveAuthGateway>.value(value: driveGateway),
        if (localOwnerSignedIn)
          ChangeNotifierProvider<OwnerSessionProvider>.value(
            value: _PreviewOwnerProvider(_previewSession()),
          ),
      ],
      child: const SettingsScreen(),
    ),
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'the Drive connection card is available to a locally signed-in owner',
    (tester) async {
      await tester.pumpWidget(
        await _settingsHarness(driveConfigured: true, localOwnerSignedIn: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connect Google Drive'), findsWidgets);
      expect(
        find.widgetWithText(FilledButton, 'Connect Google Drive'),
        findsOneWidget,
      );
    },
  );

  testWidgets('without a signed-in owner session the Drive card stays hidden', (
    tester,
  ) async {
    await tester.pumpWidget(
      await _settingsHarness(driveConfigured: true, localOwnerSignedIn: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect Google Drive'), findsNothing);
  });
}
