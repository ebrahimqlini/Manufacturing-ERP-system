import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'config/app_theme.dart';
import 'config/app_dark_theme.dart';
import 'config/design_tokens.dart';
import 'config/drive_config.dart';
import 'config/entitlement_config.dart';
import 'config/license_config.dart';
import 'data/account_repository.dart';
import 'data/local_business_repository.dart';
import 'data/local_customer_catalog_repository.dart';
import 'data/local_database.dart';
import 'data/local_inventory_repository.dart';
import 'l10n/app_localizations.dart';
import 'providers/admin_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/employee_provider.dart';
import 'providers/locale_provider.dart';
import 'providers/theme_mode_provider.dart';
import 'providers/owner_session_provider.dart';
import 'screens/license/lease_activation_screen.dart';
import 'screens/license/lease_subscription_status_screen.dart';
import 'screens/splash_screen.dart';
import 'services/api_client.dart';
import 'services/auth_service.dart';
import 'services/auto_sync_scheduler.dart';
import 'services/auto_sync_service.dart';
import 'services/backup_key_service.dart';
import 'services/clock.dart';
import 'services/factory_subscription_access.dart';
import 'services/customer_service.dart';
import 'services/drive_auth_android_platform.dart';
import 'services/drive_backup_service.dart';
import 'services/drive_restore_service.dart';
import 'services/employee_service.dart';
import 'services/entitlement_crypto.dart';
import 'services/license_revalidation.dart';
import 'services/license_service.dart';
import 'services/local_authorization.dart';
import 'services/local_backup_service.dart';
import 'services/local_backup_storage.dart';
import 'services/local_identity_service.dart';
import 'services/owner_account_service.dart';
import 'services/owner_service.dart';
import 'services/platform_admin_service.dart';
import 'services/secret_store.dart';
import 'services/storage_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final localDatabase = LocalDatabase();
  await localDatabase.open();
  // WorkManager runs in a separate isolate that shares the same SQLite file.
  // Start it only after the primary database is fully open: a concurrent
  // open/close during migration aborts startup before runApp.
  await AutoSyncScheduler.initialize();
  final storageService = await StorageService.init();
  final apiClient = ApiClient(storageService: storageService);
  final authService = AuthService(
    apiClient: apiClient,
    storageService: storageService,
  );
  final employeeService = EmployeeService(apiClient);
  final ownerService = OwnerService(apiClient);
  final customerService = CustomerService(apiClient);

  // Local account/subscription services. The issuer public key is pinned at
  // build time; when it is absent, administration and package import refuse to
  // operate rather than trusting an unverifiable package.
  final secretStore = SecureSecretStore();
  final entitlementCrypto = EntitlementCrypto(
    passwordIterations: EntitlementConfig.passwordIterations,
    packageIterations: EntitlementConfig.packageIterations,
  );
  final clock = const SystemClock();
  final platformAdminService = PlatformAdminService(
    database: localDatabase,
    secretStore: secretStore,
    crypto: entitlementCrypto,
    clock: clock,
    trustedIssuerPublicKey: EntitlementConfig.issuerPublicKey,
    issuerId: EntitlementConfig.issuerId,
  );
  final ownerAccountService = OwnerAccountService(
    database: localDatabase,
    secretStore: secretStore,
    crypto: entitlementCrypto,
    clock: clock,
  );

  // Repository-level authorization. The holder is updated by the local
  // owner sign-in/provisioning flow; repository calls without any resolvable
  // actor are rejected at the data boundary.
  final actorHolder = LocalActorHolder();
  final factorySubscriptionAccess = FactorySubscriptionAccess(
    repository: AccountRepository(localDatabase),
    clock: clock,
    secretStore: secretStore,
  );
  final authorization = LocalAuthorizationService(
    localDatabase,
    holder: actorHolder,
    subscriptionLocked: factorySubscriptionAccess.isLocked,
  );

  final localIdentityService = LocalIdentityService(
    database: localDatabase,
    crypto: entitlementCrypto,
    clock: clock,
    authorization: authorization,
    holder: actorHolder,
  );
  final localBackupService = LocalBackupService(
    database: localDatabase,
    crypto: entitlementCrypto,
    clock: clock,
    authorization: authorization,
  );
  final localBackupStorage = LocalBackupStorage();

  // Google Drive is an optional encrypted-file destination. The local
  // FlutterPlugin talks to Google Identity Services; no OAuth client secret,
  // refresh token, custom URI scheme, or backend is part of this build.
  final DriveAuthGateway driveAuthGateway = DriveConfig.isDriveEnabled
      ? GoogleDriveAuthGateway(
          platform: const AndroidDriveAuthPlatform(),
          secretStore: secretStore,
          apiFactory: (accessToken) => GoogleDriveApi(
            httpClient: http.Client(),
            accessToken: accessToken,
          ),
        )
      : const UnavailableDriveAuthGateway();
  final driveBackupService = DriveBackupService(
    auth: driveAuthGateway,
    apiFactory: (accessToken) =>
        GoogleDriveApi(httpClient: http.Client(), accessToken: accessToken),
  );
  final backupKeyService = BackupKeyService(
    secretStore: secretStore,
    crypto: entitlementCrypto,
  );
  final driveRestoreService = DriveRestoreService(
    drive: driveBackupService,
    backups: localBackupService,
    storage: localBackupStorage,
    keys: backupKeyService,
  );
  final licenseService = LicenseService(
    httpClient: http.Client(),
    baseUrl: LicenseConfig.serverUrl,
    appVersionCode: LicenseConfig.appVersionCode,
    appVersionName: LicenseConfig.appVersionName,
    enforceLicense: LicenseConfig.enforceLicense,
  );
  await licenseService.init();

  runApp(
    MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: localDatabase),
        Provider<LocalActorHolder>.value(value: actorHolder),
        Provider<LocalAuthorizationService>.value(value: authorization),
        Provider<LocalIdentityService>.value(value: localIdentityService),
        Provider<LocalBackupService>.value(value: localBackupService),
        Provider<LocalBackupStorage>.value(value: localBackupStorage),
        Provider<DriveAuthGateway>.value(value: driveAuthGateway),
        Provider<DriveBackupService>.value(value: driveBackupService),
        Provider<BackupKeyService>.value(value: backupKeyService),
        Provider<DriveRestoreService>.value(value: driveRestoreService),
        Provider<AutoSyncService>.value(
          value: AutoSyncService(database: localDatabase),
        ),
        Provider<LocalInventoryRepository>(
          create: (_) => LocalInventoryRepository(
            localDatabase,
            authorization: authorization,
          ),
        ),
        Provider<LocalBusinessRepository>(
          create: (_) => LocalBusinessRepository(
            localDatabase,
            authorization: authorization,
          ),
        ),
        Provider<LocalCustomerCatalogRepository>(
          create: (_) => LocalCustomerCatalogRepository(
            localDatabase,
            authorization: authorization,
          ),
        ),
        Provider<FactorySubscriptionAccess>.value(
          value: factorySubscriptionAccess,
        ),
        Provider<StorageService>.value(value: storageService),
        Provider<ApiClient>.value(value: apiClient),
        Provider<AuthService>.value(value: authService),
        Provider<EmployeeService>.value(value: employeeService),
        Provider<OwnerService>.value(value: ownerService),
        Provider<CustomerService>.value(value: customerService),
        ChangeNotifierProvider<LocaleProvider>(
          create: (_) => LocaleProvider(storageService),
        ),
        ChangeNotifierProvider<ThemeModeProvider>(
          create: (_) => ThemeModeProvider(storageService),
        ),
        ChangeNotifierProvider<AuthProvider>(
          create: (_) => AuthProvider(authService),
        ),
        ChangeNotifierProvider<EmployeeProvider>(
          create: (_) => EmployeeProvider(employeeService),
        ),
        ChangeNotifierProvider<OwnerSessionProvider>(
          create: (_) => OwnerSessionProvider(
            ownerAccountService,
            actorHolder: actorHolder,
          ),
        ),
        ChangeNotifierProvider<AdminProvider>(
          create: (_) => AdminProvider(platformAdminService),
        ),
        ChangeNotifierProvider<LicenseService>.value(value: licenseService),
      ],
      child: const PaperFactoryApp(),
    ),
  );
}

class PaperFactoryApp extends StatefulWidget {
  const PaperFactoryApp({super.key});

  @override
  State<PaperFactoryApp> createState() => _PaperFactoryAppState();
}

class _PaperFactoryAppState extends State<PaperFactoryApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  LicenseRevalidationTrigger? _trigger;
  LicenseRevocationMarker? _marker;
  Timer? _markerPoll;
  bool _handlingRevocation = false;

  /// Lease enforcement applies in release builds and in the forced
  /// `.licensetest` variant. Normal debug keeps the legacy development flow.
  bool get _leaseEnforced =>
      kReleaseMode || FactorySubscriptionAccess.testVariant;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_leaseEnforced) {
      _marker = LicenseRevocationMarker(secretStore: SecureSecretStore());
      _trigger = LicenseRevalidationTrigger();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Never awaited by the UI: startup stays offline-first.
        _trigger!.onStartup();
      });
      // Detects a revocation written by the background worker while the app
      // stays open. Cheap secure-storage read, no network.
      _markerPoll = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _checkMarker(),
      );
    }
  }

  @override
  void dispose() {
    _markerPoll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Check the durable marker before allowing the session to continue, then
    // revalidate in the background.
    _checkMarker();
    _trigger?.onResumed();
  }

  Future<void> _checkMarker() async {
    if (_handlingRevocation) return;
    final marker = _marker;
    if (marker == null) return;
    if (!await marker.isRevoked()) return;
    if (!mounted) return;
    _handlingRevocation = true;
    _markerPoll?.cancel();
    // Navigation happens only in the UI isolate, exactly once.
    _navigatorKey.currentState?.pushNamedAndRemoveUntil(
      LeaseActivationScreen.routeName,
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final localeProvider = Provider.of<LocaleProvider>(context);
    final themeModeProvider = Provider.of<ThemeModeProvider>(context);

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Manufacturing ERP',
      debugShowCheckedModeBanner: false,
      locale: localeProvider.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.lightTheme(localeProvider.locale.languageCode),
      darkTheme: darkTheme(localeProvider.locale.languageCode),
      themeMode: themeModeProvider.themeMode,
      builder: (context, child) {
        final offline = context.watch<AuthProvider>().isOfflineSession;
        if (!offline) return child ?? const SizedBox.shrink();
        final semantic = context.appColors;
        return Column(
          children: [
            Material(
              color: semantic.warningContainer,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cloud_off,
                        size: 16,
                        color: semantic.onWarningContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('offlineSessionNote'),
                          style: TextStyle(
                            fontSize: 12,
                            color: semantic.onWarningContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
      // Presentation routes only. Startup, navigation and the subscription
      // gate are unchanged; final authorization enforcement is Phase 5B-4.4.
      routes: {
        LeaseActivationScreen.routeName: (_) => const LeaseActivationScreen(),
        LeaseSubscriptionStatusScreen.routeName: (_) =>
            const LeaseSubscriptionStatusScreen(),
      },
      home: const SplashScreen(),
    );
  }
}
