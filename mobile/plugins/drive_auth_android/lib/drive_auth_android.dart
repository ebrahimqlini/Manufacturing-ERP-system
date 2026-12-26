import 'package:flutter/services.dart';

/// Short-lived access token returned by Google Identity Services.
class DriveAuthToken {
  const DriveAuthToken({required this.accessToken, required this.expiresAt});

  final String accessToken;
  final DateTime expiresAt;
}

/// Stable platform error surfaced to the Dart authorization gateway.
class DriveAuthException implements Exception {
  const DriveAuthException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

/// Dart surface of the local Android `FlutterPlugin`.
///
/// The same channel is registered on the main engine and on the separate
/// WorkManager background engine. Silent authorization never launches UI.
class DriveAuthAndroid {
  const DriveAuthAndroid();

  /// Exposed for mocked MethodChannel tests; production callers use the methods.
  static const MethodChannel channel = MethodChannel('paperfactory/drive_auth');
  static const MethodChannel _channel = channel;

  static const String authRequired = 'AUTH_REQUIRED';
  static const String authCancelled = 'AUTH_CANCELLED';
  static const String authTimeout = 'AUTH_TIMEOUT';
  static const String authUnavailable = 'AUTH_UNAVAILABLE';
  static const String authorizationFailed = 'AUTHORIZATION_FAILED';
  static const String foregroundRequired = 'FOREGROUND_REQUIRED';
  static const String authInProgress = 'AUTH_IN_PROGRESS';

  /// Obtains a fresh access token with `applicationContext`. Intended for
  /// WorkManager and every other silent/background call.
  Future<DriveAuthToken> silentToken() => _token('silentToken');

  /// Interactive consent. Must only be called from a foreground Activity.
  Future<DriveAuthToken> connect() => _token('connect');

  /// Removes one invalid token from the local Google Play services cache.
  Future<void> clearToken(String token) =>
      _voidCall('clearToken', {'token': token});

  /// Revokes all scopes previously granted by the user to this application.
  Future<void> revokeAccess() => _voidCall('revokeAccess');

  Future<DriveAuthToken> _token(String method) async {
    try {
      final response = await _channel.invokeMapMethod<String, Object?>(method);
      final token = response?['accessToken'];
      if (token is! String || token.isEmpty) {
        throw const DriveAuthException(
          authRequired,
          'Google Drive authorization is required.',
        );
      }
      final seconds = response?['expiresInSeconds'];
      final lifetime = seconds is int && seconds > 0 ? seconds : 3600;
      return DriveAuthToken(
        accessToken: token,
        expiresAt: DateTime.now().add(Duration(seconds: lifetime)),
      );
    } on PlatformException catch (error) {
      throw DriveAuthException(
        error.code,
        error.message ?? 'Google Drive authorization failed.',
      );
    }
  }

  Future<void> _voidCall(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException catch (error) {
      throw DriveAuthException(
        error.code,
        error.message ?? 'Google Drive authorization failed.',
      );
    }
  }
}
