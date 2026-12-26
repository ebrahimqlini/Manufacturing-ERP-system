import 'dart:io';

import 'package:flutter/services.dart';

import 'app_update_service.dart';

enum ApkInstallHandoff { requested, installerUnavailable, failed }

/// Platform bridge for runtime app identity and user-confirmed APK install.
abstract class AppUpdatePlatform {
  Future<AppIdentity?> appInfo();

  Future<bool> canRequestInstalls();

  Future<bool> openInstallSettings();

  Future<ApkInstallHandoff> installApk(File file);
}

/// Real Android implementation over `paperfactory/app_update`.
class MethodChannelAppUpdatePlatform implements AppUpdatePlatform {
  const MethodChannelAppUpdatePlatform([
    this._channel = const MethodChannel('paperfactory/app_update'),
  ]);

  final MethodChannel _channel;

  @override
  Future<AppIdentity?> appInfo() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('appInfo');
      if (map == null) return null;
      final package = map['packageName'];
      final versionName = map['versionName'];
      final versionCode = map['versionCode'];
      if (package is! String || versionName is! String || versionCode is! int) {
        return null;
      }
      return AppIdentity(
        packageId: package,
        versionName: versionName,
        versionCode: versionCode,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> canRequestInstalls() async {
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openInstallSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openInstallSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<ApkInstallHandoff> installApk(File file) async {
    try {
      final requested = await _channel.invokeMethod<bool>('install', {
        'path': file.path,
      });
      return requested == true
          ? ApkInstallHandoff.requested
          : ApkInstallHandoff.failed;
    } on PlatformException catch (error) {
      return error.code == 'installer_unavailable'
          ? ApkInstallHandoff.installerUnavailable
          : ApkInstallHandoff.failed;
    } on MissingPluginException {
      return ApkInstallHandoff.installerUnavailable;
    }
  }
}
