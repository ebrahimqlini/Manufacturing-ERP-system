import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'secret_store.dart';

/// User-facing Google Drive error with a stable code.
class DriveException implements Exception {
  const DriveException(this.code, this.message);

  final String code;
  final String message;

  String get messageKey => 'driveError_$code';

  @override
  String toString() => message;
}

/// The connected Google account, used only for an honest status label.
class DriveAccount {
  const DriveAccount({required this.id, required this.label});

  final String id;
  final String label;
}

/// A remote encrypted backup file. [sha256] is the Drive-reported checksum of
/// the uploaded bytes; it is verified again after download.
class DriveBackupFile {
  const DriveBackupFile({
    required this.id,
    required this.name,
    required this.size,
    required this.modifiedAt,
    required this.sha256,
  });

  final String id;
  final String name;
  final int size;
  final DateTime modifiedAt;
  final String? sha256;
}

/// A short-lived access token from Google Identity Services. Refresh tokens
/// are never requested, stored, or sent to a backend.
class DriveAccessToken {
  const DriveAccessToken({required this.accessToken, required this.expiresAt});

  final String accessToken;
  final DateTime expiresAt;
}

/// Platform authorization surface implemented by the local Android plugin.
abstract class DriveAuthPlatform {
  /// Obtains a token with `applicationContext` and no UI. Safe in WorkManager.
  Future<DriveAccessToken> silentToken();

  /// Interactive consent. Only valid from a foreground Activity.
  Future<DriveAccessToken> connect();

  /// Removes one invalid token from the Google Play services cache.
  Future<void> clearToken(String token);

  /// Revokes all scopes granted to this application and clears cached tokens.
  Future<void> disconnect();
}

/// Authorization contract used by [DriveBackupService] and the settings UI.
abstract class DriveAuthGateway {
  bool get isConfigured;

  /// Localization key explaining how to configure Drive when unavailable.
  String get configurationHintKey;

  /// The only interactive authorization entry point.
  Future<DriveAccount?> connect();

  /// Silent token acquisition for foreground and background callers.
  Future<DriveAccessToken?> accessToken();

  Future<void> clearToken(String token);

  Future<void> disconnect();

  Future<String?> storedAccountLabel();
}

/// Honest fallback for builds where Drive is not enabled.
class UnavailableDriveAuthGateway implements DriveAuthGateway {
  const UnavailableDriveAuthGateway();

  @override
  bool get isConfigured => false;

  @override
  String get configurationHintKey => 'driveNotConfigured';

  @override
  Future<DriveAccount?> connect() async {
    throw const DriveException(
      'notConfigured',
      'Google Drive is not enabled in this build.',
    );
  }

  @override
  Future<DriveAccessToken?> accessToken() async => null;

  @override
  Future<void> clearToken(String token) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> storedAccountLabel() async => null;
}

/// Google Identity Services gateway backed by the local Android plugin.
///
/// This deliberately stores only the account label. The access token is held
/// by Google Play services and refreshed on demand by `authorize()` while the
/// user's `drive.file` grant remains available. No custom URI scheme, PKCE,
/// code exchange, refresh-token storage, or backend server is involved.
class GoogleDriveAuthGateway implements DriveAuthGateway {
  GoogleDriveAuthGateway({
    required this.platform,
    required this.secretStore,
    required this.apiFactory,
  });

  static const String _accountLabelKey = 'drive_account_label';

  final DriveAuthPlatform platform;
  final SecretStore secretStore;
  final DriveApi Function(String accessToken) apiFactory;

  @override
  bool get isConfigured => true;

  @override
  String get configurationHintKey => 'driveNotConfigured';

  @override
  Future<DriveAccount?> connect() async {
    final token = await platform.connect();
    final account = await apiFactory(token.accessToken).account();
    await secretStore.write(_accountLabelKey, account.label);
    return account;
  }

  @override
  Future<DriveAccessToken?> accessToken() => platform.silentToken();

  @override
  Future<void> clearToken(String token) => platform.clearToken(token);

  @override
  Future<void> disconnect() async {
    await platform.disconnect();
    await secretStore.delete(_accountLabelKey);
  }

  @override
  Future<String?> storedAccountLabel() => secretStore.read(_accountLabelKey);
}

/// The Drive REST operations required by the backup feature.
///
/// Kept abstract so the upload/list/download/integrity orchestration can be
/// tested without a live Google account.
abstract class DriveApi {
  Future<DriveAccount> account();

  Future<List<DriveBackupFile>> listBackups();

  Future<DriveBackupFile> uploadBackup({
    required String name,
    required Uint8List bytes,
    required String sha256,
  });

  Future<Uint8List> downloadBackup(DriveBackupFile file);

  Future<void> deleteBackup(String fileId);
}

/// Google Drive v3 REST implementation over HTTPS.
///
/// Uses the `drive.file` scope so the app can only see files it created or
/// that were explicitly opened with it. Backups are stored in a dedicated
/// folder and are always the already-encrypted `.mfb` document; raw database
/// bytes are never sent.
class GoogleDriveApi implements DriveApi {
  GoogleDriveApi({
    required http.Client httpClient,
    required this.accessToken,
    this.folderName = 'Manufacturing ERP',
  }) : _http = httpClient;

  static const String _apiBase = 'https://www.googleapis.com/drive/v3';
  static const String _uploadBase =
      'https://www.googleapis.com/upload/drive/v3';

  final http.Client _http;
  final String accessToken;
  final String folderName;
  String? _folderId;

  Map<String, String> get _headers => {'Authorization': 'Bearer $accessToken'};

  @override
  Future<DriveAccount> account() async {
    final uri = Uri.parse('$_apiBase/about').replace(
      queryParameters: {
        'fields': 'user(displayName,emailAddress,permissionId)',
      },
    );
    final response = await _get(uri);
    final decoded = _decodeMap(response.body);
    final user = decoded['user'];
    if (user is! Map) {
      throw const DriveException(
        'unexpectedResponse',
        'Google Drive did not return account information.',
      );
    }
    final email = user['emailAddress']?.toString() ?? '';
    final name = user['displayName']?.toString() ?? '';
    final id = user['permissionId']?.toString() ?? email;
    return DriveAccount(
      id: id,
      label: email.isNotEmpty
          ? email
          : name.isNotEmpty
          ? name
          : 'Google Drive',
    );
  }

  @override
  Future<List<DriveBackupFile>> listBackups() async {
    final folderId = await _ensureFolder();
    final uri = Uri.parse('$_apiBase/files').replace(
      queryParameters: {
        'q':
            "'$folderId' in parents and trashed = false and "
            "name contains '.mfb'",
        'fields': 'files(id,name,size,modifiedTime,sha256Checksum)',
        'orderBy': 'modifiedTime desc',
        'pageSize': '100',
      },
    );
    final response = await _get(uri);
    final decoded = _decodeMap(response.body);
    final files = decoded['files'];
    if (files is! List) {
      throw const DriveException(
        'unexpectedResponse',
        'Google Drive returned an unreadable file list.',
      );
    }
    return files.whereType<Map>().map((file) {
      final size = file['size'];
      final modified = DateTime.tryParse(
        file['modifiedTime']?.toString() ?? '',
      );
      return DriveBackupFile(
        id: file['id']?.toString() ?? '',
        name: file['name']?.toString() ?? '',
        size: size is String ? int.tryParse(size) ?? 0 : (size as int? ?? 0),
        modifiedAt: modified ?? DateTime.fromMillisecondsSinceEpoch(0),
        sha256: file['sha256Checksum']?.toString(),
      );
    }).toList();
  }

  @override
  Future<DriveBackupFile> uploadBackup({
    required String name,
    required Uint8List bytes,
    required String sha256,
  }) async {
    final folderId = await _ensureFolder();
    const boundary = 'manufacturing-erp-backup-boundary';
    final metadata = jsonEncode({
      'name': name,
      'parents': [folderId],
      'mimeType': 'application/octet-stream',
    });
    final body = BytesBuilder(copy: false)
      ..add(utf8.encode('--$boundary\r\n'))
      ..add(
        utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'),
      )
      ..add(utf8.encode(metadata))
      ..add(utf8.encode('\r\n--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: application/octet-stream\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final uri = Uri.parse('$_uploadBase/files').replace(
      queryParameters: {
        'uploadType': 'multipart',
        'fields': 'id,name,size,modifiedTime,sha256Checksum',
      },
    );
    final response = await _postBytes(
      uri,
      body.takeBytes(),
      contentType: 'multipart/related; boundary=$boundary',
    );
    final decoded = _decodeMap(response.body);
    final uploaded = _fileFrom(decoded);
    if (uploaded.sha256 == null ||
        uploaded.sha256!.toLowerCase() != sha256.toLowerCase()) {
      // Never report a successful backup whose bytes cannot be verified.
      try {
        if (uploaded.id.isNotEmpty) await deleteBackup(uploaded.id);
      } catch (_) {
        // The mismatch error below remains the primary failure.
      }
      throw const DriveException(
        'integrityMismatch',
        'The uploaded backup failed its integrity check.',
      );
    }
    return uploaded;
  }

  @override
  Future<Uint8List> downloadBackup(DriveBackupFile file) async {
    if (file.sha256 == null) {
      throw const DriveException(
        'integrityUnavailable',
        'Google Drive did not provide a checksum for this backup.',
      );
    }
    final uri = Uri.parse('$_apiBase/files/${file.id}')
        .replace(queryParameters: {'alt': 'media'});
    final response = await _send(() => _http.get(uri, headers: _headers));
    final bytes = response.bodyBytes;
    final actual = await _sha256Hex(bytes);
    if (actual.toLowerCase() != file.sha256!.toLowerCase()) {
      throw const DriveException(
        'integrityMismatch',
        'The downloaded backup failed its integrity check.',
      );
    }
    return bytes;
  }

  @override
  Future<void> deleteBackup(String fileId) async {
    final uri = Uri.parse('$_apiBase/files/$fileId');
    await _send(() => _http.delete(uri, headers: _headers));
  }

  Future<String> _ensureFolder() async {
    if (_folderId != null) return _folderId!;
    final query = Uri.parse('$_apiBase/files').replace(
      queryParameters: {
        'q':
            "name = '$folderName' and "
            "mimeType = 'application/vnd.google-apps.folder' and "
            'trashed = false and '
            "'root' in parents",
        'fields': 'files(id,name)',
        'pageSize': '1',
      },
    );
    final listResponse = await _get(query);
    final list = _decodeMap(listResponse.body)['files'];
    if (list is List && list.isNotEmpty && list.first is Map) {
      final id = (list.first as Map)['id']?.toString();
      if (id != null && id.isNotEmpty) {
        _folderId = id;
        return id;
      }
    }
    final createUri = Uri.parse('$_apiBase/files')
        .replace(queryParameters: {'fields': 'id'});
    final createResponse = await _postJson(createUri, {
      'name': folderName,
      'mimeType': 'application/vnd.google-apps.folder',
      'parents': ['root'],
    });
    final id = _decodeMap(createResponse.body)['id']?.toString();
    if (id == null || id.isEmpty) {
      throw const DriveException(
        'destinationUnavailable',
        'The Google Drive backup folder could not be created.',
      );
    }
    _folderId = id;
    return id;
  }

  DriveBackupFile _fileFrom(Map<String, Object?> decoded) {
    final size = decoded['size'];
    final modified = DateTime.tryParse(
      decoded['modifiedTime']?.toString() ?? '',
    );
    return DriveBackupFile(
      id: decoded['id']?.toString() ?? '',
      name: decoded['name']?.toString() ?? '',
      size: size is String ? int.tryParse(size) ?? 0 : (size as int? ?? 0),
      modifiedAt: modified ?? DateTime.fromMillisecondsSinceEpoch(0),
      sha256: decoded['sha256Checksum']?.toString(),
    );
  }

  Future<http.Response> _get(Uri uri) =>
      _send(() => _http.get(uri, headers: _headers));

  Future<http.Response> _postJson(Uri uri, Map<String, Object?> body) => _send(
    () => _http.post(
      uri,
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    ),
  );

  Future<http.Response> _postBytes(
    Uri uri,
    Uint8List body, {
    required String contentType,
  }) => _send(
    () => _http.post(
      uri,
      headers: {..._headers, 'Content-Type': contentType},
      body: body,
    ),
  );

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    http.Response response;
    try {
      response = await request();
    } on http.ClientException catch (_) {
      throw const DriveException(
        'interrupted',
        'The Google Drive transfer was interrupted. Nothing was lost locally.',
      );
    } catch (_) {
      throw const DriveException(
        'interrupted',
        'The Google Drive transfer was interrupted. Nothing was lost locally.',
      );
    }
    if (response.statusCode == 401) {
      throw const DriveException(
        'unauthorized',
        'Google Drive authorization is no longer valid.',
      );
    }
    if (response.statusCode == 403) {
      throw const DriveException(
        'forbidden',
        'This Google account cannot write to the selected Drive folder.',
      );
    }
    if (response.statusCode == 404) {
      throw const DriveException(
        'notFound',
        'The Google Drive item was not found.',
      );
    }
    if (response.statusCode == 429 || response.statusCode >= 500) {
      throw const DriveException(
        'unavailable',
        'Google Drive is temporarily unavailable. Try again later.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DriveException(
        'requestFailed',
        'Google Drive rejected the request (${response.statusCode}).',
      );
    }
    return response;
  }

  Map<String, Object?> _decodeMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry(key.toString(), value as Object?),
        );
      }
    } catch (_) {
      // Falls through to the user-facing error below.
    }
    throw const DriveException(
      'unexpectedResponse',
      'Google Drive returned an unreadable response.',
    );
  }

  Future<String> _sha256Hex(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return hash.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

/// Orchestrates encrypted-backup upload/download with integrity checks.
///
/// Local backup/restore remains fully usable when Drive is unconfigured or
/// offline; this service only handles the explicitly approved file exchange.
class DriveBackupService {
  DriveBackupService({required this.auth, required this.apiFactory});

  final DriveAuthGateway auth;
  final DriveApi Function(String accessToken) apiFactory;

  bool get isConfigured => auth.isConfigured;

  String get configurationHintKey => auth.configurationHintKey;

  Future<DriveAccount?> connect() => auth.connect();

  Future<void> disconnect() => auth.disconnect();

  Future<String?> accountLabel() => auth.storedAccountLabel();

  Future<List<DriveBackupFile>> listBackups() =>
      _withApi((api) => api.listBackups());

  /// Uploads the already-encrypted backup text. The returned file is only
  /// produced after Drive confirms a matching SHA-256 checksum.
  Future<DriveBackupFile> uploadBackup({
    required String fileName,
    required String backupText,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(backupText));
    final sha256 = await _sha256Hex(bytes);
    return _withApi(
      (api) => api.uploadBackup(name: fileName, bytes: bytes, sha256: sha256),
    );
  }

  Future<void> deleteBackup(String fileId) =>
      _withApi((api) => api.deleteBackup(fileId));

  /// Removes older copies from the app's Drive folder after a new upload was
  /// verified. Only files using this app's backup naming are touched, so
  /// unrelated documents in the same account are left alone.
  Future<void> pruneOldBackups(String keepId, String keepName) async {
    final files = await listBackups();
    for (final file in files) {
      if (file.id == keepId) continue;
      if (file.name != keepName && !file.name.startsWith('factory-backup-')) {
        continue;
      }
      await deleteBackup(file.id);
    }
  }

  /// Downloads and verifies an encrypted backup, returning its text for
  /// [LocalBackupService.inspectBackup]/`validateBackup` before any restore.
  Future<String> downloadBackup(DriveBackupFile file) async {
    final bytes = await _withApi((api) => api.downloadBackup(file));
    final expected = file.sha256;
    if (expected == null) {
      throw const DriveException(
        'integrityUnavailable',
        'Google Drive did not provide a checksum for this backup.',
      );
    }
    final actual = await _sha256Hex(bytes);
    if (actual.toLowerCase() != expected.toLowerCase()) {
      throw const DriveException(
        'integrityMismatch',
        'The downloaded backup failed its integrity check.',
      );
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      throw const DriveException(
        'corruptDownload',
        'The downloaded backup is not readable text.',
      );
    }
  }

  Future<T> _withApi<T>(Future<T> Function(DriveApi api) action) async {
    final token = await auth.accessToken();
    if (token == null) {
      throw const DriveException(
        'notConnected',
        'Connect a Google Drive account before using cloud backups.',
      );
    }
    try {
      return await action(apiFactory(token.accessToken));
    } on DriveException catch (error) {
      if (error.code != 'unauthorized') rethrow;
      // One bounded recovery: invalidate the rejected token, ask Google
      // Identity Services for a fresh one silently, and never loop again.
      try {
        await auth.clearToken(token.accessToken);
      } catch (_) {
        // A cache miss must not hide the original 401 if the retry still fails.
      }
      final refreshed = await auth.accessToken();
      if (refreshed == null) rethrow;
      return action(apiFactory(refreshed.accessToken));
    }
  }

  Future<String> _sha256Hex(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return hash.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}
