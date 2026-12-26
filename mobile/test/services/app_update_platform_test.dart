import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/app_update_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('paperfactory/app_update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('appInfo parses the native response', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'appInfo');
      return {
        'packageName': 'com.example.app',
        'versionName': '1.2.3',
        'versionCode': 42,
      };
    });

    final identity = await const MethodChannelAppUpdatePlatform().appInfo();

    expect(identity, isNotNull);
    expect(identity!.packageId, 'com.example.app');
    expect(identity.versionName, '1.2.3');
    expect(identity.versionCode, 42);
  });

  test('platform exceptions yield a null identity', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });

    expect(await const MethodChannelAppUpdatePlatform().appInfo(), isNull);
  });

  test('malformed native identity is rejected', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return {'packageName': 1, 'versionName': null, 'versionCode': 'x'};
    });

    expect(await const MethodChannelAppUpdatePlatform().appInfo(), isNull);
  });

  test('canRequestInstalls reflects the native answer', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => false);

    expect(
      await const MethodChannelAppUpdatePlatform().canRequestInstalls(),
      isFalse,
    );
  });

  test('install maps success, unsupported and failure outcomes', () async {
    final platform = const MethodChannelAppUpdatePlatform();

    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'install');
      expect((call.arguments as Map)['path'], 'apk.apk');
      return true;
    });
    expect(
      await platform.installApk(File('apk.apk')),
      ApkInstallHandoff.requested,
    );

    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'installer_unavailable');
    });
    expect(
      await platform.installApk(File('apk.apk')),
      ApkInstallHandoff.installerUnavailable,
    );

    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'install_failed');
    });
    expect(await platform.installApk(File('apk.apk')), ApkInstallHandoff.failed);
  });

  test('missing native implementation is unsupported', () async {
    messenger.setMockMethodCallHandler(channel, null);

    expect(
      await const MethodChannelAppUpdatePlatform().installApk(File('apk.apk')),
      ApkInstallHandoff.installerUnavailable,
    );
  });
}
