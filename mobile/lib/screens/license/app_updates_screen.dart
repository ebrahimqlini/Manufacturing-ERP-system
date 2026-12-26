import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/lease_trust_config.dart';
import '../../l10n/app_localizations.dart';
import '../../services/app_update_platform.dart';
import '../../services/app_update_service.dart';

enum _UpdatePhase {
  loadingIdentity,
  unsupportedPackage,
  missingServerUrl,
  identityUnavailable,
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  permissionRequired,
  installRequested,
  installerUnavailable,
  error,
}

/// Test-channel-only update screen for the `.licensetest` package.
///
/// It never blocks ERP usage: every failure stays inside this screen.
class AppUpdatesScreen extends StatefulWidget {
  const AppUpdatesScreen({
    super.key,
    this.platform,
    this.service,
    this.identity,
  });

  final AppUpdatePlatform? platform;
  final AppUpdateService? service;
  final AppIdentity? identity;

  @override
  State<AppUpdatesScreen> createState() => _AppUpdatesScreenState();
}

class _AppUpdatesScreenState extends State<AppUpdatesScreen>
    with WidgetsBindingObserver {
  late final AppUpdatePlatform _platform;
  AppUpdateService? _service;
  AppIdentity? _identity;
  _UpdatePhase _phase = _UpdatePhase.loadingIdentity;
  AppReleaseInfo? _release;
  File? _downloadedFile;
  int _received = 0;
  int _total = 0;
  String? _errorDetail;

  bool get _busy =>
      _phase == _UpdatePhase.checking ||
      _phase == _UpdatePhase.downloading ||
      _phase == _UpdatePhase.verifying;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _platform = widget.platform ?? const MethodChannelAppUpdatePlatform();
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _phase == _UpdatePhase.permissionRequired) {
      _refreshInstallPermission();
    }
  }

  Future<void> _initialize() async {
    final identity = widget.identity ?? await _platform.appInfo();
    if (!mounted) return;
    if (identity == null) {
      setState(() => _phase = _UpdatePhase.identityUnavailable);
      return;
    }
    if (identity.packageId != AppUpdateService.supportedPackageId) {
      setState(() {
        _identity = identity;
        _phase = _UpdatePhase.unsupportedPackage;
      });
      return;
    }
    Uri? baseUrl;
    if (widget.service == null) {
      baseUrl = LeaseTrustConfig.fromEnvironment().serverBaseUrl;
      if (baseUrl == null) {
        setState(() {
          _identity = identity;
          _phase = _UpdatePhase.missingServerUrl;
        });
        return;
      }
    }
    setState(() {
      _identity = identity;
      _service =
          widget.service ??
          AppUpdateService(serverBaseUrl: baseUrl!, identity: identity);
      _phase = _UpdatePhase.idle;
    });
  }

  Future<void> _check() async {
    final service = _service;
    if (service == null || _busy) return;
    setState(() {
      _phase = _UpdatePhase.checking;
      _errorDetail = null;
    });
    try {
      final release = await service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _release = release;
        _phase = release == null
            ? _UpdatePhase.upToDate
            : _UpdatePhase.available;
      });
    } on AppUpdateException catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorDetail = _failureText(error.failure);
      });
    }
  }

  Future<void> _download() async {
    final service = _service;
    final release = _release;
    if (service == null || release == null || _busy) return;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _received = 0;
      _total = release.fileSize;
      _errorDetail = null;
    });
    try {
      final file = await service.downloadUpdate(
        release,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloadedFile = file;
        _phase = _UpdatePhase.ready;
      });
    } on AppUpdateException catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorDetail = _failureText(error.failure);
      });
    }
  }

  Future<void> _requestInstall() async {
    final file = _downloadedFile;
    if (file == null) return;
    if (!await _platform.canRequestInstalls()) {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.permissionRequired);
      return;
    }
    final result = await _platform.installApk(file);
    if (!mounted) return;
    setState(() {
      _phase = switch (result) {
        ApkInstallHandoff.requested => _UpdatePhase.installRequested,
        ApkInstallHandoff.installerUnavailable =>
          _UpdatePhase.installerUnavailable,
        ApkInstallHandoff.failed => _UpdatePhase.error,
      };
      if (result == ApkInstallHandoff.failed) {
        _errorDetail = context.tr('updateFailed');
      }
    });
  }

  Future<void> _openInstallSettings() async {
    await _platform.openInstallSettings();
  }

  Future<void> _refreshInstallPermission() async {
    if (await _platform.canRequestInstalls()) {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.ready);
    }
  }

  String _failureText(AppUpdateFailure failure) {
    switch (failure) {
      case AppUpdateFailure.unsupportedPackage:
        return context.tr('updateUnsupportedPackage');
      case AppUpdateFailure.network:
      case AppUpdateFailure.timeout:
      case AppUpdateFailure.serverError:
        return context.tr('updateServerUnavailable');
      case AppUpdateFailure.malformedResponse:
      case AppUpdateFailure.downloadRejected:
      case AppUpdateFailure.sizeMismatch:
      case AppUpdateFailure.checksumMismatch:
      case AppUpdateFailure.storageFailure:
      case AppUpdateFailure.duplicateRequest:
        return context.tr('updateFailed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final identity = _identity;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('updatesTitle')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _busy || _service == null ? null : _check,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (identity != null)
              _Card(
                title: context.tr('updateCurrentVersion'),
                child: Text(
                  '${identity.versionName} (${identity.versionCode})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            _Card(
              title: context.tr('updatesTitle'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_statusText(context)),
                  if (_errorDetail != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _errorDetail!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (_phase == _UpdatePhase.downloading ||
                      _phase == _UpdatePhase.verifying) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: _total > 0 ? _received / _total : null,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$_received / $_total',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  ..._actions(context),
                ],
              ),
            ),
            if (_release != null)
              _Card(
                title: context.tr('updateLatestVersion'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_release!.versionName} (${_release!.versionCode})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (_release!.releaseNotes.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(context.tr('updateReleaseNotes')),
                      const SizedBox(height: 4),
                      Text(_release!.releaseNotes),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _statusText(BuildContext context) {
    switch (_phase) {
      case _UpdatePhase.loadingIdentity:
        return context.tr('loading');
      case _UpdatePhase.unsupportedPackage:
        return context.tr('updateUnsupportedPackage');
      case _UpdatePhase.missingServerUrl:
        return context.tr('updateServerUrlMissing');
      case _UpdatePhase.identityUnavailable:
        return context.tr('updateIdentityUnavailable');
      case _UpdatePhase.idle:
        return context.tr('updateIdle');
      case _UpdatePhase.checking:
        return context.tr('updateChecking');
      case _UpdatePhase.upToDate:
        return context.tr('updateUpToDate');
      case _UpdatePhase.available:
        return context.tr('updateAvailable');
      case _UpdatePhase.downloading:
        return context.tr('updateDownloading');
      case _UpdatePhase.verifying:
        return context.tr('updateVerifying');
      case _UpdatePhase.ready:
        return context.tr('updateReadyToInstall');
      case _UpdatePhase.permissionRequired:
        return context.tr('updateInstallPermission');
      case _UpdatePhase.installRequested:
        return context.tr('updateInstallRequested');
      case _UpdatePhase.installerUnavailable:
        return context.tr('updateInstallerUnavailable');
      case _UpdatePhase.error:
        return context.tr('updateFailed');
    }
  }

  List<Widget> _actions(BuildContext context) {
    switch (_phase) {
      case _UpdatePhase.idle:
      case _UpdatePhase.upToDate:
      case _UpdatePhase.error:
        return [
          FilledButton(
            onPressed: _busy ? null : _check,
            child: Text(context.tr('checkForUpdates')),
          ),
        ];
      case _UpdatePhase.available:
        return [
          FilledButton.icon(
            onPressed: _download,
            icon: const Icon(Icons.download),
            label: Text(context.tr('updateDownload')),
          ),
        ];
      case _UpdatePhase.ready:
        return [
          FilledButton.icon(
            onPressed: _requestInstall,
            icon: const Icon(Icons.system_update_alt),
            label: Text(context.tr('updateInstall')),
          ),
        ];
      case _UpdatePhase.permissionRequired:
        return [
          FilledButton.icon(
            onPressed: _openInstallSettings,
            icon: const Icon(Icons.settings),
            label: Text(context.tr('updateOpenSettings')),
          ),
        ];
      case _UpdatePhase.installRequested:
        return [
          OutlinedButton(onPressed: _check, child: Text(context.tr('refresh'))),
        ];
      case _UpdatePhase.installerUnavailable:
        return [
          FilledButton(
            onPressed: _requestInstall,
            child: Text(context.tr('updateInstall')),
          ),
        ];
      case _UpdatePhase.loadingIdentity:
      case _UpdatePhase.unsupportedPackage:
      case _UpdatePhase.missingServerUrl:
      case _UpdatePhase.identityUnavailable:
      case _UpdatePhase.checking:
      case _UpdatePhase.downloading:
      case _UpdatePhase.verifying:
        return [];
    }
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
