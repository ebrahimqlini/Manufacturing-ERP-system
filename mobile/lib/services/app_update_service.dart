import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Runtime identity of the installed application.
class AppIdentity {
  const AppIdentity({
    required this.packageId,
    required this.versionName,
    required this.versionCode,
  });

  final String packageId;
  final String versionName;
  final int versionCode;
}

/// Published release metadata exactly as returned by the License Server.
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.id,
    required this.packageId,
    required this.channel,
    required this.versionCode,
    required this.versionName,
    required this.releaseNotes,
    required this.fileSize,
    required this.sha256,
    required this.certificateSha256,
    required this.status,
    required this.publishedAt,
  });

  final int id;
  final String packageId;
  final String channel;
  final int versionCode;
  final String versionName;
  final String releaseNotes;
  final int fileSize;
  final String sha256;

  /// Optional: v2/v3-only APKs legitimately have no v1 certificate. This is
  /// metadata, never publisher authentication.
  final String? certificateSha256;
  final String status;
  final String? publishedAt;

  factory AppReleaseInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final packageId = json['package_id'];
    final channel = json['channel'];
    final versionCode = json['version_code'];
    final versionName = json['version_name'];
    final releaseNotes = json['release_notes'];
    final fileSize = json['file_size'];
    final sha256 = json['sha256'];
    final certificate = json['certificate_sha256'];
    final status = json['status'];
    final publishedAt = json['published_at'];
    if (id is! int ||
        packageId is! String ||
        channel is! String ||
        versionCode is! int ||
        versionName is! String ||
        releaseNotes is! String ||
        fileSize is! int ||
        sha256 is! String ||
        status is! String ||
        (certificate != null && certificate is! String) ||
        (publishedAt != null && publishedAt is! String)) {
      throw const FormatException('Invalid release metadata.');
    }
    return AppReleaseInfo(
      id: id,
      packageId: packageId,
      channel: channel,
      versionCode: versionCode,
      versionName: versionName,
      releaseNotes: releaseNotes,
      fileSize: fileSize,
      sha256: AppUpdateService.normalizeSha256(sha256),
      certificateSha256: certificate as String?,
      status: status,
      publishedAt: publishedAt as String?,
    );
  }
}

enum AppUpdateFailure {
  unsupportedPackage,
  network,
  timeout,
  malformedResponse,
  serverError,
  downloadRejected,
  sizeMismatch,
  checksumMismatch,
  storageFailure,
  duplicateRequest,
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.failure, this.message);

  final AppUpdateFailure failure;
  final String message;

  @override
  String toString() => 'AppUpdateException($failure): $message';
}

/// Independent update client for the License Server release endpoints.
///
/// It never uses licensing classes and never gates ERP access. Only the
/// `.licensetest` package on the fixed `test` channel is supported.
class AppUpdateService {
  AppUpdateService({
    required this.serverBaseUrl,
    required this.identity,
    http.Client? httpClient,
    Future<Directory> Function()? cacheDirectory,
    this.timeout = const Duration(seconds: 20),
  }) : _http = httpClient ?? http.Client(),
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory;

  static const String supportedPackageId =
      'com.paperfactory.erp.paper_factory_mobile.licensetest';
  static const String channelTest = 'test';
  static const String channel = channelTest;

  final Uri serverBaseUrl;
  final AppIdentity identity;
  final Duration timeout;
  final http.Client _http;
  final Future<Directory> Function() _cacheDirectory;
  bool _busy = false;

  static bool isNewerVersion(int serverVersionCode, int installedVersionCode) =>
      serverVersionCode > installedVersionCode;

  static String normalizeSha256(String value) {
    final normalized = value.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalized)) {
      throw const FormatException('Invalid SHA-256 value.');
    }
    return normalized;
  }

  void _requireSupportedPackage() {
    if (identity.packageId != supportedPackageId) {
      throw const AppUpdateException(
        AppUpdateFailure.unsupportedPackage,
        'Updates are not supported for this application package.',
      );
    }
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    var basePath = serverBaseUrl.path.endsWith('/')
        ? serverBaseUrl.path.substring(0, serverBaseUrl.path.length - 1)
        : serverBaseUrl.path;
    if (basePath.endsWith('/api/v1')) {
      basePath = basePath.substring(0, basePath.length - '/api/v1'.length);
    }
    return serverBaseUrl.replace(
      path: '$basePath/api/v1$path',
      queryParameters: query,
    );
  }

  Map<String, String> get _headers => {
    'accept': 'application/json',
    // Verified requirement of the zrok public share for non-browser
    // clients; ignored by the License Server itself.
    'skip_zrok_interstitial': '1',
  };

  /// Returns the newer release, or null when up to date or nothing is
  /// published. Every unsafe case throws [AppUpdateException].
  Future<AppReleaseInfo?> checkForUpdate() async {
    _requireSupportedPackage();
    if (_busy) {
      throw const AppUpdateException(
        AppUpdateFailure.duplicateRequest,
        'An update operation is already running.',
      );
    }
    _busy = true;
    try {
      final response = await _http
          .get(
            _uri('/updates/latest', {
              'package_id': identity.packageId,
              'channel': channel,
            }),
            headers: _headers,
          )
          .timeout(timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Release response is not an object.');
        }
        final release = AppReleaseInfo.fromJson(decoded);
        _requireValidRelease(release, requireNewer: false);
        return isNewerVersion(release.versionCode, identity.versionCode)
            ? release
            : null;
      }
      if (response.statusCode == 404) {
        final reason = _reason(response.body);
        if (reason == 'no_release') return null;
        if (reason == 'unsupported_package') {
          throw const AppUpdateException(
            AppUpdateFailure.unsupportedPackage,
            'Updates are not supported for this application package.',
          );
        }
      }
      throw AppUpdateException(
        AppUpdateFailure.serverError,
        'The update server returned HTTP ${response.statusCode}.',
      );
    } on TimeoutException {
      throw const AppUpdateException(
        AppUpdateFailure.timeout,
        'The update server timed out.',
      );
    } on SocketException {
      throw const AppUpdateException(
        AppUpdateFailure.network,
        'The update server is unreachable.',
      );
    } on http.ClientException {
      throw const AppUpdateException(
        AppUpdateFailure.network,
        'The update server is unreachable.',
      );
    } on FormatException {
      throw const AppUpdateException(
        AppUpdateFailure.malformedResponse,
        'The update server response is invalid.',
      );
    } finally {
      _busy = false;
    }
  }

  void _requireValidRelease(
    AppReleaseInfo release, {
    required bool requireNewer,
  }) {
    if (release.packageId != identity.packageId ||
        release.channel != channel ||
        release.status != 'published' ||
        release.id <= 0 ||
        release.versionCode <= 0 ||
        release.fileSize <= 0) {
      throw const AppUpdateException(
        AppUpdateFailure.malformedResponse,
        'The release metadata is not acceptable for this application.',
      );
    }
    if (requireNewer &&
        !isNewerVersion(release.versionCode, identity.versionCode)) {
      throw const AppUpdateException(
        AppUpdateFailure.malformedResponse,
        'The release is not newer than the installed version.',
      );
    }
  }

  /// Streams the published APK into app cache, verifying size and SHA-256
  /// before exposing it. Partial files are always removed on failure.
  Future<File> downloadUpdate(
    AppReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    _requireSupportedPackage();
    _requireValidRelease(release, requireNewer: true);
    if (_busy) {
      throw const AppUpdateException(
        AppUpdateFailure.duplicateRequest,
        'An update operation is already running.',
      );
    }
    _busy = true;
    File? partial;
    IOSink? sink;
    try {
      final request =
          http.Request('GET', _uri('/updates/releases/${release.id}/download'))
            ..headers.addAll({
              'accept': 'application/vnd.android.package-archive',
              'skip_zrok_interstitial': '1',
            });
      final response = await _http.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        await response.stream.drain<void>();
        throw AppUpdateException(
          AppUpdateFailure.downloadRejected,
          'The update download was rejected (HTTP ${response.statusCode}).',
        );
      }
      final contentType = (response.headers['content-type'] ?? '')
          .toLowerCase();
      if (!contentType.startsWith('application/vnd.android.package-archive')) {
        throw const AppUpdateException(
          AppUpdateFailure.malformedResponse,
          'The update download is not an APK.',
        );
      }
      final headerChecksum = response.headers['x-checksum-sha256'];
      if (headerChecksum != null) {
        final String normalized;
        try {
          normalized = normalizeSha256(headerChecksum);
        } on FormatException {
          throw const AppUpdateException(
            AppUpdateFailure.checksumMismatch,
            'The server checksum is malformed.',
          );
        }
        if (normalized != release.sha256) {
          throw const AppUpdateException(
            AppUpdateFailure.checksumMismatch,
            'The server checksum does not match the release metadata.',
          );
        }
      }

      final cache = await _cacheDirectory();
      final directory = Directory(
        '${cache.path}${Platform.pathSeparator}apk_updates',
      );
      await directory.create(recursive: true);
      partial = File(
        '${directory.path}${Platform.pathSeparator}'
        'update-${release.versionCode}.apk.part',
      );
      if (await partial.exists()) await partial.delete();
      sink = partial.openWrite();

      var received = 0;
      await for (final chunk in response.stream.timeout(timeout)) {
        received += chunk.length;
        if (received > release.fileSize) {
          throw const AppUpdateException(
            AppUpdateFailure.sizeMismatch,
            'The downloaded file is larger than advertised.',
          );
        }
        sink.add(chunk);
        onProgress?.call(received, release.fileSize);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (received != release.fileSize) {
        throw const AppUpdateException(
          AppUpdateFailure.sizeMismatch,
          'The downloaded file size does not match the release metadata.',
        );
      }
      final actual = await sha256.bind(partial.openRead()).first;
      if (actual.toString() != release.sha256) {
        throw const AppUpdateException(
          AppUpdateFailure.checksumMismatch,
          'The downloaded APK failed SHA-256 verification.',
        );
      }
      final completed = File(
        '${directory.path}${Platform.pathSeparator}'
        'update-${release.versionCode}.apk',
      );
      if (await completed.exists()) {
        final previous = File('${completed.path}.previous');
        if (await previous.exists()) await previous.delete();
        await completed.rename(previous.path);
      }
      final result = await partial.rename(completed.path);
      partial = null;
      return result;
    } on TimeoutException {
      throw const AppUpdateException(
        AppUpdateFailure.timeout,
        'The update download timed out.',
      );
    } on SocketException {
      throw const AppUpdateException(
        AppUpdateFailure.network,
        'The update download was interrupted.',
      );
    } on http.ClientException {
      throw const AppUpdateException(
        AppUpdateFailure.network,
        'The update download was interrupted.',
      );
    } on FileSystemException {
      throw const AppUpdateException(
        AppUpdateFailure.storageFailure,
        'The update could not be stored.',
      );
    } finally {
      try {
        await sink?.close();
      } catch (_) {
        // Already failing.
      }
      if (partial != null && await partial.exists()) {
        try {
          await partial.delete();
        } catch (_) {
          // Best effort cleanup.
        }
      }
      _busy = false;
    }
  }

  static String? _reason(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] is Map) {
        final reason = (decoded['detail'] as Map)['reason'];
        if (reason is String) return reason;
      }
    } catch (_) {
      // No safe reason.
    }
    return null;
  }
}
