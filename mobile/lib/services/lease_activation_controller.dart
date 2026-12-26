import 'package:flutter/foundation.dart';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import 'lease_activation_service.dart';
import 'lease_error.dart';
import 'lease_revalidation_lock.dart';

enum LeaseActivationPhase { idle, running, success, failure }

/// Explicit outcome of one revalidation attempt.
enum LeaseRevalidationOutcome {
  success,
  revoked,
  skipped,
  alreadyRunning,
  retryableFailure,
  permanentFailure,
}

/// Immutable presentation state for one activation attempt.
class LeaseActivationState {
  const LeaseActivationState({
    required this.phase,
    this.failure,
    this.errorDetail,
    this.enrollmentTokenPossiblyConsumed = false,
    this.challengePossiblyConsumed = false,
    this.localStateCleared = false,
    this.result,
  });

  final LeaseActivationPhase phase;

  /// Safe typed failure. Null only for [LeaseActivationPhase] values that are
  /// not a known operation failure (or for success/idle).
  final LeaseOperationFailure? failure;
  final String? errorDetail;

  /// The token may have been consumed server-side even though the client did
  /// not receive a conclusive response. Never retried automatically.
  final bool enrollmentTokenPossiblyConsumed;
  final bool challengePossiblyConsumed;

  /// True only when a verified revocation cleared the Lease and binding.
  final bool localStateCleared;
  final LeaseActivationResult? result;

  bool get isRunning => phase == LeaseActivationPhase.running;
  bool get isSuccess => phase == LeaseActivationPhase.success;
  bool get isFailure => phase == LeaseActivationPhase.failure;
}

/// Owns the activation attempt lifecycle and prevents duplicate submissions.
class LeaseActivationController extends ChangeNotifier {
  LeaseActivationController({
    required Future<LeaseActivationResult> Function(String enrollmentToken)
        activate,
    Future<LeaseActivationResult> Function(
      LeaseRevalidationOwnership? ownership,
    )? revalidate,
    LeaseRevalidationLock? lock,
  })  : _activate = activate,
        _revalidate = revalidate,
        _lock = lock;

  final Future<LeaseActivationResult> Function(String enrollmentToken)
      _activate;
  final Future<LeaseActivationResult> Function(
    LeaseRevalidationOwnership? ownership,
  )? _revalidate;
  final LeaseRevalidationLock? _lock;

  LeaseActivationState _state = const LeaseActivationState(
    phase: LeaseActivationPhase.idle,
  );

  LeaseActivationState get state => _state;

  Future<void> activate(String enrollmentToken) async {
    // A running attempt is never duplicated; single-use operations must not
    // be replayed.
    if (_state.isRunning) return;

    final token = enrollmentToken.trim();
    if (token.isEmpty) {
      _update(const LeaseActivationState(
        phase: LeaseActivationPhase.failure,
        failure: LeaseOperationFailure.enrollmentTokenRejected,
      ));
      return;
    }

    await _run(() => _activate(token));
  }

  /// Revalidates the existing registration. No enrollment token is used.
  ///
  /// The controller is the single owner of the cross-isolate lock, so every
  /// caller (worker, startup, resume, manual) is serialized exactly once.
  Future<LeaseRevalidationOutcome> revalidate({String trigger = 'manual'}) async {
    final operation = _revalidate;
    if (operation == null) {
      return LeaseRevalidationOutcome.permanentFailure;
    }
    final lock = _lock;
    if (lock == null) {
      await _run(() => operation(null));
    } else {
      final ran = await lock.runExclusive((ownership) async {
        await _run(() => operation(ownership));
        return true;
      });
      if (ran == null) {
        _debug('trigger=$trigger lock=already_running outcome=skipped');
        return LeaseRevalidationOutcome.alreadyRunning;
      }
    }
    final outcome = _outcome();
    _debug('trigger=$trigger lock=acquired outcome=${outcome.name}');
    return outcome;
  }

  LeaseRevalidationOutcome _outcome() {
    final state = _state;
    if (state.isSuccess) return LeaseRevalidationOutcome.success;
    if (state.isFailure &&
        state.failure == LeaseOperationFailure.deviceRevoked &&
        state.localStateCleared) {
      return LeaseRevalidationOutcome.revoked;
    }
    if (state.isFailure) {
      switch (state.failure) {
        case LeaseOperationFailure.networkUnavailable:
        case LeaseOperationFailure.timeout:
        case LeaseOperationFailure.serverUnavailable:
        case LeaseOperationFailure.rateLimited:
          return LeaseRevalidationOutcome.retryableFailure;
        default:
          return LeaseRevalidationOutcome.permanentFailure;
      }
    }
    return LeaseRevalidationOutcome.permanentFailure;
  }

  static void _debug(String message) {
    if (kDebugMode) debugPrint('[lease-revalidation] $message');
  }

  Future<void> _run(Future<LeaseActivationResult> Function() operation) async {
    if (_state.isRunning) return;
    _update(const LeaseActivationState(phase: LeaseActivationPhase.running));
    try {
      final result = await operation();
      _update(LeaseActivationState(
        phase: LeaseActivationPhase.success,
        result: result,
      ));
    } on LeaseOperationException catch (error) {
      _update(LeaseActivationState(
        phase: LeaseActivationPhase.failure,
        failure: error.failure,
        errorDetail: error.serverReason,
        enrollmentTokenPossiblyConsumed:
            error.enrollmentTokenPossiblyConsumed,
        challengePossiblyConsumed: error.challengePossiblyConsumed,
        localStateCleared: error.localStateCleared,
      ));
    } catch (_) {
      // Unknown failures are never treated as success and never expose the
      // raw exception text.
      _update(const LeaseActivationState(
        phase: LeaseActivationPhase.failure,
        errorDetail: 'unexpected',
      ));
    }
  }

  void reset() {
    if (_state.isRunning) return;
    _update(const LeaseActivationState(phase: LeaseActivationPhase.idle));
  }

  void _update(LeaseActivationState state) {
    _state = state;
    notifyListeners();
  }
}
