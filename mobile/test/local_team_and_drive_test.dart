import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drive_auth_android/drive_auth_android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/data/local_customer_catalog_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/drive_auth_android_platform.dart';
import 'package:paper_factory_mobile/services/drive_backup_service.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_storage.dart';
import 'package:paper_factory_mobile/services/local_identity_service.dart';
import 'package:paper_factory_mobile/services/local_permissions.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

Future<LocalDatabase> _openDatabase(String name) async {
  final path =
      '${await getDatabasesPath()}${Platform.pathSeparator}'
      '${name}_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  final db = LocalDatabase();
  await db.open(path: path);
  addTearDown(() async {
    await db.close();
    await deleteDatabase(path);
  });
  return db;
}

Future<String> _sha256Hex(List<int> bytes) async {
  final hash = await Sha256().hash(bytes);
  return hash.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

class _FakeAuth implements DriveAuthGateway {
  _FakeAuth({this.tokens = 2, this.silentError});

  int tokens;
  final String? silentError;
  final String account = 'owner@example.com';
  int tokenCalls = 0;
  int connectCalls = 0;
  final List<String> clearedTokens = [];

  @override
  bool get isConfigured => true;

  @override
  String get configurationHintKey => 'driveNotConfigured';

  @override
  Future<DriveAccount?> connect() async {
    connectCalls += 1;
    return DriveAccount(id: 'account-1', label: account);
  }

  @override
  Future<DriveAccessToken?> accessToken() async {
    tokenCalls += 1;
    if (silentError != null) {
      throw DriveException(silentError!, silentError!);
    }
    if (tokenCalls > tokens) return null;
    return DriveAccessToken(
      accessToken: 'token-$tokenCalls',
      expiresAt: DateTime.utc(2026, 3, 1).add(const Duration(hours: 1)),
    );
  }

  @override
  Future<void> clearToken(String token) async {
    clearedTokens.add(token);
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> storedAccountLabel() async => account;
}

class _FakePlatform implements DriveAuthPlatform {
  _FakePlatform({this.silentError});

  final String? silentError;

  int silentCalls = 0;
  int connectCalls = 0;
  int clearCalls = 0;
  int disconnectCalls = 0;
  final List<String> clearedTokens = [];

  DriveAccessToken _nextToken() => DriveAccessToken(
    accessToken: 'platform-token',
    expiresAt: DateTime.utc(2026, 3, 1).add(const Duration(hours: 1)),
  );

  @override
  Future<DriveAccessToken> silentToken() async {
    silentCalls += 1;
    if (silentError != null) {
      throw DriveException(silentError!, silentError!);
    }
    return _nextToken();
  }

  @override
  Future<DriveAccessToken> connect() async {
    connectCalls += 1;
    return _nextToken();
  }

  @override
  Future<void> clearToken(String value) async {
    clearCalls += 1;
    clearedTokens.add(value);
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls += 1;
  }
}

class _FakeDriveApi implements DriveApi {
  _FakeDriveApi({
    required this.uploadedSha,
    this.downloadBytes,
    this.downloadSha,
    this.uploadFailure,
  });

  final String uploadedSha;
  final List<int>? downloadBytes;
  final String? downloadSha;
  final DriveException? uploadFailure;
  final List<DriveBackupFile> files = [];
  final List<String> deletedIds = [];
  int unauthorizedRemaining = 0;

  @override
  Future<DriveAccount> account() async =>
      const DriveAccount(id: 'a', label: 'owner@example.com');

  @override
  Future<List<DriveBackupFile>> listBackups() async {
    if (unauthorizedRemaining > 0) {
      unauthorizedRemaining -= 1;
      throw const DriveException('unauthorized', 'expired');
    }
    return List.of(files);
  }

  @override
  Future<DriveBackupFile> uploadBackup({
    required String name,
    required Uint8List bytes,
    required String sha256,
  }) async {
    if (uploadFailure != null) throw uploadFailure!;
    if (sha256 != uploadedSha) {
      throw const DriveException('integrityMismatch', 'mismatch');
    }
    final file = DriveBackupFile(
      id: 'file-${files.length + 1}',
      name: name,
      size: bytes.length,
      modifiedAt: DateTime.utc(2026, 3, 1),
      sha256: uploadedSha,
    );
    files.add(file);
    return file;
  }

  @override
  Future<Uint8List> downloadBackup(DriveBackupFile file) async {
    return Uint8List.fromList(downloadBytes ?? const []);
  }

  @override
  Future<void> deleteBackup(String fileId) async {
    deletedIds.add(fileId);
    files.removeWhere((file) => file.id == fileId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('local team management', () {
    late LocalDatabase db;
    late LocalActorHolder holder;
    late LocalIdentityService identity;

    setUp(() async {
      db = await _openDatabase('team');
      final ownerAuth = await seedLocalOwner(db);
      holder = LocalActorHolder();
      identity = LocalIdentityService(
        database: db,
        crypto: EntitlementCrypto(
          passwordIterations: 1000,
          packageIterations: 1000,
        ),
        clock: FixedClock(DateTime.utc(2026, 3, 1)),
        authorization: ownerAuth,
        holder: holder,
      );
    });

    Future<LocalPrincipalSession> createEmployee({
      List<String> permissions = const [LocalPermissions.inventoryRead],
    }) async {
      final invitation = await identity.createInvitation(
        role: 'EMPLOYEE',
        permissions: permissions,
      );
      return identity.redeemInvitation(
        code: invitation.code!,
        subject: 'worker-one',
        password: 'worker-password-1',
      );
    }

    test(
      'owner can list, update, deactivate, and reactivate employees',
      () async {
        final employee = await createEmployee();
        var principals = await identity.principals();
        expect(principals, hasLength(1));
        expect(principals.single.subject, 'worker-one');
        expect(principals.single.active, isTrue);
        expect(principals.single.permissions, {LocalPermissions.inventoryRead});

        await identity.updatePrincipalPermissions(
          principalId: employee.principalId,
          permissions: [
            LocalPermissions.productionView,
            LocalPermissions.productionProgress,
          ],
        );
        principals = await identity.principals();
        expect(principals.single.permissions.toSet(), {
          LocalPermissions.productionView,
          LocalPermissions.productionProgress,
        });

        await identity.setPrincipalActive(
          principalId: employee.principalId,
          active: false,
        );
        principals = await identity.principals();
        expect(principals.single.active, isFalse);
        await expectLater(
          identity.login(subject: 'worker-one', password: 'worker-password-1'),
          throwsA(
            isA<LocalIdentityException>().having(
              (error) => error.code,
              'code',
              'invalid_credentials',
            ),
          ),
        );

        await identity.setPrincipalActive(
          principalId: employee.principalId,
          active: true,
        );
        final session = await identity.login(
          subject: 'worker-one',
          password: 'worker-password-1',
        );
        expect(session.permissions, contains(LocalPermissions.productionView));
      },
    );

    test(
      'employee permissions cannot be escalated to owner authority',
      () async {
        final employee = await createEmployee();
        await expectLater(
          identity.updatePrincipalPermissions(
            principalId: employee.principalId,
            permissions: [LocalPermissions.ownerWildcard],
          ),
          throwsA(
            isA<LocalIdentityException>().having(
              (error) => error.code,
              'code',
              'permission_not_assignable',
            ),
          ),
        );
        await expectLater(
          identity.updatePrincipalPermissions(
            principalId: employee.principalId,
            permissions: [LocalPermissions.identityManage],
          ),
          throwsA(
            isA<LocalIdentityException>().having(
              (error) => error.code,
              'code',
              'permission_not_assignable',
            ),
          ),
        );
      },
    );

    test('customer grants are pinned and cannot be edited', () async {
      final invitation = await identity.createInvitation(role: 'CUSTOMER');
      final customer = await identity.redeemInvitation(
        code: invitation.code!,
        subject: 'customer-one',
        password: 'customer-password-1',
      );
      expect(customer.permissions, {LocalPermissions.catalogView});
      await expectLater(
        identity.updatePrincipalPermissions(
          principalId: customer.principalId,
          permissions: [LocalPermissions.catalogView],
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'role_not_permission_managed',
          ),
        ),
      );
    });

    test(
      'the owner principal cannot be deactivated from team management',
      () async {
        final rows = await db.database.query(
          'local_principals',
          columns: ['id'],
          where: 'role = ?',
          whereArgs: ['OWNER'],
        );
        await expectLater(
          identity.setPrincipalActive(
            principalId: rows.single['id']! as String,
            active: false,
          ),
          throwsA(
            isA<LocalIdentityException>().having(
              (error) => error.code,
              'code',
              'owner_not_manageable',
            ),
          ),
        );
      },
    );

    test('an employee cannot manage the team', () async {
      final employee = await createEmployee();
      final employeeIdentity = LocalIdentityService(
        database: db,
        crypto: EntitlementCrypto(
          passwordIterations: 1000,
          packageIterations: 1000,
        ),
        clock: FixedClock(DateTime.utc(2026, 3, 1)),
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => ActorContext(principalId: employee.principalId),
        ),
        holder: holder,
      );
      await expectLater(
        employeeIdentity.principals(),
        throwsA(isA<LocalAuthorizationException>()),
      );
      await expectLater(
        employeeIdentity.setPrincipalActive(
          principalId: employee.principalId,
          active: false,
        ),
        throwsA(isA<LocalAuthorizationException>()),
      );
    });

    test(
      'factory contact details are customer-safe and permission-guarded',
      () async {
        await db.database.update('factory_profile', {
          'address': 'Industrial Zone',
          'phone': '+200000000',
        }, where: 'id = 1');
        final invitation = await identity.createInvitation(role: 'CUSTOMER');
        final customer = await identity.redeemInvitation(
          code: invitation.code!,
          subject: 'customer-one',
          password: 'customer-password-1',
        );
        final catalog = LocalCustomerCatalogRepository(
          db,
          authorization: LocalAuthorizationService(
            db,
            fallbackActor: () =>
                ActorContext(principalId: customer.principalId),
          ),
        );
        final info = await catalog.factoryInfo();
        expect(info.name, 'Test Factory');
        expect(info.address, 'Industrial Zone');
        expect(info.phone, '+200000000');

        final employee = await createEmployee();
        final denied = LocalCustomerCatalogRepository(
          db,
          authorization: LocalAuthorizationService(
            db,
            fallbackActor: () =>
                ActorContext(principalId: employee.principalId),
          ),
        );
        await expectLater(
          denied.factoryInfo(),
          throwsA(isA<LocalAuthorizationException>()),
        );
      },
    );
  });

  group('local backup file storage', () {
    test('replaces the latest backup in place and keeps one file', () async {
      final directory = await Directory.systemTemp.createTemp('mfb-test');
      addTearDown(() => directory.delete(recursive: true));
      final storage = LocalBackupStorage(
        documentsDirectory: () async => directory,
      );
      final first = await storage.writeNew(
        fileName: 'factory-backup.mfb',
        content: 'one',
      );
      final second = await storage.writeNew(
        fileName: 'factory-backup.mfb',
        content: 'two',
      );
      expect(second.path, first.path);
      expect(second.name, 'factory-backup.mfb');
      expect(await storage.read(second), 'two');

      // A legacy file from an older build is removed once a new backup exists.
      final legacy = await storage.writeNew(
        fileName: 'factory-backup-legacy.mfb',
        content: 'old',
      );
      await storage.writeNew(fileName: 'factory-backup.mfb', content: 'three');
      await storage.keepOnly(second);
      expect(await storage.list(), hasLength(1));
      await expectLater(
        storage.read(legacy),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('Google Drive REST client', () {
    test('lists encrypted backup files from the app folder', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/drive/v3/files') {
          if (request.url.queryParameters['q']!.contains("mimeType = ")) {
            return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'folder-1', 'name': 'Manufacturing ERP'},
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'files': [
                {
                  'id': 'backup-1',
                  'name': 'factory-backup.mfb',
                  'size': '120',
                  'modifiedTime': '2026-03-01T00:00:00.000Z',
                  'sha256Checksum': 'abc',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('', 404);
      });
      final api = GoogleDriveApi(httpClient: client, accessToken: 'token');
      final files = await api.listBackups();
      expect(files, hasLength(1));
      expect(files.single.name, 'factory-backup.mfb');
      expect(files.single.sha256, 'abc');
    });

    test('upload rejects a checksum mismatch and deletes the upload', () async {
      var deleted = false;
      final client = MockClient((request) async {
        if (request.url.path == '/drive/v3/files' && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'files': [
                {'id': 'folder-1', 'name': 'Manufacturing ERP'},
              ],
            }),
            200,
          );
        }
        if (request.url.path.startsWith('/upload/drive/v3/files')) {
          return http.Response(
            jsonEncode({
              'id': 'backup-1',
              'name': 'factory-backup.mfb',
              'sha256Checksum': 'wrong',
            }),
            200,
          );
        }
        if (request.url.path == '/drive/v3/files/backup-1' &&
            request.method == 'DELETE') {
          deleted = true;
          return http.Response('', 204);
        }
        return http.Response('', 404);
      });
      final api = GoogleDriveApi(httpClient: client, accessToken: 'token');
      final bytes = Uint8List.fromList(utf8.encode('encrypted'));
      final sha = await _sha256Hex(bytes);
      await expectLater(
        api.uploadBackup(name: 'factory-backup.mfb', bytes: bytes, sha256: sha),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'integrityMismatch',
          ),
        ),
      );
      expect(deleted, isTrue);
    });

    test('download verifies the Drive checksum', () async {
      final bytes = utf8.encode('encrypted-backup');
      final sha = await _sha256Hex(bytes);
      final client = MockClient((request) async {
        if (request.url.path == '/drive/v3/files/backup-1') {
          return http.Response.bytes(bytes, 200);
        }
        return http.Response('', 404);
      });
      final api = GoogleDriveApi(httpClient: client, accessToken: 'token');
      final downloaded = await api.downloadBackup(
        DriveBackupFile(
          id: 'backup-1',
          name: 'factory-backup.mfb',
          size: bytes.length,
          modifiedAt: DateTime.utc(2026, 3, 1),
          sha256: sha,
        ),
      );
      expect(downloaded, bytes);
      await expectLater(
        api.downloadBackup(
          DriveBackupFile(
            id: 'backup-1',
            name: 'factory-backup.mfb',
            size: bytes.length,
            modifiedAt: DateTime.utc(2026, 3, 1),
            sha256: '0' * 64,
          ),
        ),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'integrityMismatch',
          ),
        ),
      );
    });

    test('401, 500, and network failures map to honest error codes', () async {
      for (final entry in [
        (401, 'unauthorized'),
        (403, 'forbidden'),
        (500, 'unavailable'),
      ]) {
        final api = GoogleDriveApi(
          httpClient: MockClient((_) async => http.Response('', entry.$1)),
          accessToken: 'token',
        );
        await expectLater(
          api.account(),
          throwsA(
            isA<DriveException>().having(
              (error) => error.code,
              'code',
              entry.$2,
            ),
          ),
        );
      }
      final interrupted = GoogleDriveApi(
        httpClient: MockClient(
          (_) async => throw http.ClientException('offline'),
        ),
        accessToken: 'token',
      );
      await expectLater(
        interrupted.account(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'interrupted',
          ),
        ),
      );
    });
  });

  group('Drive backup orchestration', () {
    test('requires a connected account', () async {
      final service = DriveBackupService(
        auth: _FakeAuth(tokens: 0),
        apiFactory: (_) => _FakeDriveApi(uploadedSha: ''),
      );
      await expectLater(
        service.listBackups(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'notConnected',
          ),
        ),
      );
    });

    test('uploads only the already-encrypted backup text', () async {
      final bytes = Uint8List.fromList(utf8.encode('{"format":"encrypted"}'));
      final sha = await _sha256Hex(bytes);
      final api = _FakeDriveApi(uploadedSha: sha);
      final service = DriveBackupService(
        auth: _FakeAuth(),
        apiFactory: (_) => api,
      );
      final file = await service.uploadBackup(
        fileName: 'factory-backup.mfb',
        backupText: '{"format":"encrypted"}',
      );
      expect(file.sha256, sha);
      expect(file.name, 'factory-backup.mfb');
    });

    test('keeps only the newest backup on Drive', () async {
      final bytes = Uint8List.fromList(utf8.encode('new-backup'));
      final sha = await _sha256Hex(bytes);
      final api = _FakeDriveApi(uploadedSha: sha);
      api.files.addAll([
        DriveBackupFile(
          id: 'old-1',
          name: 'factory-backup.mfb',
          size: 10,
          modifiedAt: DateTime.utc(2026, 2, 1),
          sha256: 'old',
        ),
        DriveBackupFile(
          id: 'old-legacy',
          name: 'factory-backup-2026-01-01.mfb',
          size: 10,
          modifiedAt: DateTime.utc(2026, 1, 1),
          sha256: 'old',
        ),
        DriveBackupFile(
          id: 'unrelated',
          name: 'notes.txt',
          size: 3,
          modifiedAt: DateTime.utc(2026, 1, 1),
          sha256: 'other',
        ),
      ]);
      final service = DriveBackupService(
        auth: _FakeAuth(tokens: 10),
        apiFactory: (_) => api,
      );
      final uploaded = await service.uploadBackup(
        fileName: 'factory-backup.mfb',
        backupText: 'new-backup',
      );
      await service.pruneOldBackups(uploaded.id, uploaded.name);

      expect(api.deletedIds, containsAll(['old-1', 'old-legacy']));
      expect(api.deletedIds, isNot(contains('unrelated')));
      final remaining = await service.listBackups();
      expect(remaining, hasLength(2));
      expect(
        remaining.map((file) => file.id),
        containsAll([uploaded.id, 'unrelated']),
      );
      expect(remaining.map((file) => file.id), isNot(contains('old-1')));
    });

    test('downloads and re-verifies integrity before returning text', () async {
      final bytes = utf8.encode('{"encrypted":true}');
      final sha = await _sha256Hex(bytes);
      final api = _FakeDriveApi(
        uploadedSha: sha,
        downloadBytes: bytes,
        downloadSha: sha,
      );
      final service = DriveBackupService(
        auth: _FakeAuth(),
        apiFactory: (_) => api,
      );
      final text = await service.downloadBackup(
        DriveBackupFile(
          id: 'backup-1',
          name: 'factory-backup.mfb',
          size: bytes.length,
          modifiedAt: DateTime.utc(2026, 3, 1),
          sha256: sha,
        ),
      );
      expect(text, '{"encrypted":true}');
      await expectLater(
        service.downloadBackup(
          DriveBackupFile(
            id: 'backup-1',
            name: 'factory-backup.mfb',
            size: bytes.length,
            modifiedAt: DateTime.utc(2026, 3, 1),
            sha256: 'bad',
          ),
        ),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'integrityMismatch',
          ),
        ),
      );
    });

    test(
      'clears the rejected token and renews silently once after a 401',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('backup'));
        final sha = await _sha256Hex(bytes);
        final api = _FakeDriveApi(uploadedSha: sha)..unauthorizedRemaining = 1;
        final auth = _FakeAuth(tokens: 2);
        final service = DriveBackupService(auth: auth, apiFactory: (_) => api);
        final files = await service.listBackups();
        expect(files, isEmpty);
        expect(auth.tokenCalls, 2);
        expect(auth.clearedTokens, ['token-1']);
        expect(auth.connectCalls, 0);
      },
    );

    test('AUTH_REQUIRED stops the cloud call without launching a UI', () async {
      final auth = _FakeAuth(silentError: 'authRequired');
      final service = DriveBackupService(
        auth: auth,
        apiFactory: (_) => _FakeDriveApi(uploadedSha: ''),
      );
      await expectLater(
        service.listBackups(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'authRequired',
          ),
        ),
      );
      expect(auth.connectCalls, 0);
    });

    test(
      'interrupted upload keeps the previously verified Drive file',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('new-backup'));
        final sha = await _sha256Hex(bytes);
        final oldFile = DriveBackupFile(
          id: 'old-1',
          name: 'factory-backup.mfb',
          size: 9,
          modifiedAt: DateTime.utc(2026, 2, 1),
          sha256: 'old-sha',
        );
        final api = _FakeDriveApi(
          uploadedSha: sha,
          uploadFailure: const DriveException(
            'interrupted',
            'Upload interrupted.',
          ),
        )..files.add(oldFile);
        final service = DriveBackupService(
          auth: _FakeAuth(),
          apiFactory: (_) => api,
        );
        await expectLater(
          service.uploadBackup(
            fileName: 'factory-backup.mfb',
            backupText: 'new-backup',
          ),
          throwsA(
            isA<DriveException>().having(
              (error) => error.code,
              'code',
              'interrupted',
            ),
          ),
        );
        expect(api.files, [oldFile]);
        expect(api.deletedIds, isEmpty);
      },
    );
  });

  group('Google Drive authorization (mocked platform)', () {
    test('unavailable gateway does not invent a connection', () async {
      const gateway = UnavailableDriveAuthGateway();
      expect(gateway.isConfigured, isFalse);
      expect(gateway.configurationHintKey, 'driveNotConfigured');
      expect(await gateway.accessToken(), isNull);
      expect(await gateway.storedAccountLabel(), isNull);
      await expectLater(
        gateway.connect(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'notConfigured',
          ),
        ),
      );
    });

    test(
      'silent token uses only the background-safe platform method',
      () async {
        final platform = _FakePlatform();
        final apiCalls = <String>[];
        final gateway = GoogleDriveAuthGateway(
          platform: platform,
          secretStore: InMemorySecretStore(),
          apiFactory: (token) {
            apiCalls.add(token);
            return _FakeDriveApi(uploadedSha: '');
          },
        );
        final token = await gateway.accessToken();
        expect(token?.accessToken, 'platform-token');
        expect(platform.silentCalls, 1);
        expect(platform.connectCalls, 0);
        expect(apiCalls, isEmpty);
      },
    );

    test(
      'interactive consent is the only UI path and stores a label',
      () async {
        final platform = _FakePlatform();
        final store = InMemorySecretStore();
        final gateway = GoogleDriveAuthGateway(
          platform: platform,
          secretStore: store,
          apiFactory: (_) => _FakeDriveApi(uploadedSha: ''),
        );
        final account = await gateway.connect();
        expect(account?.label, 'owner@example.com');
        expect(platform.connectCalls, 1);
        expect(platform.silentCalls, 0);
        expect(await gateway.storedAccountLabel(), 'owner@example.com');
        expect(await store.read('drive_account_label'), 'owner@example.com');
      },
    );

    test('AUTH_REQUIRED is surfaced without falling back to consent', () async {
      final platform = _FakePlatform(silentError: 'authRequired');
      final gateway = GoogleDriveAuthGateway(
        platform: platform,
        secretStore: InMemorySecretStore(),
        apiFactory: (_) => _FakeDriveApi(uploadedSha: ''),
      );
      await expectLater(
        gateway.accessToken(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'authRequired',
          ),
        ),
      );
      expect(platform.silentCalls, 1);
      expect(platform.connectCalls, 0);
    });

    test(
      'disconnect revokes access and clears only the stored label',
      () async {
        final platform = _FakePlatform();
        final store = InMemorySecretStore();
        final api = _FakeDriveApi(uploadedSha: '');
        final gateway = GoogleDriveAuthGateway(
          platform: platform,
          secretStore: store,
          apiFactory: (_) => api,
        );
        await gateway.connect();
        expect(await gateway.storedAccountLabel(), isNotNull);
        await gateway.disconnect();
        expect(platform.disconnectCalls, 1);
        expect(await gateway.storedAccountLabel(), isNull);
        expect(await store.read('drive_account_label'), isNull);
        expect(api.deletedIds, isEmpty);
        expect(api.files, isEmpty);
      },
    );
  });

  group('Android plugin bridge (mocked MethodChannel)', () {
    test('maps AUTH_REQUIRED to the stable gateway code', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(DriveAuthAndroid.channel, (
        call,
      ) async {
        methods.add(call.method);
        throw PlatformException(
          code: DriveAuthAndroid.authRequired,
          message: 'consent needed',
        );
      });
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(DriveAuthAndroid.channel, null),
      );
      const platform = AndroidDriveAuthPlatform();
      await expectLater(
        platform.silentToken(),
        throwsA(
          isA<DriveException>().having(
            (error) => error.code,
            'code',
            'authRequired',
          ),
        ),
      );
      expect(methods, ['silentToken']);
    });

    test('disconnect calls revokeAccess on the native plugin', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(DriveAuthAndroid.channel, (
        call,
      ) async {
        methods.add(call.method);
        return null;
      });
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(DriveAuthAndroid.channel, null),
      );
      const platform = AndroidDriveAuthPlatform();
      await platform.disconnect();
      expect(methods, ['revokeAccess']);
    });
  });

  group('Android plugin registration (source-level, not a device test)', () {
    test('main engine and WorkManager engine use the generated registrant', () {
      final registrant = File(
        'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java',
      ).readAsStringSync();
      expect(
        registrant,
        contains(
          'new com.paperfactory.erp.drive_auth_android.DriveAuthAndroidPlugin()',
        ),
      );
      expect(
        registrant,
        contains('dev.fluttercommunity.workmanager.WorkmanagerPlugin'),
      );
      expect(registrant, isNot(contains('flutter_web_auth_2')));

      final dependencies = jsonDecode(
        File('.flutter-plugins-dependencies').readAsStringSync(),
      ) as Map<String, Object?>;
      final plugins = dependencies['plugins'] as Map<String, Object?>;
      final androidPlugins = (plugins['android'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        androidPlugins.map((plugin) => plugin['name']),
        contains('drive_auth_android'),
      );
      final workmanager = androidPlugins.firstWhere(
        (plugin) => plugin['name'] == 'workmanager_android',
      );
      final workerPath =
          '${workmanager['path']}'
          'android/src/main/kotlin/dev/fluttercommunity/workmanager/BackgroundWorker.kt';
      final worker = File(workerPath).readAsStringSync();
      expect(worker, contains('FlutterEngine(applicationContext)'));
      expect(worker, contains('WorkmanagerPlugin::class.java'));
    });
  });

  group('Real Android device verification (manual; skipped here)', () {
    const reason =
        'Requires a physical Android device, Google Play services, '
        'a granted test account, and external Google Cloud Console setup.';

    test(
      'WorkManager obtains a silent token with no UI on a locked device',
      () {},
      skip: reason,
    );
    test(
      'foreground consent starts only from the Settings screen',
      () {},
      skip: reason,
    );
    test(
      'a rejected access token is cleared and renewed silently once',
      () {},
      skip: reason,
    );
    test(
      'a new encrypted file is uploaded and verified before the old file is deleted',
      () {},
      skip: reason,
    );
    test(
      'disconnect revokes all granted scopes and clears cached tokens',
      () {},
      skip: reason,
    );
  });
}
