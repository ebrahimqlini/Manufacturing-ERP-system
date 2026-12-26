import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/local_identity_service.dart';
import 'customer/customer_catalog_screen.dart';
import 'employee/employee_local_home_screen.dart';

/// Offline sign-in for employees and customers created from local invitations.
///
/// Authentication, throttling, permission lookup, and actor-holder wiring are
/// all performed by [LocalIdentityService]; this screen only collects input
/// and routes by the returned role.
class LocalAccountLoginScreen extends StatefulWidget {
  const LocalAccountLoginScreen({super.key});

  @override
  State<LocalAccountLoginScreen> createState() =>
      _LocalAccountLoginScreenState();
}

class _LocalAccountLoginScreenState extends State<LocalAccountLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _subject = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _subject.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final session = await context.read<LocalIdentityService>().login(
        subject: _subject.text,
        password: _password.text,
      );
      if (!mounted) return;
      final destination = session.role == 'CUSTOMER'
          ? const CustomerCatalogScreen()
          : const EmployeeLocalHomeScreen();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => destination),
        (route) => false,
      );
    } catch (error) {
      if (!mounted) return;
      final colors = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            localizedError(context, error),
            style: TextStyle(color: colors.onErrorContainer),
          ),
          backgroundColor: colors.errorContainer,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeemInvitation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => const _RedeemInvitationDialog(),
    );
    if (result == true && mounted) {
      _subject.clear();
      _password.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('localAccountSignIn'))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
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
                        Icons.badge_outlined,
                        size: 34,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.tr('localAccountSignInSubtitle'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _subject,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: context.tr('signInName'),
                      prefixIcon: const Icon(Icons.person_outline),
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? context.tr('requiredField')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    obscureText: _obscure,
                    onFieldSubmitted: (_) => _signIn(),
                    decoration: InputDecoration(
                      labelText: context.tr('password'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                    validator: (value) => (value == null || value.isEmpty)
                        ? context.tr('passwordRequired')
                        : null,
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: _busy ? null : _signIn,
                    child: _busy
                        ? SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          )
                        : Text(context.tr('login')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _redeemInvitation,
                    icon: const Icon(Icons.card_giftcard_outlined),
                    label: Text(context.tr('signInWithInvitation')),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.tr('localSessionNote'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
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

class _RedeemInvitationDialog extends StatefulWidget {
  const _RedeemInvitationDialog();

  @override
  State<_RedeemInvitationDialog> createState() =>
      _RedeemInvitationDialogState();
}

class _RedeemInvitationDialogState extends State<_RedeemInvitationDialog> {
  final _code = TextEditingController();
  final _subject = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _subject.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text != _confirm.text) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.tr('passwordMismatch'))));
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<LocalIdentityService>().redeemInvitation(
        code: _code.text,
        subject: _subject.text,
        password: _password.text,
      );
      if (!mounted) return;
      final colors = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('accountCreatedFromInvitation'),
            style: TextStyle(color: colors.onSuccessContainer),
          ),
          backgroundColor: colors.successContainer,
        ),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final colors = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            localizedError(context, error),
            style: TextStyle(color: colors.onErrorContainer),
          ),
          backgroundColor: colors.errorContainer,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('redeemInvitationTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _code,
              decoration: InputDecoration(
                labelText: context.tr('invitationShortCode'),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _subject,
              decoration: InputDecoration(labelText: context.tr('signInName')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(labelText: context.tr('password')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.tr('passwordConfirm'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(context.tr('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(context.tr('createAccount')),
        ),
      ],
    );
  }
}
