import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/admin_provider.dart';
import 'admin_dashboard_screen.dart';
import 'admin_error_text.dart';
import 'admin_passphrase_change_screen.dart';

class AdminUnlockScreen extends StatefulWidget {
  const AdminUnlockScreen({super.key});

  @override
  State<AdminUnlockScreen> createState() => _AdminUnlockScreenState();
}

class _AdminUnlockScreenState extends State<AdminUnlockScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passphraseController = TextEditingController();
  final _keyController = TextEditingController();
  bool _obscurePassphrase = true;
  bool _restoring = true;

  @override
  void initState() {
    super.initState();
    _restoreSaved();
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passphraseController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _restoreSaved() async {
    if (mounted) setState(() => _restoring = true);
    final provider = context.read<AdminProvider>();
    final ok = await provider.restoreSavedLogin();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
      );
    } else {
      setState(() => _restoring = false);
    }
  }

  Future<void> _unlock() async {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<AdminProvider>();
    final success = await provider.unlock(
      adminUsername: _usernameController.text,
      passphrase: _passphraseController.text,
      privateKeyBase64: _keyController.text,
    );
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
      );
    }
  }

  Future<void> _openPassphraseChange() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AdminPassphraseChangeScreen()),
    );
    if (changed == true && mounted) await _restoreSaved();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AdminProvider>();
    if (_restoring) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('platformAdministration'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('platformAdministration'))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 64,
                    color: context.appColors.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr('adminUnlock'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('platformAdministrationHint'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!provider.isTrustConfigured)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: context.appColors.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: context.appColors.error.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        context.tr('issuerNotConfigured'),
                        style: TextStyle(
                          color: context.appColors.onErrorContainer,
                        ),
                      ),
                    ),
                  if (provider.error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      adminErrorText(
                        context,
                        code: provider.errorCode,
                        message: provider.error,
                      ),
                      style: TextStyle(color: context.appColors.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _usernameController,
                    enabled: provider.isTrustConfigured,
                    decoration: InputDecoration(
                      labelText: context.tr('adminUsername'),
                      helperText: context.tr('adminUsernameHint'),
                      helperMaxLines: 2,
                      prefixIcon: const Icon(Icons.person_outline),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return context.tr('adminUsername');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _passphraseController,
                    enabled: provider.isTrustConfigured,
                    obscureText: _obscurePassphrase,
                    decoration: InputDecoration(
                      labelText: context.tr('adminPassphrase'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassphrase
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassphrase = !_obscurePassphrase;
                          });
                        },
                      ),
                    ),
                    validator: (value) {
                      if (value == null || value.length < 8) {
                        return context.tr('adminPassphraseTooShort');
                      }
                      return null;
                    },
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed:
                          provider.isTrustConfigured && !provider.isLoading
                          ? _openPassphraseChange
                          : null,
                      child: Text(context.tr('adminForgotPassphrase')),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextFormField(
                    controller: _keyController,
                    enabled: provider.isTrustConfigured,
                    minLines: 2,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: context.tr('adminSigningKey'),
                      helperText: context.tr('adminSigningKeyHint'),
                      helperMaxLines: 3,
                      prefixIcon: const Icon(Icons.key_outlined),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return context.tr('adminSigningKey');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: provider.isLoading || !provider.isTrustConfigured
                        ? null
                        : _unlock,
                    icon: provider.isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.lock_open),
                    label: Text(context.tr('unlock')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
