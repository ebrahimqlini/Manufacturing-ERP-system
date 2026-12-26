import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api_config.dart';
import '../config/design_tokens.dart';
import '../l10n/app_localizations.dart';
import '../l10n/error_text.dart';
import '../providers/auth_provider.dart';
import '../providers/locale_provider.dart';
import '../providers/owner_session_provider.dart';
import '../providers/theme_mode_provider.dart';
import '../services/drive_backup_service.dart';
import '../services/local_backup_storage.dart';
import '../services/storage_service.dart';
import 'license/app_updates_screen.dart';
import 'license/lease_subscription_status_screen.dart';
import 'login_screen.dart';
import 'owner/owner_account_screen.dart';

/// The offline-first owner signs in through [OwnerSessionProvider], which is
/// separate from the legacy backend [AuthProvider]. The Drive connection card
/// must follow whichever owner session this build actually uses.
OwnerSessionProvider? _maybeOwnerSession(BuildContext context) {
  try {
    return Provider.of<OwnerSessionProvider>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Unified settings hub: profile, language, updates, server address, logout.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _urlController = TextEditingController();
  String? _driveLabel;
  bool _driveBusy = false;

  @override
  void initState() {
    super.initState();
    final storage = Provider.of<StorageService>(context, listen: false);
    _urlController.text = storage.getBaseUrl();
    final driveAuth = context.read<DriveAuthGateway>();
    if (driveAuth.isConfigured) _loadDriveLabel();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _loadDriveLabel() async {
    final label = await context.read<DriveAuthGateway>().storedAccountLabel();
    if (!mounted) return;
    setState(() => _driveLabel = label);
  }

  Future<bool> _saveUrl() async {
    final raw = _urlController.text.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      _showMessage(context.tr('invalidServerUrl'), isError: true);
      return false;
    }
    if (kReleaseMode && uri.scheme != 'https') {
      _showMessage(context.tr('httpsRequired'), isError: true);
      return false;
    }
    final storage = Provider.of<StorageService>(context, listen: false);
    await storage.saveBaseUrl(raw);
    if (!mounted) return false;
    _showMessage(context.tr('success'));
    return true;
  }

  void _showMessage(String message, {bool isError = false}) {
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: isError
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: isError
            ? semantic.errorContainer
            : semantic.successContainer,
      ),
    );
  }

  Future<void> _showLanguageSheet() async {
    final localeProvider = context.read<LocaleProvider>();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                sheetContext.tr('language'),
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: Radio<String>(
                value: 'ar',
                groupValue: localeProvider.locale.languageCode,
                onChanged: (value) {
                  if (value != null) localeProvider.setLocale(Locale(value));
                },
              ),
              title: const Text('العربية (RTL)'),
              onTap: () {
                localeProvider.setLocale(const Locale('ar'));
                Navigator.of(sheetContext).pop();
              },
            ),
            ListTile(
              leading: Radio<String>(
                value: 'en',
                groupValue: localeProvider.locale.languageCode,
                onChanged: (value) {
                  if (value != null) localeProvider.setLocale(Locale(value));
                },
              ),
              title: const Text('English (LTR)'),
              onTap: () {
                localeProvider.setLocale(const Locale('en'));
                Navigator.of(sheetContext).pop();
              },
            ),
          ],
        ),
      ),
    );
  }

  String _themeLabel(BuildContext context, ThemeMode mode) => switch (mode) {
    ThemeMode.light => context.tr('lightMode'),
    ThemeMode.dark => context.tr('darkMode'),
    ThemeMode.system => context.tr('systemDefault'),
  };

  Future<void> _showThemeModeSheet() async {
    final provider = context.read<ThemeModeProvider>();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                sheetContext.tr('mode'),
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            for (final option in [
              (ThemeMode.light, 'lightMode', Icons.light_mode_outlined),
              (ThemeMode.dark, 'darkMode', Icons.dark_mode_outlined),
              (
                ThemeMode.system,
                'systemDefault',
                Icons.brightness_auto_outlined,
              ),
            ])
              ListTile(
                leading: Icon(option.$3),
                title: Text(sheetContext.tr(option.$2)),
                trailing: provider.themeMode == option.$1
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  provider.setThemeMode(option.$1);
                  Navigator.of(sheetContext).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showServerAddressDialog() async {
    _urlController.text = context.read<StorageService>().getBaseUrl();
    final localeProvider = context.read<LocaleProvider>();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.tr('serverUrl')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _urlController,
                decoration: InputDecoration(
                  hintText: ApiConfig.defaultBaseUrl.isEmpty
                      ? 'https://'
                      : ApiConfig.defaultBaseUrl,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                dialogContext.tr('presets'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: ApiConfig.presets.map((preset) {
                  return ActionChip(
                    label: Text(
                      localeProvider.isArabic ? preset.nameAr : preset.nameEn,
                      style: const TextStyle(fontSize: 11),
                    ),
                    onPressed: () {
                      _urlController.text = preset.url;
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(dialogContext.tr('cancel')),
          ),
          FilledButton(
            onPressed: () async {
              if (await _saveUrl() && dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: Text(dialogContext.tr('save')),
          ),
        ],
      ),
    );
  }

  /// One-time owner action: approve Google Drive and immediately upload the
  /// already-existing automatic snapshot into `Manufacturing ERP`.
  Future<void> _connectDrive() async {
    final drive = context.read<DriveBackupService>();
    final storage = context.read<LocalBackupStorage>();

    setState(() => _driveBusy = true);
    try {
      final account = await drive.connect();
      if (!mounted) return;
      setState(() => _driveLabel = account?.label);

      final files = await storage.list();
      if (!mounted) return;
      if (files.isEmpty) {
        _showMessage(context.tr('noLocalBackups'), isError: true);
        return;
      }
      final file = files.first;
      final text = await storage.read(file);
      final uploaded = await drive.uploadBackup(
        fileName: file.name,
        backupText: text,
      );
      await drive.pruneOldBackups(uploaded.id, uploaded.name);
      if (!mounted) return;
      _showMessage(context.tr('driveUploadSuccess'));
    } catch (error) {
      if (!mounted) return;
      _showMessage(localizedError(context, error), isError: true);
    } finally {
      if (mounted) setState(() => _driveBusy = false);
    }
  }

  /// Explicit owner action. `revokeAccess()` revokes every scope previously
  /// granted by this user to the app and clears Google's local token cache.
  /// The local encrypted backup and the uploaded Drive file are not deleted.
  Future<void> _disconnectDrive() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.tr('driveDisconnectTitle')),
        content: Text(dialogContext.tr('driveDisconnectBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.tr('driveDisconnectConfirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _driveBusy = true);
    try {
      await context.read<DriveBackupService>().disconnect();
      if (!mounted) return;
      setState(() => _driveLabel = null);
      _showMessage(context.tr('driveDisconnected'));
    } catch (error) {
      if (!mounted) return;
      _showMessage(localizedError(context, error), isError: true);
    } finally {
      if (mounted) setState(() => _driveBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final localeProvider = Provider.of<LocaleProvider>(context);
    final themeModeProvider = context.watch<ThemeModeProvider>();
    final authProvider = Provider.of<AuthProvider>(context);
    final driveAuth = context.watch<DriveAuthGateway>();
    final ownerSession = _maybeOwnerSession(context)?.session;
    final ownerAccount =
        authProvider.currentUser?.isOwner ?? authProvider.isOfflineSession;
    final localOwnerSignedIn = ownerSession != null;
    final canConnectDrive =
        driveAuth.isConfigured && (ownerAccount || localOwnerSignedIn);
    final configuredUrl = context.read<StorageService>().getBaseUrl();

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('settings'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (localOwnerSignedIn)
            _SettingsCard(
              child: _SettingsRow(
                icon: Icons.account_circle_outlined,
                title: context.tr('ownerAccount'),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const OwnerAccountScreen(),
                    ),
                  );
                },
              ),
            ),
          if (localOwnerSignedIn || (authProvider.currentUser?.isOwner ?? false))
            _SettingsCard(
              child: _SettingsRow(
                icon: Icons.verified_user_outlined,
                title: context.tr('subscriptionStatus'),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LeaseSubscriptionStatusScreen(),
                    ),
                  );
                },
              ),
            ),
          _SettingsCard(
            child: _SettingsRow(
              icon: Icons.language,
              title: context.tr('language'),
              trailing: Text(
                localeProvider.locale.languageCode == 'ar'
                    ? 'العربية'
                    : 'English',
              ),
              onTap: _showLanguageSheet,
            ),
          ),
          _SettingsCard(
            child: _SettingsRow(
              icon: Icons.dark_mode_outlined,
              title: context.tr('mode'),
              trailing: Text(_themeLabel(context, themeModeProvider.themeMode)),
              onTap: _showThemeModeSheet,
            ),
          ),
          _SettingsCard(
            child: _SettingsRow(
              icon: Icons.system_update,
              title: context.tr('updatesTitle'),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AppUpdatesScreen()),
                );
              },
            ),
          ),
          _SettingsCard(
            child: _SettingsRow(
              icon: Icons.dns_outlined,
              title: context.tr('serverUrl'),
              subtitle: configuredUrl.isEmpty
                  ? ApiConfig.defaultBaseUrl
                  : configuredUrl,
              onTap: _showServerAddressDialog,
            ),
          ),
          const SizedBox(height: 16),
          if (canConnectDrive)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.cloud_upload_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          context.tr('driveConnect'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      context.tr('driveAutoSetupNote'),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.tr('driveScopeNote'),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (_driveLabel != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${context.tr('driveConnectedAs')}: $_driveLabel',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.appColors.success,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _driveBusy ? null : _connectDrive,
                          icon: const Icon(Icons.cloud_upload_outlined),
                          label: Text(
                            _driveLabel == null
                                ? context.tr('driveConnect')
                                : context.tr('driveUploadBackup'),
                          ),
                        ),
                        if (_driveLabel != null)
                          TextButton.icon(
                            onPressed: _driveBusy ? null : _disconnectDrive,
                            icon: const Icon(Icons.link_off_outlined),
                            label: Text(context.tr('driveDisconnect')),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (authProvider.isAuthenticated || localOwnerSignedIn) ...[
            const SizedBox(height: 32),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.errorContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.appColors.error,
                    foregroundColor: context.appColors.onError,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  icon: const Icon(Icons.logout),
                  label: Text(context.tr('logout')),
                  onPressed: () async {
                    await authProvider.logout();
                    if (!context.mounted) return;
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                      (route) => false,
                    );
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        icon,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailing != null) trailing!,
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
    );
  }
}
