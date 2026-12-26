import 'package:drive_auth_android/drive_auth_android.dart';

import 'drive_backup_service.dart';

/// Thin adapter from the local Android plugin to the backup gateway contract.
class AndroidDriveAuthPlatform implements DriveAuthPlatform {
  const AndroidDriveAuthPlatform({this.plugin = const DriveAuthAndroid()});

  final DriveAuthAndroid plugin;

  @override
  Future<DriveAccessToken> silentToken() => _guard(() async {
    final token = await plugin.silentToken();
    return DriveAccessToken(
      accessToken: token.accessToken,
      expiresAt: token.expiresAt,
    );
  });

  @override
  Future<DriveAccessToken> connect() => _guard(() async {
    final token = await plugin.connect();
    return DriveAccessToken(
      accessToken: token.accessToken,
      expiresAt: token.expiresAt,
    );
  });

  @override
  Future<void> clearToken(String token) =>
      _guard(() async => plugin.clearToken(token));

  @override
  Future<void> disconnect() => _guard(() async => plugin.revokeAccess());

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on DriveAuthException catch (error) {
      throw DriveException(_code(error.code), error.message);
    }
  }

  String _code(String platformCode) => switch (platformCode) {
    DriveAuthAndroid.authRequired => 'authRequired',
    DriveAuthAndroid.authCancelled => 'authorizationCancelled',
    DriveAuthAndroid.authTimeout => 'authTimeout',
    DriveAuthAndroid.authUnavailable => 'authUnavailable',
    DriveAuthAndroid.foregroundRequired => 'foregroundRequired',
    DriveAuthAndroid.authorizationFailed => 'authorizationFailed',
    DriveAuthAndroid.authInProgress => 'authorizationFailed',
    _ => 'authorizationFailed',
  };
}
