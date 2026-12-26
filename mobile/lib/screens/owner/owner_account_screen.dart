import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/owner_session_provider.dart';
import '../../services/owner_account_service.dart';
import '../../services/subscription_policy.dart';
import '../../widgets/subscription_status_card.dart';
import 'owner_local_login_screen.dart';

/// Personal account of the factory owner.
///
/// It shows only the data that belongs to the owner's own factory account on
/// this device and lets the owner replace the password that was handed over by
/// the platform administrator. The password is never displayed, never sent to
/// a server, and never leaves the phone.
class OwnerAccountScreen extends StatelessWidget {
  const OwnerAccountScreen({super.key});

  Future<void> _openChangePassword(BuildContext context) async {
    final provider = context.read<OwnerSessionProvider>();
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _ChangePasswordDialog(provider: provider),
    );
    if (changed == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('passwordChanged'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<OwnerSessionProvider>().session;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('ownerAccountTitle'))),
      body: session == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (_) => const OwnerLocalLoginScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.login),
                  label: Text(context.tr('ownerLocalLogin')),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
              children: [
                _buildIdentityCard(context, session),
                const SizedBox(height: 16),
                _buildDetailsCard(context, session),
                const SizedBox(height: 16),
                _buildSecurityCard(context),
              ],
            ),
    );
  }

  Widget _buildIdentityCard(BuildContext context, OwnerSession session) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: Theme.of(context).colorScheme.primary,
              child: Icon(
                Icons.person_outline,
                color: Theme.of(context).colorScheme.onPrimary,
                size: 32,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.ownerName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    session.ownerEmail,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${context.tr('factoryName')}: ${session.factoryName}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailsCard(BuildContext context, OwnerSession session) {
    final stateColor = subscriptionStateColor(
      session.state,
      context.appColors,
    );
    // Derive the display label from dates so the owner sees three distinct
    // states: active before end date, grace period within the 3-day offline
    // grace window, and expired once the grace window has passed.
    String statusKey;
    if (session.state == SubscriptionState.expired) {
      statusKey = 'subscriptionExpiredPleaseRenew';
    } else if (session.daysRemaining < 0) {
      // Inside the offline grace window: access still works but renewal is due.
      statusKey = 'subscriptionGracePeriod';
    } else {
      statusKey = subscriptionStateKey(session.state);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('accountDetails'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            _detailRow(context, context.tr('ownerName'), session.ownerName),
            _detailRow(context, context.tr('emailAddress'), session.ownerEmail),
            _detailRow(context, context.tr('factoryName'), session.factoryName),
            _detailRow(
              context,
              context.tr('subscriptionStart'),
              formatDateOnly(session.subscriptionStart),
            ),
            _detailRow(
              context,
              context.tr('subscriptionEnd'),
              formatDateOnly(session.subscriptionEnd),
            ),
            _detailRow(
              context,
              context.tr('subscriptionStatus'),
              context.tr(statusKey),
              valueColor: stateColor,
              icon: subscriptionStateIcon(session.state),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecurityCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('changePassword'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('ownerAccountPrivacyNote'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
              onPressed: () => _openChangePassword(context),
              icon: const Icon(Icons.lock_reset),
              label: Text(context.tr('changePassword')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(
    BuildContext context,
    String label,
    String value, {
    Color? valueColor,
    IconData? icon,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: valueColor),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: valueColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.provider});

  final OwnerSessionProvider provider;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.provider.changePassword(
        currentPassword: _currentController.text,
        newPassword: _newController.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _localizeError(error);
      });
    }
  }

  String _localizeError(Object error) {
    if (error is OwnerAccountException) {
      switch (error.code) {
        case 'invalid_current_password':
          return context.tr('incorrectCurrentPassword');
        case 'password_too_short':
          return context.tr('passwordTooShort');
        case 'password_unchanged':
          return context.tr('newPasswordMustDiffer');
        case 'not_signed_in':
        case 'not_owner':
        case 'session_account_mismatch':
          return context.tr('sessionExpiredSignInAgain');
      }
    }
    return error.toString();
  }

  String? _validateCurrent(String? value) {
    if (value == null || value.isEmpty) return context.tr('required');
    return null;
  }

  String? _validateNew(String? value) {
    if (value == null || value.isEmpty) return context.tr('required');
    if (value.length < 8) return context.tr('passwordTooShort');
    if (value == _currentController.text) {
      return context.tr('newPasswordMustDiffer');
    }
    return null;
  }

  String? _validateConfirm(String? value) {
    if (value == null || value.isEmpty) return context.tr('required');
    if (value != _newController.text) {
      return context.tr('passwordsDoNotMatch');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('changePassword')),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _currentController,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: context.tr('currentPassword'),
                  prefixIcon: const Icon(Icons.lock_outline),
                ),
                validator: _validateCurrent,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _newController,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: context.tr('newPassword'),
                  prefixIcon: const Icon(Icons.lock_reset),
                ),
                validator: _validateNew,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirmController,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: context.tr('confirmNewPassword'),
                  prefixIcon: const Icon(Icons.lock_reset),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure ? Icons.visibility_off : Icons.visibility,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: _validateConfirm,
                onFieldSubmitted: (_) {
                  if (!_busy) _submit();
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(context.tr('no')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(context.tr('yes')),
        ),
      ],
    );
  }
}
