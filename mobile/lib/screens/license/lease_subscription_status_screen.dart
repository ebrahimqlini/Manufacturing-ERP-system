import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/lease_activation_controller.dart';
import '../../services/lease_error.dart';
import '../../services/lease_runtime.dart';
import '../../services/lease_status_service.dart';
import 'lease_activation_screen.dart';
import 'lease_error_text.dart';
import 'lease_time_format.dart';

/// Read-only presentation of the verified server Lease status.
///
/// It uses the existing Lease store/verifier/authorization layer through
/// [LeaseStatusReader]; it is not the final protected-access gate.
///
/// All timestamps are shown in the device's local timezone and locale. The
/// original UTC instants are kept internally and server-side calculations are
/// never changed.
class LeaseSubscriptionStatusScreen extends StatefulWidget {
  const LeaseSubscriptionStatusScreen({
    super.key,
    this.statusReader,
    this.activationController,
    this.onGoToActivation,
    this.onLeave,
  });

  static const String routeName = '/lease-subscription-status';

  /// Injected by tests. Production builds use [LeaseRuntime].
  final LeaseStatusReader? statusReader;

  /// Injected by tests. Production builds use [LeaseRuntime].
  final LeaseActivationController? activationController;

  /// Injected by tests to observe navigation.
  final VoidCallback? onGoToActivation;

  /// When set, leaving this screen (AppBar arrow or Android back) calls this
  /// instead of popping back to the activation form.
  final VoidCallback? onLeave;

  @override
  State<LeaseSubscriptionStatusScreen> createState() =>
      _LeaseSubscriptionStatusScreenState();
}

class _LeaseSubscriptionStatusScreenState
    extends State<LeaseSubscriptionStatusScreen> {
  late final LeaseStatusReader _reader;
  late final LeaseActivationController _activationController;
  LeaseSubscriptionStatus? _status;
  bool _loading = true;
  bool _revalidating = false;
  String? _errorKey;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    final needsRuntime =
        widget.statusReader == null || widget.activationController == null;
    final runtime = needsRuntime ? LeaseRuntime.production() : null;
    _reader = widget.statusReader ?? runtime!.statusReader;
    _activationController =
        widget.activationController ?? runtime!.activationController;
    _load();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorKey = null;
    });
    try {
      final status = await _reader.inspect();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
        _elapsed = Duration.zero;
      });
      _restartTicker();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorKey = 'leaseErrorUnexpected';
        _loading = false;
      });
    }
  }

  /// Countdown ticks use monotonic elapsed time from the trusted decision
  /// instant, never the raw wall clock. No network request is made.
  void _restartTicker() {
    _ticker?.cancel();
    if (_status?.evaluatedAt == null) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed += const Duration(seconds: 1));
    });
  }

  DateTime? get _trustedNow {
    final base = _status?.evaluatedAt;
    return base?.add(_elapsed);
  }

  void _openActivation() {
    final callback = widget.onGoToActivation;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).pushNamed(LeaseActivationScreen.routeName);
  }

  /// Single navigation owner for the AppBar arrow and the Android back
  /// gesture, so the exit cannot run twice.
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    final callback = widget.onLeave;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).maybePop();
  }

  Future<void> _revalidate() async {
    if (_revalidating) return;
    setState(() => _revalidating = true);
    await _activationController.revalidate();
    if (!mounted) return;
    final state = _activationController.state;
    final failure = state.isFailure ? state.failure : null;
    setState(() => _revalidating = false);
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr(leaseFailureTextKey(failure)))),
      );
    }
    await _load();
    if (failure == LeaseOperationFailure.deviceRevoked) {
      // The verified revocation cleared the Lease and binding: go straight to
      // the activation flow that requires a fresh enrollment token.
      _openActivation();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: widget.onLeave == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: widget.onLeave == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _leave,
                ),
          title: Text(context.tr('leaseStatusTitle')),
          actions: [
            IconButton(
              tooltip: context.tr('leaseStatusRefresh'),
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _errorKey != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      context.tr(_errorKey!),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                )
              : _buildStatus(context, _status!),
        ),
      ),
    );
  }

  Widget _buildStatus(BuildContext context, LeaseSubscriptionStatus status) {
    final theme = Theme.of(context);
    final material = MaterialLocalizations.of(context);
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final header = _stateHeader(context, status.state);

    String instant(DateTime value) =>
        formatLocalDateTime(value, material, use24Hour: use24Hour);
    String countdown(DateTime expiry) {
      final trustedNow = _trustedNow;
      if (trustedNow == null) return '-';
      return formatCountdown(countdownUntil(expiry, trustedNow, Duration.zero));
    }

    final children = <Widget>[
      _StatusHeader(header: header, status: status),
      if (!status.isAuthorized &&
          status.state != LeasePresentationState.notActivated)
        _Section(
          title: context.tr('error'),
          icon: Icons.error_outline,
          children: [
            Text(
              context.tr('leaseStatusRevalidationNote'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      if (status.isAuthorized && status.evaluatedAt != null) ...[
        _Section(
          title: context.tr('leaseSectionSubscription'),
          icon: Icons.event_repeat,
          children: [
            if (status.factoryUsername != null)
              _row(
                context,
                context.tr('leaseStatusFactory'),
                status.factoryUsername!,
              ),
            if (status.subscriptionStartsOn != null)
              _row(
                context,
                context.tr('leaseSubscriptionStart'),
                formatCalendarDate(status.subscriptionStartsOn!, material),
              ),
            if (status.subscriptionEndsOn != null)
              _row(
                context,
                context.tr('leaseSubscriptionEnd'),
                formatCalendarDate(status.subscriptionEndsOn!, material),
              ),
            if (status.subscriptionEndsAt != null)
              _row(
                context,
                context.tr('leaseSubscriptionRemaining'),
                status.remainingSubscription != null &&
                        status.remainingSubscription! <= Duration.zero
                    ? context.tr('leaseSubscriptionEnded')
                    : countdown(status.subscriptionEndsAt!),
                emphasize: true,
              ),
          ],
        ),
        _Section(
          title: context.tr('leaseSectionGrace'),
          icon: Icons.hourglass_bottom,
          children: [
            if (status.graceEndsAt != null)
              _row(
                context,
                context.tr('leaseStatusGraceEnds'),
                instant(status.graceEndsAt!),
              ),
            if (status.graceEndsAt != null)
              _row(
                context,
                context.tr('leaseStatusGraceRemaining'),
                countdown(status.graceEndsAt!),
                emphasize: true,
              ),
            _explain(context, context.tr('leaseGraceExplain')),
          ],
        ),
        _Section(
          title: context.tr('leaseSectionOffline'),
          icon: Icons.cloud_off_outlined,
          children: [
            if (status.lastValidatedAt != null)
              _row(
                context,
                context.tr('leaseStatusLastValidated'),
                instant(status.lastValidatedAt!),
              ),
            if (status.offlineLimitAt != null)
              _row(
                context,
                context.tr('leaseStatusOfflineLimit'),
                instant(status.offlineLimitAt!),
              ),
            if (status.offlineLimitAt != null)
              _row(
                context,
                context.tr('leaseStatusOfflineRemaining'),
                countdown(status.offlineLimitAt!),
                emphasize: true,
              ),
            _explain(context, context.tr('leaseOfflineExplain')),
          ],
        ),
        _Section(
          title: context.tr('leaseSectionEffective'),
          icon: Icons.verified_outlined,
          children: [
            if (status.effectiveExpiresAt != null)
              _row(
                context,
                context.tr('leaseStatusEffectiveExpiry'),
                instant(status.effectiveExpiresAt!),
              ),
            if (status.effectiveExpiresAt != null)
              _row(
                context,
                context.tr('leaseStatusRemaining'),
                countdown(status.effectiveExpiresAt!),
                emphasize: true,
              ),
            _explain(context, context.tr('leaseEffectiveExplain')),
          ],
        ),
      ],
      if (status.backwardJumpSuspected)
        _note(context, context.tr('leaseStatusClockSuspected')),
      if (status.needsRevalidation)
        _note(context, context.tr('leaseStatusRevalidationNote')),
      _note(context, context.tr('leaseStatusAdminManaged')),
      if (status.needsRevalidation &&
          status.state != LeasePresentationState.notActivated) ...[
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: _revalidating ? null : _revalidate,
          icon: _revalidating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync),
          label: Text(
            _revalidating
                ? context.tr('leaseActivationInProgress')
                : context.tr('leaseStatusRevalidate'),
          ),
        ),
      ],
      if (status.state == LeasePresentationState.notActivated) ...[
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: _openActivation,
          child: Text(context.tr('leaseStatusGoToActivation')),
        ),
      ],
    ];

    return ListView(padding: const EdgeInsets.all(16), children: children);
  }

  _Header _stateHeader(BuildContext context, LeasePresentationState state) {
    final scheme = Theme.of(context).colorScheme;
    switch (state) {
      case LeasePresentationState.notActivated:
        return _Header(
          'leaseStatusNotActivated',
          Icons.info_outline,
          scheme.onSurfaceVariant,
        );
      case LeasePresentationState.active:
        return _Header(
          'leaseStatusActive',
          Icons.verified_outlined,
          scheme.primary,
        );
      case LeasePresentationState.grace:
        return _Header(
          'leaseStatusGrace',
          Icons.hourglass_bottom,
          scheme.tertiary,
        );
      case LeasePresentationState.revalidationRequired:
        return _Header(
          'leaseStatusRevalidationRequired',
          Icons.sync_problem,
          scheme.tertiary,
        );
      case LeasePresentationState.expired:
        return _Header('leaseStatusExpired', Icons.event_busy, scheme.error);
      case LeasePresentationState.invalidLease:
        return _Header(
          'leaseStatusInvalidLease',
          Icons.gpp_bad_outlined,
          scheme.error,
        );
      case LeasePresentationState.clockError:
        return _Header('leaseStatusClockError', Icons.schedule, scheme.error);
      case LeasePresentationState.storageError:
        return _Header(
          'leaseStatusStorageError',
          Icons.lock_outline,
          scheme.error,
        );
    }
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    bool emphasize = false,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: emphasize ? FontWeight.bold : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _explain(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _note(BuildContext context, String key) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(key, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.header, required this.status});

  final _Header header;
  final LeaseSubscriptionStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: header.color.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: 0.12),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: header.color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(header.icon, color: header.color, size: 30),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr(header.labelKey),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (status.isOfflineValid) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_off_outlined,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            context.tr('leaseStatusOfflineValid'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 19, color: colors.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Header {
  const _Header(this.labelKey, this.icon, this.color);

  final String labelKey;
  final IconData icon;
  final Color color;
}
