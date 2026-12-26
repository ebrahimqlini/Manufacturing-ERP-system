import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/owner_session_provider.dart';
import '../../services/lease_runtime.dart';
import '../../services/lease_status_service.dart';
import '../license/lease_time_format.dart';
import 'owner_home_screen.dart';

/// One-time local Owner bootstrap authorized by a verified server Lease.
///
/// This screen is only reachable after the License Gate allowed access. It
/// re-reads the verified Lease status before creating anything and never
/// bypasses the gate.
class OwnerAccountCreationScreen extends StatefulWidget {
  const OwnerAccountCreationScreen({super.key, this.statusReader});

  final LeaseStatusReader? statusReader;

  @override
  State<OwnerAccountCreationScreen> createState() =>
      _OwnerAccountCreationScreenState();
}

class _OwnerAccountCreationScreenState
    extends State<OwnerAccountCreationScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  bool _showPassword = false;
  bool _showConfirm = false;
  bool _submitting = false;
  bool _statusLoading = true;
  String? _errorKey;
  LeaseSubscriptionStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadStatus());
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final reader =
        widget.statusReader ?? LeaseRuntime.production().statusReader;
    final status = await reader.inspect();
    if (!mounted) return;
    setState(() {
      _status = status;
      _statusLoading = false;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_password.text != _confirm.text) {
      setState(() => _errorKey = 'ownerPasswordMismatch');
      return;
    }
    final status = _status;
    final factoryId = status?.factoryAccountId;
    final start = parseCalendarDate(status?.subscriptionStartsOn ?? '');
    final end = parseCalendarDate(status?.subscriptionEndsOn ?? '');
    if (status == null ||
        !status.isAuthorized ||
        factoryId == null ||
        start == null ||
        end == null) {
      setState(() => _errorKey = 'ownerBootstrapRequiresLease');
      return;
    }

    setState(() {
      _submitting = true;
      _errorKey = null;
    });
    final provider = context.read<OwnerSessionProvider>();
    final created = await provider.bootstrapOwner(
      ownerName: _name.text,
      email: _email.text,
      password: _password.text,
      factoryAccountId: factoryId,
      factoryUsername: status.factoryUsername ?? '',
      subscriptionStart: start,
      subscriptionEnd: end,
    );
    if (!mounted) return;
    if (!created) {
      setState(() {
        _submitting = false;
        _errorKey = 'ownerCreateAccountFailed';
      });
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const OwnerHomeScreen()),
      (_) => false,
    );
  }

  String? _validateName(String? value) =>
      (value ?? '').trim().isEmpty ? context.tr('ownerNameRequired') : null;

  String? _validateEmail(String? value) {
    final text = (value ?? '').trim();
    final at = text.indexOf('@');
    if (at <= 0 || !text.substring(at + 1).contains('.')) {
      return context.tr('ownerEmailInvalid');
    }
    return null;
  }

  String? _validatePassword(String? value) =>
      (value ?? '').length < 8 ? context.tr('ownerPasswordTooShort') : null;

  String? _validateConfirm(String? value) => (value ?? '') != _password.text
      ? context.tr('ownerPasswordMismatch')
      : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(
                          alpha: 0.12,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.person_add_alt_1_outlined,
                        size: 34,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.tr('ownerCreateAccountTitle'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('ownerCreateAccountSubtitle'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_statusLoading)
                    const Center(child: CircularProgressIndicator())
                  else if (_status == null || !_status!.isAuthorized)
                    _Message(
                      color: theme.colorScheme.errorContainer,
                      onColor: theme.colorScheme.onErrorContainer,
                      text: context.tr('ownerBootstrapRequiresLease'),
                    )
                  else
                    Card(
                      elevation: 0,
                      color: theme.colorScheme.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextFormField(
                                controller: _name,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: context.tr('ownerFullName'),
                                  prefixIcon: const Icon(Icons.person_outline),
                                  border: const OutlineInputBorder(),
                                ),
                                validator: _validateName,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _email,
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: context.tr('ownerEmailAddress'),
                                  prefixIcon: const Icon(Icons.mail_outline),
                                  border: const OutlineInputBorder(),
                                ),
                                validator: _validateEmail,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _password,
                                obscureText: !_showPassword,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: context.tr('ownerPassword'),
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _showPassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                    onPressed: () => setState(
                                      () => _showPassword = !_showPassword,
                                    ),
                                  ),
                                ),
                                validator: _validatePassword,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _confirm,
                                obscureText: !_showConfirm,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: InputDecoration(
                                  labelText: context.tr('ownerConfirmPassword'),
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _showConfirm
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                    onPressed: () => setState(
                                      () => _showConfirm = !_showConfirm,
                                    ),
                                  ),
                                ),
                                validator: _validateConfirm,
                              ),
                              if (_errorKey != null) ...[
                                const SizedBox(height: 14),
                                _Message(
                                  color: theme.colorScheme.errorContainer,
                                  onColor: theme.colorScheme.onErrorContainer,
                                  text: context.tr(_errorKey!),
                                ),
                              ],
                              const SizedBox(height: 18),
                              FilledButton(
                                onPressed: _submitting ? null : _submit,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                child: _submitting
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(
                                        context.tr('ownerCreateAccountButton'),
                                      ),
                              ),
                            ],
                          ),
                        ),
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

class _Message extends StatelessWidget {
  const _Message({
    required this.color,
    required this.onColor,
    required this.text,
  });

  final Color color;
  final Color onColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: onColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: onColor, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
