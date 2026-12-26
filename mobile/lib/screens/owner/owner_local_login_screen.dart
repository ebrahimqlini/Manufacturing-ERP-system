import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/owner_session_provider.dart';
import '../../services/owner_account_service.dart';
import 'owner_account_creation_screen.dart';
import 'owner_home_screen.dart';

class OwnerLocalLoginScreen extends StatefulWidget {
  const OwnerLocalLoginScreen({super.key});

  @override
  State<OwnerLocalLoginScreen> createState() => _OwnerLocalLoginScreenState();
}

class _OwnerLocalLoginScreenState extends State<OwnerLocalLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  final _recoveryEmailController = TextEditingController();
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _loadingAccount = true;
  OwnerAccountRecord? _account;
  bool _obscurePassword = true;
  bool _obscureNewPassword = true;

  bool _recovery = false;
  String? _recoveryCode;
  bool _busy = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _loadAccount();
  }

  Future<void> _loadAccount() async {
    final service = context.read<OwnerSessionProvider>().service;
    final account = await service.localAccount();
    if (!mounted) return;
    setState(() {
      _account = account;
      _loadingAccount = false;
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _recoveryEmailController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<OwnerSessionProvider>();
    final success = await provider.loginOffline(
      email: _emailController.text,
      password: _passwordController.text,
    );
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const OwnerHomeScreen()),
      );
    }
  }

  void _startRecovery() {
    _recoveryEmailController.text = _emailController.text;
    _codeController.clear();
    _newPasswordController.clear();
    _confirmPasswordController.clear();
    setState(() {
      _recovery = true;
      _recoveryCode = null;
      _localError = null;
    });
  }

  void _exitRecovery() {
    _codeController.clear();
    _newPasswordController.clear();
    _confirmPasswordController.clear();
    setState(() {
      _recovery = false;
      _recoveryCode = null;
      _localError = null;
    });
  }

  Future<void> _requestCode() async {
    final email = _recoveryEmailController.text.trim();
    if (email.isEmpty) {
      setState(() => _localError = context.tr('required'));
      return;
    }
    setState(() {
      _busy = true;
      _localError = null;
    });
    try {
      final code = await context
          .read<OwnerSessionProvider>()
          .requestPasswordReset(email: email);
      if (!mounted) return;
      setState(() => _recoveryCode = code);
    } catch (error) {
      if (!mounted) return;
      setState(() => _localError = _localizeError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final code = _codeController.text.trim();
    final password = _newPasswordController.text;
    if (code.length != 4 || int.tryParse(code) == null) {
      setState(() => _localError = context.tr('recoveryCodeInvalidFormat'));
      return;
    }
    if (password.length < 8) {
      setState(() => _localError = context.tr('passwordTooShort'));
      return;
    }
    if (password != _confirmPasswordController.text) {
      setState(() => _localError = context.tr('passwordMismatch'));
      return;
    }
    setState(() {
      _busy = true;
      _localError = null;
    });
    try {
      await context.read<OwnerSessionProvider>().resetPassword(
        email: _recoveryEmailController.text.trim(),
        code: code,
        newPassword: password,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('recoverySuccess'))));
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const OwnerHomeScreen()),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _localError = _localizeError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _localizeError(Object error) {
    if (error is OwnerAccountException) {
      switch (error.code) {
        case 'password_too_short':
          return context.tr('passwordTooShort');
        case 'password_unchanged':
          return context.tr('newPasswordMustDiffer');
        default:
          return context.tr('resetError_${error.code}');
      }
    }
    return error.toString();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OwnerSessionProvider>();
    if (_loadingAccount) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_account == null) {
      // First launch after a verified Lease: create the initial Owner.
      return const OwnerAccountCreationScreen();
    }
    return Scaffold(
      appBar: AppBar(
        leading: _recovery
            ? IconButton(
                tooltip: context.tr('recoveryBackToLogin'),
                icon: const Icon(Icons.arrow_back),
                onPressed: _exitRecovery,
              )
            : null,
        title: Text(
          _recovery
              ? context.tr('recoveryTitle')
              : context.tr('ownerLocalLogin'),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: _recovery ? _buildRecovery() : _buildLogin(provider),
          ),
        ),
      ),
    );
  }

  Widget _buildLogin(OwnerSessionProvider provider) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    Icons.storefront_outlined,
                    size: 34,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                context.tr('ownerLocalLogin'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                context.tr('subscriptionStatus'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: context.tr('ownerEmail'),
                  prefixIcon: const Icon(Icons.email_outlined),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return context.tr('required');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: context.tr('ownerPassword'),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off
                          : Icons.visibility,
                    ),
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                  ),
                ),
                validator: (value) {
                  if (value == null || value.length < 8) {
                    return context.tr('ownerPassword');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 2),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: _startRecovery,
                  child: Text(context.tr('forgotPassword')),
                ),
              ),
              if (provider.error != null) ...[
                const SizedBox(height: 12),
                Text(
                  provider.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: provider.isLoading ? null : _submit,
                icon: provider.isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.login),
                label: Text(context.tr('loginOffline')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecovery() {
    final code = _recoveryCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.lock_reset_outlined,
          size: 60,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          context.tr('recoveryTitle'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          context.tr('recoveryEmailHint'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Text(
          context.tr('recoveryCodeNote'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        TextFormField(
          controller: _recoveryEmailController,
          keyboardType: TextInputType.emailAddress,
          enabled: code == null,
          decoration: InputDecoration(
            labelText: context.tr('ownerEmail'),
            prefixIcon: const Icon(Icons.email_outlined),
          ),
        ),
        if (code == null) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _requestCode,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.mail_outline),
            label: Text(context.tr('issueRecoveryCode')),
          ),
        ] else ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Column(
              children: [
                Text(
                  context.tr('recoveryCodeShown'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  code,
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 8,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr('recoveryCodeValidity'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _codeController,
            keyboardType: TextInputType.number,
            maxLength: 4,
            decoration: InputDecoration(
              labelText: context.tr('recoveryCodeLabel'),
              prefixIcon: const Icon(Icons.key_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _newPasswordController,
            obscureText: _obscureNewPassword,
            decoration: InputDecoration(
              labelText: context.tr('recoveryNewPassword'),
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureNewPassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () {
                  setState(() {
                    _obscureNewPassword = !_obscureNewPassword;
                  });
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _confirmPasswordController,
            obscureText: true,
            decoration: InputDecoration(
              labelText: context.tr('recoveryConfirmPassword'),
              prefixIcon: const Icon(Icons.lock_outline),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _resetPassword,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(context.tr('confirmRecovery')),
          ),
          Align(
            alignment: AlignmentDirectional.center,
            child: TextButton(
              onPressed: _busy ? null : _requestCode,
              child: Text(context.tr('newRecoveryCode')),
            ),
          ),
        ],
        if (_localError != null) ...[
          const SizedBox(height: 12),
          Text(
            _localError!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}
