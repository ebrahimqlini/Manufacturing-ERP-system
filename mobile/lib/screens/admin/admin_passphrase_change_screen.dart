import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/admin_provider.dart';
import 'admin_error_text.dart';

class AdminPassphraseChangeScreen extends StatefulWidget {
  const AdminPassphraseChangeScreen({super.key});

  @override
  State<AdminPassphraseChangeScreen> createState() =>
      _AdminPassphraseChangeScreenState();
}

class _AdminPassphraseChangeScreenState
    extends State<AdminPassphraseChangeScreen> {
  final _formKey = GlobalKey<FormState>();
  final _keyController = TextEditingController();
  final _newPassphraseController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _keyController.dispose();
    _newPassphraseController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<AdminProvider>();
    final ok = await provider.resetPassphrase(
      privateKeyBase64: _keyController.text,
      newPassphrase: _newPassphraseController.text,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('adminPassphraseResetDone'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AdminProvider>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('adminPassphraseReset'))),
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
                    Icons.lock_reset_outlined,
                    size: 56,
                    color: context.appColors.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr('adminPassphraseResetHint'),
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (provider.error != null) ...[
                    Text(
                      adminErrorText(
                        context,
                        code: provider.errorCode,
                        message: provider.error,
                      ),
                      style: TextStyle(color: context.appColors.error),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _keyController,
                    enabled: !provider.isLoading,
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
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _newPassphraseController,
                    enabled: !provider.isLoading,
                    obscureText: _obscureNew,
                    decoration: InputDecoration(
                      labelText: context.tr('adminNewPassphrase'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureNew ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () => setState(() {
                          _obscureNew = !_obscureNew;
                        }),
                      ),
                    ),
                    validator: (value) {
                      if (value == null || value.length < 8) {
                        return context.tr('adminPassphraseTooShort');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _confirmController,
                    enabled: !provider.isLoading,
                    obscureText: _obscureConfirm,
                    decoration: InputDecoration(
                      labelText: context.tr('adminConfirmPassphrase'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureConfirm
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () => setState(() {
                          _obscureConfirm = !_obscureConfirm;
                        }),
                      ),
                    ),
                    validator: (value) {
                      if (value != _newPassphraseController.text) {
                        return context.tr('adminPassphraseMismatch');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: provider.isLoading ? null : _submit,
                    icon: provider.isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(context.tr('adminPassphraseReset')),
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
