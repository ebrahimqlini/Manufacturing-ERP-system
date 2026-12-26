import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/ar.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/screens/license/app_updates_screen.dart';
import 'package:paper_factory_mobile/services/app_update_platform.dart';
import 'package:paper_factory_mobile/services/app_update_service.dart';

class _FakeHttp extends http.BaseClient {
  _FakeHttp(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      handler;
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    calls++;
    return handler(request);
  }
}

class _FakePlatform implements AppUpdatePlatform {
  _FakePlatform(this.identity);

  AppIdentity? identity;
  bool canInstall = true;
  int installCalls = 0;
  int settingsCalls = 0;
  ApkInstallHandoff handoff = ApkInstallHandoff.requested;

  @override
  Future<AppIdentity?> appInfo() async => identity;

  @override
  Future<bool> canRequestInstalls() async => canInstall;

  @override
  Future<bool> openInstallSettings() async {
    settingsCalls++;
    return true;
  }

  @override
  Future<ApkInstallHandoff> installApk(File file) async {
    installCalls++;
    return handoff;
  }
}

const AppIdentity testIdentity = AppIdentity(
  packageId: AppUpdateService.supportedPackageId,
  versionName: '1.0.0',
  versionCode: 1,
);

const AppIdentity productionIdentity = AppIdentity(
  packageId: 'com.paperfactory.erp.paper_factory_mobile',
  versionName: '1.0.0',
  versionCode: 1,
);

http.StreamedResponse jsonResponse(int status, String body) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}

String releaseBody(List<int> apkBytes, {String notes = 'Improvements'}) {
  return jsonEncode({
    'id': 5,
    'package_id': AppUpdateService.supportedPackageId,
    'channel': 'test',
    'version_code': 2,
    'version_name': '1.0.1',
    'release_notes': notes,
    'file_size': apkBytes.length,
    'sha256': sha256.convert(apkBytes).toString(),
    'certificate_sha256': null,
    'status': 'published',
    'created_at': '2026-12-18T00:00:00Z',
    'published_at': '2026-12-18T00:00:00Z',
    'withdrawn_at': null,
  });
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('update_screen_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Widget wrap(Widget child, {Locale locale = const Locale('en')}) {
    return MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );
  }

  AppUpdateService service(_FakeHttp http) => AppUpdateService(
        serverBaseUrl: Uri.parse('https://license.test.invalid'),
        identity: testIdentity,
        httpClient: http,
        cacheDirectory: () async => tempDir,
      );

  String text(String key) => enTranslations[key]!;

  Future<void> pumpScreen(
    WidgetTester tester, {
    required _FakePlatform platform,
    _FakeHttp? httpClient,
    AppUpdateService? serviceOverride,
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(wrap(
      AppUpdatesScreen(
        platform: platform,
        service: serviceOverride ?? service(httpClient!),
      ),
      locale: locale,
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the current version and initial state', (tester) async {
    final client = _FakeHttp((request) async => jsonResponse(404, '{}'));
    await pumpScreen(tester, platform: _FakePlatform(testIdentity), httpClient: client);

    expect(find.text('1.0.0 (1)'), findsOneWidget);
    expect(find.text(text('updateIdle')), findsOneWidget);
    expect(find.text(text('checkForUpdates')), findsOneWidget);
  });

  testWidgets('reports no update available', (tester) async {
    final client = _FakeHttp(
      (request) async =>
          jsonResponse(404, '{"detail":{"reason":"no_release"}}'),
    );
    await pumpScreen(tester, platform: _FakePlatform(testIdentity), httpClient: client);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();

    expect(find.text(text('updateUpToDate')), findsOneWidget);
  });

  testWidgets('shows an available update with release notes',
      (tester) async {
    final bytes = utf8.encode('apk');
    final client = _FakeHttp(
      (request) async => jsonResponse(200, releaseBody(bytes)),
    );
    await pumpScreen(tester, platform: _FakePlatform(testIdentity), httpClient: client);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();

    expect(find.text(text('updateAvailable')), findsOneWidget);
    expect(find.text('1.0.1 (2)'), findsOneWidget);
    expect(find.text('Improvements'), findsOneWidget);
  });

  testWidgets('install requires a completed download and a user tap',
      (tester) async {
    final readyFile = File('${tempDir.path}${Platform.pathSeparator}ready.apk')
      ..writeAsBytesSync([1, 2, 3, 4]);
    final stub = _StubUpdateService(
      release: stubRelease(),
      downloadedFile: readyFile,
    );
    final platform = _FakePlatform(testIdentity);
    await pumpScreen(tester, platform: platform, serviceOverride: stub);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text('updateDownload')));
    await tester.pumpAndSettle();

    expect(find.text(text('updateReadyToInstall')), findsOneWidget);
    expect(platform.installCalls, 0);

    await tester.tap(find.text(text('updateInstall')));
    await tester.pumpAndSettle();
    expect(platform.installCalls, 1);
  });

  testWidgets('download state is visible while the stream is pending',
      (tester) async {
    final bytes = utf8.encode('pending-apk');
    final gate = Completer<void>();
    final client = _FakeHttp((request) async {
      if (request.url.path.contains('/download')) {
        Stream<List<int>> pending() async* {
          await gate.future;
          yield bytes;
        }

        return http.StreamedResponse(
          pending(),
          200,
          headers: {
            'content-type': 'application/vnd.android.package-archive',
          },
        );
      }
      return jsonResponse(200, releaseBody(bytes));
    });
    await pumpScreen(tester, platform: _FakePlatform(testIdentity), httpClient: client);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text('updateDownload')));
    await tester.pump();

    expect(find.text(text('updateDownloading')), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('guides the user when install permission is missing',
      (tester) async {
    final readyFile = File('${tempDir.path}${Platform.pathSeparator}ready.apk')
      ..writeAsBytesSync([1, 2, 3, 4]);
    final stub = _StubUpdateService(
      release: stubRelease(),
      downloadedFile: readyFile,
    );
    final platform = _FakePlatform(testIdentity)..canInstall = false;
    await pumpScreen(tester, platform: platform, serviceOverride: stub);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text('updateDownload')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text('updateInstall')));
    await tester.pumpAndSettle();

    expect(find.text(text('updateInstallPermission')), findsOneWidget);
    await tester.tap(find.text(text('updateOpenSettings')));
    await tester.pumpAndSettle();
    expect(platform.settingsCalls, 1);
    expect(platform.installCalls, 0);
  });

  testWidgets('shows an error and allows retry', (tester) async {
    var calls = 0;
    final client = _FakeHttp((request) async {
      calls++;
      return calls == 1
          ? jsonResponse(500, 'boom')
          : jsonResponse(404, '{"detail":{"reason":"no_release"}}');
    });
    await pumpScreen(tester, platform: _FakePlatform(testIdentity), httpClient: client);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();
    expect(find.text(text('updateFailed')), findsOneWidget);

    await tester.tap(find.text(text('checkForUpdates')));
    await tester.pumpAndSettle();
    expect(find.text(text('updateUpToDate')), findsOneWidget);
  });

  testWidgets('rejects the production package without network access',
      (tester) async {
    final client = _FakeHttp((request) async => fail('no network'));
    await pumpScreen(
      tester,
      platform: _FakePlatform(productionIdentity),
      httpClient: client,
    );

    expect(find.text(text('updateUnsupportedPackage')), findsOneWidget);
    expect(client.calls, 0);
  });

  testWidgets('renders Arabic localization', (tester) async {
    final client = _FakeHttp((request) async => jsonResponse(404, '{}'));
    await pumpScreen(
      tester,
      platform: _FakePlatform(testIdentity),
      httpClient: client,
      locale: const Locale('ar'),
    );

    expect(find.text(arTranslations['updatesTitle']!), findsWidgets);
  });
}


AppReleaseInfo stubRelease() => const AppReleaseInfo(
  id: 5,
  packageId: AppUpdateService.supportedPackageId,
  channel: 'test',
  versionCode: 2,
  versionName: '1.0.1',
  releaseNotes: 'Improvements',
  fileSize: 4,
  sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  certificateSha256: null,
  status: 'published',
  publishedAt: null,
);

class _StubUpdateService extends AppUpdateService {
  _StubUpdateService({required this.release, required this.downloadedFile})
      : super(
          serverBaseUrl: Uri.parse('https://license.test.invalid'),
          identity: testIdentity,
        );

  final AppReleaseInfo release;
  final File downloadedFile;

  @override
  Future<AppReleaseInfo?> checkForUpdate() async => release;

  @override
  Future<File> downloadUpdate(
    AppReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    onProgress?.call(downloadedFile.lengthSync(), downloadedFile.lengthSync());
    return downloadedFile;
  }
}
