import 'package:flutter/material.dart';

import '../../data/account_repository.dart';
import '../../data/local_database.dart';

import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/owner_session_provider.dart';
import '../../services/lease_activation_controller.dart';
import '../../services/lease_runtime.dart';
import '../../services/lease_status_service.dart';
import '../owner/owner_account_creation_screen.dart';
import '../owner/owner_home_screen.dart';
import '../owner/owner_local_login_screen.dart';
import 'lease_error_text.dart';
import 'lease_subscription_status_screen.dart';

/// Destination after activation, following the existing local auth state.
/// No new route is invented.
// The single authoritative Owner destination decision lives in
// activationCompletionDestination above.

Widget activationCompletionDestination({
  required bool ownerSignedIn,
  required bool hasOwnerAccount,
}) {
  if (ownerSignedIn) return const OwnerHomeScreen();
  if (hasOwnerAccount) return const OwnerLocalLoginScreen();
  return const OwnerAccountCreationScreen();
}

OwnerSessionProvider? _maybeOwnerSession(BuildContext context) {
  try {
    return Provider.of<OwnerSessionProvider>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Resolves the post-activation destination, loading the owner session
/// explicitly instead of misrouting while it is still unknown.
Future<Widget> resolveActivationDestination(BuildContext context) async {
  final owner = _maybeOwnerSession(context);
  if (owner == null) {
    // A missing provider proves nothing about the local account. Query the
    // authoritative repository through the existing database provider.
    final database = Provider.of<LocalDatabase>(context, listen: false);
    final exists = await AccountRepository(database).hasOwnerAccount();
    return activationCompletionDestination(
      ownerSignedIn: false,
      hasOwnerAccount: exists,
    );
  }
  if (owner.session == null && !owner.isLoading) {
    try {
      await owner.restore();
    } catch (_) {
      // A failed restore means "not signed in", never an activation loop.
    }
  }
  return activationCompletionDestination(
    ownerSignedIn: owner.session != null,
    hasOwnerAccount: await owner.hasLocalAccount(),
  );
}

/// Activation experience for an installation without a Lease.
///
/// This screen presents state only. It never performs networking or
/// cryptographic work itself: the injected [LeaseActivationController] owns the
/// existing `LeaseActivationService` flow.
class LeaseActivationScreen extends StatefulWidget {
  const LeaseActivationScreen({
    super.key,
    this.controller,
    this.statusReader,
    this.onViewStatus,
    this.onActivated,
  });

  static const String routeName = '/lease-activation';

  /// Injected by tests. Production builds use [LeaseRuntime].
  final LeaseActivationController? controller;

  /// Injected by tests. Production builds use [LeaseRuntime].
  final LeaseStatusReader? statusReader;

  /// Injected by tests to observe navigation. Production pushes the status
  /// route.
  final VoidCallback? onViewStatus;

  /// Injected by tests to observe the already-authorized redirect.
  final VoidCallback? onActivated;

  @override
  State<LeaseActivationScreen> createState() => _LeaseActivationScreenState();
}

class _LeaseActivationScreenState extends State<LeaseActivationScreen> {
  final TextEditingController _tokenController = TextEditingController();
  late final LeaseActivationController _controller;
  late final bool _ownsController;
  bool _obscureToken = true;
  bool _navigated = false;
  bool _alreadyAuthorized = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller =
        widget.controller ?? LeaseRuntime.production().activationController;
    _controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _redirectIfAuthorized();
    });
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) _controller.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  /// A valid Lease already on this installation must never show the
  /// enrollment form again. The stored Lease is verified before redirecting.
  Future<void> _redirectIfAuthorized() async {
    if (_navigated || _alreadyAuthorized) return;
    final reader =
        widget.statusReader ?? LeaseRuntime.production().statusReader;
    final status = await reader.inspect();
    if (!mounted || _navigated) return;
    if (!status.isAuthorized) return;
    setState(() => _alreadyAuthorized = true);
    final destination = await resolveActivationDestination(context);
    if (!mounted) return;
    _leave(destination);
  }

  void _leave(Widget destination) {
    if (_navigated || !mounted) return;
    _navigated = true;
    final callback = widget.onActivated;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => destination));
  }

  Future<void> _submit() async {
    if (_controller.state.isRunning || _controller.state.isSuccess) return;
    FocusScope.of(context).unfocus();
    await _controller.activate(_tokenController.text);
    if (!mounted) return;
    if (_controller.state.isSuccess) _tokenController.clear();
  }

  Future<void> _openStatus() async {
    final callback = widget.onViewStatus;
    if (callback != null) {
      callback();
      return;
    }
    final navigator = Navigator.of(context);
    final destination = await resolveActivationDestination(context);
    if (!mounted) return;
    navigator.pushReplacement(
      MaterialPageRoute(
        builder: (_) => LeaseSubscriptionStatusScreen(
          // Going back from the status screen continues into the ERP flow,
          // never to the enrollment form.
          onLeave: () {
            navigator.pushReplacement(
              MaterialPageRoute(builder: (_) => destination),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = _controller.state;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('leaseActivationTitle'))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(
                    Icons.verified_user_outlined,
                    size: 34,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                context.tr('leaseActivationTitle'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                context.tr('leaseActivationIntro'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              if (_alreadyAuthorized) ...[
                const Center(child: CircularProgressIndicator()),
              ] else if (state.isSuccess) ...[
                _MessageCard(
                  background: theme.colorScheme.secondaryContainer,
                  foreground: theme.colorScheme.onSecondaryContainer,
                  icon: Icons.verified_outlined,
                  title: context.tr('leaseActivationSuccessTitle'),
                  body: context.tr('leaseActivationSuccessBody'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _openStatus,
                  child: Text(context.tr('leaseActivationViewStatus')),
                ),
              ] else ...[
                TextField(
                  controller: _tokenController,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: state.isRunning ? null : (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: context.tr('leaseEnrollmentToken'),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureToken
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (state.isRunning) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('leaseActivationInProgress'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                ],
                ElevatedButton(
                  onPressed: state.isRunning ? null : _submit,
                  child: Text(context.tr('leaseActivationStart')),
                ),
                if (state.isFailure) ...[
                  const SizedBox(height: 16),
                  _MessageCard(
                    background: theme.colorScheme.errorContainer,
                    foreground: theme.colorScheme.onErrorContainer,
                    icon: Icons.error_outline,
                    title: context.tr('error'),
                    body: context.tr(leaseFailureTextKey(state.failure)),
                    extra: [
                      if (state.enrollmentTokenPossiblyConsumed)
                        context.tr('leaseTokenPossiblyConsumed'),
                      if (state.challengePossiblyConsumed)
                        context.tr('leaseChallengePossiblyConsumed'),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    required this.background,
    required this.foreground,
    required this.icon,
    required this.title,
    required this.body,
    this.extra = const [],
  });

  final Color background;
  final Color foreground;
  final IconData icon;
  final String title;
  final String body;
  final List<String> extra;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(body, style: TextStyle(color: foreground)),
          for (final line in extra) ...[
            const SizedBox(height: 8),
            Text(line, style: TextStyle(color: foreground)),
          ],
        ],
      ),
    );
  }
}
