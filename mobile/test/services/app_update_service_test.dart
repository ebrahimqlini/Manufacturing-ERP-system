import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paper_factory_mobile/services/app_update_service.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    calls++;
    return handler(request);
  }
}

http.StreamedResponse jsonResponse(int status, String body) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}

const Map<String, Object?> releaseJson = {
  'id': 5,
  'package_id': AppUpdateService.supportedPackageId,
  'channel': 'test',
  'version_code': 2,
  'version_name': '1.0.1',
  'release_notes': 'Fixes and improvements',
  'file_size': 1234,
  'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  'certificate_sha256': null,
  'status': 'published',
  'published_at': '2026-12-18T00:00:00Z',
};

Future<void> expectNoPartials(Directory tempDir) async {
  final directory = Directory(
    '${tempDir.path}${Platform.pathSeparator}apk_updates',
  );
  if (!await directory.exists()) return;
  final leftovers = await directory
      .list()
      .where((entity) => entity is File && entity.path.endsWith('.part'))
      .toList();
  expect(leftovers, isEmpty);
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_update_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  AppIdentity identity({
    String packageId = AppUpdateService.supportedPackageId,
    int versionCode = 1,
  }) {
    return AppIdentity(
      packageId: packageId,
      versionName: '1.0.0',
      versionCode: versionCode,
    );
  }

  AppUpdateService service({
    required http.Client client,
    AppIdentity? appIdentity,
    Uri? baseUrl,
  }) {
    return AppUpdateService(
      serverBaseUrl: baseUrl ?? Uri.parse('https://license.test.invalid'),
      identity: appIdentity ?? identity(),
      httpClient: client,
      cacheDirectory: () async => tempDir,
    );
  }

  AppReleaseInfo releaseFor(
    List<int> bytes, {
    int? fileSize,
    String? sha256Value,
    int id = 5,
    int versionCode = 2,
  }) {
    return AppReleaseInfo(
      id: id,
      packageId: AppUpdateService.supportedPackageId,
      channel: 'test',
      versionCode: versionCode,
      versionName: '1.0.1',
      releaseNotes: 'notes',
      fileSize: fileSize ?? bytes.length,
      sha256: sha256Value ?? sha256.convert(bytes).toString(),
      certificateSha256: null,
      status: 'published',
      publishedAt: '2026-12-18T00:00:00Z',
    );
  }

  test('requests the test channel under /api/v1 exactly once', () async {
    Uri? captured;
    final client = _FakeClient((request) async {
      captured = request.url;
      return jsonResponse(404, '{"detail":{"reason":"no_release"}}');
    });

    final result = await service(client: client).checkForUpdate();

    expect(result, isNull);
    expect(captured!.path, '/api/v1/updates/latest');
    expect(
      captured!.queryParameters['package_id'],
      AppUpdateService.supportedPackageId,
    );
    expect(captured!.queryParameters['channel'], 'test');
  });

  test('does not duplicate /api/v1 when the base URL already has it', () async {
    Uri? captured;
    final client = _FakeClient((request) async {
      captured = request.url;
      return jsonResponse(404, '{"detail":{"reason":"no_release"}}');
    });

    await service(
      client: client,
      baseUrl: Uri.parse('https://license.test.invalid/api/v1'),
    ).checkForUpdate();

    expect(captured!.path, '/api/v1/updates/latest');
  });

  test('rejects the production package before any network request', () async {
    final client = _FakeClient((request) async {
      fail('network must not be used');
    });
    final app = service(
      client: client,
      appIdentity: identity(
        packageId: 'com.paperfactory.erp.paper_factory_mobile',
      ),
    );

    await expectLater(
      app.checkForUpdate(),
      throwsA(
        isA<AppUpdateException>().having(
          (error) => error.failure,
          'failure',
          AppUpdateFailure.unsupportedPackage,
        ),
      ),
    );
    expect(client.calls, 0);
  });

  test('parses a published release with a null certificate', () async {
    final client = _FakeClient(
      (request) async => jsonResponse(200, jsonEncode(releaseJson)),
    );

    final release = await service(client: client).checkForUpdate();

    expect(release, isNotNull);
    expect(release!.versionCode, 2);
    expect(release.versionName, '1.0.1');
    expect(release.certificateSha256, isNull);
  });

  test('returns null when nothing is published', () async {
    final client = _FakeClient(
      (request) async =>
          jsonResponse(404, '{"detail":{"reason":"no_release"}}'),
    );
    expect(await service(client: client).checkForUpdate(), isNull);
  });

  test('fails closed on an unsupported package response', () async {
    final client = _FakeClient(
      (request) async =>
          jsonResponse(404, '{"detail":{"reason":"unsupported_package"}}'),
    );
    await expectLater(
      service(client: client).checkForUpdate(),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.failure,
          'failure',
          AppUpdateFailure.unsupportedPackage,
        ),
      ),
    );
  });

  test('handles malformed responses and unexpected statuses', () async {
    for (final response in [
      jsonResponse(200, '{"id":"not-an-int"}'),
      jsonResponse(200, 'not json'),
      jsonResponse(500, 'boom'),
    ]) {
      final client = _FakeClient((request) async => response);
      await expectLater(
        service(client: client).checkForUpdate(),
        throwsA(isA<AppUpdateException>()),
      );
    }
  });

  test('compares version codes numerically', () {
    expect(AppUpdateService.isNewerVersion(10, 9), isTrue);
    expect(AppUpdateService.isNewerVersion(9, 10), isFalse);
  });

  test('does not offer the same or an older version', () async {
    final client = _FakeClient(
      (request) async =>
          jsonResponse(200, jsonEncode({...releaseJson, 'version_code': 1})),
    );
    expect(
      await service(
        client: client,
        appIdentity: identity(versionCode: 1),
      ).checkForUpdate(),
      isNull,
    );
  });

  test('rejects an invalid release id before download', () async {
    final bytes = utf8.encode('apk-bytes');
    final release = releaseFor(bytes, id: 0);
    final client = _FakeClient((request) async => fail('no request'));

    await expectLater(
      service(client: client).downloadUpdate(release),
      throwsA(isA<AppUpdateException>()),
    );
    expect(client.calls, 0);
  });

  test('downloads the selected release and verifies the APK', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes);
    Uri? captured;
    final client = _FakeClient((request) async {
      captured = request.url;
      return http.StreamedResponse(
        Stream.value(bytes),
        200,
        headers: {
          'content-type': 'application/vnd.android.package-archive',
          'x-checksum-sha256': release.sha256,
        },
      );
    });

    final file = await service(client: client).downloadUpdate(release);

    expect(captured!.path, '/api/v1/updates/releases/${release.id}/download');
    expect(await file.readAsBytes(), bytes);
    expect(file.path, contains('apk_updates'));
  });

  test('rejects a wrong advertised size and cleans up', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes, fileSize: bytes.length + 1);
    final client = _FakeClient(
      (request) async => http.StreamedResponse(
        Stream.value(bytes),
        200,
        headers: {'content-type': 'application/vnd.android.package-archive'},
      ),
    );

    await expectLater(
      service(client: client).downloadUpdate(release),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.failure,
          'failure',
          AppUpdateFailure.sizeMismatch,
        ),
      ),
    );
    await expectNoPartials(tempDir);
  });

  test('rejects a wrong metadata SHA-256 and cleans up', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes, sha256Value: 'b' * 64);
    final client = _FakeClient(
      (request) async => http.StreamedResponse(
        Stream.value(bytes),
        200,
        headers: {'content-type': 'application/vnd.android.package-archive'},
      ),
    );

    await expectLater(
      service(client: client).downloadUpdate(release),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.failure,
          'failure',
          AppUpdateFailure.checksumMismatch,
        ),
      ),
    );
    await expectNoPartials(tempDir);
  });

  test('rejects a wrong or malformed response checksum header', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes);
    for (final header in ['c' * 64, 'not-hex']) {
      final client = _FakeClient(
        (request) async => http.StreamedResponse(
          Stream.value(bytes),
          200,
          headers: {
            'content-type': 'application/vnd.android.package-archive',
            'x-checksum-sha256': header,
          },
        ),
      );
      await expectLater(
        service(client: client).downloadUpdate(release),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.failure,
            'failure',
            AppUpdateFailure.checksumMismatch,
          ),
        ),
      );
    }
    await expectNoPartials(tempDir);
  });

  test('cleans up an interrupted download', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes);
    Stream<List<int>> interrupted() async* {
      yield bytes.sublist(0, 4);
      throw http.ClientException('connection lost');
    }

    final client = _FakeClient(
      (request) async => http.StreamedResponse(
        interrupted(),
        200,
        headers: {'content-type': 'application/vnd.android.package-archive'},
      ),
    );

    await expectLater(
      service(client: client).downloadUpdate(release),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.failure,
          'failure',
          AppUpdateFailure.network,
        ),
      ),
    );
    await expectNoPartials(tempDir);
  });

  test('prevents duplicate concurrent downloads', () async {
    final bytes = utf8.encode('valid-apk-bytes');
    final release = releaseFor(bytes);
    final gate = Completer<void>();
    Stream<List<int>> slow() async* {
      await gate.future;
      yield bytes;
    }

    final client = _FakeClient(
      (request) async => http.StreamedResponse(
        slow(),
        200,
        headers: {'content-type': 'application/vnd.android.package-archive'},
      ),
    );
    final app = service(client: client);
    final first = app.downloadUpdate(release);
    await Future<void>.delayed(Duration.zero);

    try {
      await expectLater(
        app.downloadUpdate(release),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.failure,
            'failure',
            AppUpdateFailure.duplicateRequest,
          ),
        ),
      );
    } finally {
      gate.complete();
    }
    await first;
    await expectNoPartials(tempDir);
  });
}
