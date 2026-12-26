import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/auto_sync_service.dart';
import '../../services/backup_key_service.dart';
import '../../services/drive_backup_service.dart';
import '../../services/drive_restore_service.dart';
import '../../services/local_backup_service.dart';
import '../../services/local_backup_storage.dart';

/// Owner backup screen: dedicated backup password, one local portable snapshot,
/// and an explicitly separate restore from Google Drive.
///
/// Manual path picking/export/import is deliberately absent. The background
/// auto-sync service owns the canonical local `.mfb` file; this screen manages
/// its password and restores only after full validation plus confirmation.
class OwnerBackupScreen extends StatefulWidget {
  const OwnerBackupScreen({super.key});

  @override
  State<OwnerBackupScreen> createState() => _OwnerBackupScreenState();
}

class _OwnerBackupScreenState extends State<OwnerBackupScreen> {
  List<LocalBackupFile> _files = const [];
  bool _loading = true;
  bool _busy = false;
  bool _hasBackupPassword = false;
  bool _localPortable = true;
  String? _driveLabel;
  String? _error;

  LocalBackupService get _backups => context.read<LocalBackupService>();
  LocalBackupStorage get _storage => context.read<LocalBackupStorage>();
  BackupKeyService get _keys => context.read<BackupKeyService>();
  DriveBackupService get _drive => context.read<DriveBackupService>();
  DriveRestoreService get _driveRestore => context.read<DriveRestoreService>();
  AutoSyncService get _autoSync => context.read<AutoSyncService>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await _storage.list();
      final hasPassword = await _keys.hasPassword();
      final driveLabel = _drive.isConfigured
          ? await _drive.accountLabel()
          : null;
      var portable = true;
      if (files.isNotEmpty) {
        try {
          final text = await _storage.read(files.first);
          portable = (await _backups.inspectBackup(text)).isPortable;
        } catch (_) {
          // A damaged file is reported by the explicit restore action, not
          // hidden here. Keep the safe default until the user tries it.
          portable = true;
        }
      }
      if (!mounted) return;
      setState(() {
        _files = files;
        _hasBackupPassword = hasPassword;
        _driveLabel = driveLabel;
        _localPortable = portable;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = localizedError(context, error);
        _loading = false;
      });
    }
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    // Keep the exact wording in logcat so a fast-disappearing SnackBar can be
    // diagnosed after the fact. The message is already user-facing text and
    // never contains the backup password or key material.
    debugPrint('[OwnerBackupScreen] ${error ? 'ERROR' : 'INFO'}: $message');
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: error
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: error
            ? semantic.errorContainer
            : semantic.successContainer,
        duration: Duration(seconds: error ? 20 : 4),
      ),
    );
  }

  Future<String?> _askText({
    required String titleKey,
    required String hintKey,
    String? labelKey,
  }) async {
    final values = await _askPasswords(
      titleKey: titleKey,
      fields: [
        _PasswordFieldSpec(labelKey: labelKey ?? titleKey, hintKey: hintKey),
      ],
    );
    return values?.first;
  }

  Future<List<String>?> _askPasswords({
    required String titleKey,
    required List<_PasswordFieldSpec> fields,
    int? newPasswordIndex,
    int? confirmPasswordIndex,
    int? minimumLength,
  }) {
    return showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => _PasswordDialog(
        titleKey: titleKey,
        fields: fields,
        newPasswordIndex: newPasswordIndex,
        confirmPasswordIndex: confirmPasswordIndex,
        minimumLength: minimumLength,
      ),
    );
  }

  Future<bool> _confirmReplace() async {
    var understood = false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(dialogContext.tr('restoreConfirmTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(dialogContext.tr('restoreConfirmBody')),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: understood,
                title: Text(dialogContext.tr('restoreConfirmCheckbox')),
                onChanged: (value) =>
                    setDialogState(() => understood = value == true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogContext.tr('cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: dialogContext.appColors.error,
                foregroundColor: dialogContext.appColors.onError,
              ),
              onPressed: understood
                  ? () => Navigator.of(dialogContext).pop(true)
                  : null,
              child: Text(dialogContext.tr('restoreBackup')),
            ),
          ],
        ),
      ),
    );
    return accepted == true;
  }

  /// Creates the initial snapshot after a password is set, or rewraps/publishes
  /// the current snapshot after a password change. `perform` is given
  /// `rethrowErrors` so the operator sees a failed publication immediately.
  Future<void> _publishSnapshot(String successKey) async {
    await _autoSync.perform(force: true, rethrowErrors: true);
    if (!mounted) return;
    _message(context.tr(successKey));
    await _load();
  }

  Future<void> _createPassword() async {
    final values = await _askPasswords(
      titleKey: 'backupPasswordCreate',
      fields: const [
        _PasswordFieldSpec(
          labelKey: 'backupPasswordNew',
          hintKey: 'backupPasswordHint',
        ),
        _PasswordFieldSpec(labelKey: 'backupPasswordConfirm'),
      ],
      newPasswordIndex: 0,
      confirmPasswordIndex: 1,
      minimumLength: BackupKeyService.minimumPasswordLength,
    );
    if (values == null || !mounted) return;
    final password = values[0];

    setState(() => _busy = true);
    try {
      await _keys.createPassword(password: password);
      await _publishSnapshot('backupPasswordCreated');
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    final values = await _askPasswords(
      titleKey: 'backupPasswordChange',
      fields: const [
        _PasswordFieldSpec(labelKey: 'backupPasswordCurrent'),
        _PasswordFieldSpec(
          labelKey: 'backupPasswordNew',
          hintKey: 'backupPasswordHint',
        ),
        _PasswordFieldSpec(labelKey: 'backupPasswordConfirm'),
      ],
      newPasswordIndex: 1,
      confirmPasswordIndex: 2,
      minimumLength: BackupKeyService.minimumPasswordLength,
    );
    if (values == null || !mounted) return;
    final current = values[0];
    final next = values[1];

    setState(() => _busy = true);
    try {
      await _keys.changePassword(currentPassword: current, newPassword: next);
      await _publishSnapshot('backupPasswordChanged');
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreLatest() async {
    if (_files.isEmpty) {
      _message(context.tr('noLocalBackups'), error: true);
      return;
    }
    final file = _files.first;
    final String text;
    final LocalBackupInfo info;
    try {
      text = await _storage.read(file);
      info = await _backups.inspectBackup(text);
    } catch (error, stack) {
      debugPrint(
        '[OwnerBackupScreen] local backup inspection failed: '
        '${error.runtimeType}: $error',
      );
      debugPrintStack(stackTrace: stack);
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
      return;
    }

    final String? password;
    if (info.isPortable) {
      password = await _askText(
        titleKey: 'backupPassphrase',
        hintKey: 'backupRestorePasswordHint',
      );
    } else {
      // The legacy key lives only in this device's secure storage. It is never
      // exported into a backup file and can never restore another device.
      password = await _keys.legacyKey();
      if (!mounted) return;
      if (password == null || password.isEmpty) {
        _message(context.tr('backupError_legacyNotPortable'), error: true);
        return;
      }
    }
    if (password == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final args = <String, Object?>{
        'backupText': text,
        if (info.isPortable)
          'backupPassword': password
        else
          'legacyPassphrase': password,
      };
      await _backups.validateBackup(
        backupText: text,
        backupPassword: info.isPortable ? password : null,
        legacyPassphrase: info.isPortable ? null : password,
      );
      if (!await _confirmReplace()) return;
      await _backups.restoreBackup(
        backupText: args['backupText']! as String,
        backupPassword: args['backupPassword'] as String?,
        legacyPassphrase: args['legacyPassphrase'] as String?,
      );
      if (!mounted) return;
      _message(context.tr('backupRestored'));
      await _load();
    } catch (error, stack) {
      debugPrint(
        '[OwnerBackupScreen] local restore failed: '
        '${error.runtimeType}: $error',
      );
      debugPrintStack(stackTrace: stack);
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreDrive() async {
    if (!_drive.isConfigured) {
      _message(context.tr('driveNotConfiguredHint'), error: true);
      return;
    }
    if (_driveLabel == null) {
      _message(context.tr('driveRestoreNotConnected'), error: true);
      return;
    }
    final password = await _askText(
      titleKey: 'driveRestoreTitle',
      labelKey: 'backupPassphrase',
      hintKey: 'driveRestorePasswordHint',
    );
    if (password == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await _driveRestore.restoreCurrent(
        backupPassword: password,
        confirmReplace: (_) => _confirmReplace(),
      );
      if (!mounted) return;
      _message(context.tr('driveRestoreSuccess'));
      await _load();
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('backupRestore')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: context.appColors.error,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(context.tr('refresh')),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Text(
                  context.tr('backupRestoreSubtitle'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                _passwordCard(),
                const SizedBox(height: 12),
                _statusCard(),
                const SizedBox(height: 12),
                _localRestoreCard(),
                const SizedBox(height: 12),
                _driveRestoreCard(),
              ],
            ),
    );
  }

  Widget _passwordCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.password,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  context.tr('backupPasswordTitle'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${context.tr('backupPasswordStatus')} '
              '${context.tr(_hasBackupPassword ? 'backupPasswordSet' : 'backupPasswordNotSet')}',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: _hasBackupPassword
                    ? context.appColors.success
                    : context.appColors.error,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('backupUsesAppPassword'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              context.tr('backupPasswordForgotten'),
              style: TextStyle(fontSize: 12, color: context.appColors.warning),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy || _hasBackupPassword
                      ? null
                      : _createPassword,
                  icon: const Icon(Icons.lock_outline),
                  label: Text(context.tr('backupPasswordCreate')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || !_hasBackupPassword
                      ? null
                      : _changePassword,
                  icon: const Icon(Icons.autorenew),
                  label: Text(context.tr('backupPasswordChange')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('backupPasswordPublishedHint'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard() {
    final latest = _files.isEmpty ? null : _files.first;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_mode,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  context.tr('autoBackupTitle'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('autoBackupHint'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            if (latest == null)
              Text(
                context.tr('autoBackupWaiting'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            else
              Text(
                '${context.tr('autoBackupLast')} '
                '${_formatDate(latest.modifiedAt)} · '
                '${(latest.size / 1024).toStringAsFixed(1)} KB',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            const SizedBox(height: 6),
            Text(
              context.tr('backupSingleCopyNote'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _localRestoreCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.restore,
                  color: context.appColors.error,
                ),
                const SizedBox(width: 8),
                Text(
                  context.tr('autoRestoreTitle'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('autoRestoreHint'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (_files.isNotEmpty && !_localPortable) ...[
              const SizedBox(height: 8),
              Text(
                context.tr('legacyBackupWarning'),
                style: TextStyle(
                  fontSize: 12,
                  color: context.appColors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy || _files.isEmpty ? null : _restoreLatest,
              icon: const Icon(Icons.restore),
              label: Text(context.tr('autoRestoreButton')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _driveRestoreCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.cloud_download_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  context.tr('driveRestoreTitle'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('driveRestoreHint'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              !_drive.isConfigured
                  ? context.tr('driveNotConfiguredHint')
                  : _driveLabel == null
                  ? context.tr('driveRestoreNotConnected')
                  : '${context.tr('driveRestoreConnected')} $_driveLabel',
              style: TextStyle(
                fontSize: 12,
                color: _drive.isConfigured && _driveLabel != null
                    ? context.appColors.success
                    : context.appColors.error,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy || !_drive.isConfigured || _driveLabel == null
                  ? null
                  : _restoreDrive,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(context.tr('driveRestoreButton')),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }
}

class _PasswordFieldSpec {
  const _PasswordFieldSpec({required this.labelKey, this.hintKey});

  final String labelKey;
  final String? hintKey;
}

/// One-screen password form with per-field visibility toggles.
///
/// The create/change flows keep the new password and its confirmation in the
/// same dialog, so a mismatch is reported inline without making the operator
/// retype both values. Controllers live with the route until its pop animation
/// is fully gone.
class _PasswordDialog extends StatefulWidget {
  _PasswordDialog({
    required this.titleKey,
    required this.fields,
    this.newPasswordIndex,
    this.confirmPasswordIndex,
    this.minimumLength,
  }) : assert(fields.isNotEmpty);

  final String titleKey;
  final List<_PasswordFieldSpec> fields;
  final int? newPasswordIndex;
  final int? confirmPasswordIndex;
  final int? minimumLength;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  late final List<TextEditingController> _controllers;
  late final List<bool> _obscured;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(
      widget.fields.length,
      (_) => TextEditingController(),
    );
    _obscured = List<bool>.filled(widget.fields.length, true);
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final values = _controllers
        .map((controller) => controller.text)
        .toList(growable: false);
    if (values.any((value) => value.trim().isEmpty)) {
      setState(() => _errorText = context.tr('fieldRequired'));
      return;
    }

    final newIndex = widget.newPasswordIndex;
    final confirmIndex = widget.confirmPasswordIndex;
    if (newIndex != null &&
        confirmIndex != null &&
        values[newIndex] != values[confirmIndex]) {
      setState(() => _errorText = context.tr('backupPasswordMismatch'));
      return;
    }

    final minimumLength = widget.minimumLength;
    if (minimumLength != null) {
      final checkedIndex = newIndex ?? 0;
      if (values[checkedIndex].length < minimumLength) {
        setState(() => _errorText = context.tr('backupPassword_tooShort'));
        return;
      }
    }

    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) {
    final fieldWidgets = <Widget>[];
    for (var index = 0; index < widget.fields.length; index++) {
      final field = widget.fields[index];
      final isLast = index == widget.fields.length - 1;
      fieldWidgets.add(
        Padding(
          padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
          child: TextField(
            controller: _controllers[index],
            obscureText: _obscured[index],
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: isLast
                ? TextInputAction.done
                : TextInputAction.next,
            onSubmitted: (_) {
              if (isLast) _submit();
            },
            decoration: InputDecoration(
              labelText: context.tr(field.labelKey),
              helperText: field.hintKey == null
                  ? null
                  : context.tr(field.hintKey!),
              helperMaxLines: 3,
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: context.tr(
                  _obscured[index] ? 'showPassword' : 'hidePassword',
                ),
                onPressed: () {
                  setState(() => _obscured[index] = !_obscured[index]);
                },
                icon: Icon(
                  _obscured[index]
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      title: Text(context.tr(widget.titleKey)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...fieldWidgets,
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(context.tr('confirm'))),
      ],
    );
  }
}
