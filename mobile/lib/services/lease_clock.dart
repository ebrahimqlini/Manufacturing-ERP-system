import 'clock.dart';
import 'subscription_clock_integrity.dart';

/// Why a guarded clock observation could not be used for a Lease decision.
enum LeaseClockFailure {
  /// The persisted clock record exists but cannot be decoded. This is not a
  /// first run, and it must not be treated as one.
  corruptedState,

  /// The secure clock store could not be read or written.
  storageFailure,
}

class LeaseClockException implements Exception {
  const LeaseClockException(this.failure, [this.cause]);

  final LeaseClockFailure failure;
  final Object? cause;

  @override
  String toString() => 'LeaseClockException($failure)';
}

/// Captures exactly one guarded clock observation per authorization decision.
///
/// `SubscriptionClockIntegrity.observe()` is called once; the resulting
/// [ClockObservation.effectiveNow] is exposed through an immutable synchronous
/// [Clock] so both [LeaseVerifier] and [LeaseAuthorization] use the same
/// instant. No additional wall-clock read happens inside the decision.
class LeaseDecisionTime {
  LeaseDecisionTime(this._clockIntegrity);

  final SubscriptionClockIntegrity _clockIntegrity;

  Future<LeaseDecisionClock> capture() async {
    final ClockObservation observation;
    try {
      observation = await _clockIntegrity.observe();
    } catch (error) {
      throw LeaseClockException(LeaseClockFailure.storageFailure, error);
    }
    if (observation.stateCorrupted) {
      throw const LeaseClockException(LeaseClockFailure.corruptedState);
    }
    return LeaseDecisionClock._(observation, _clockIntegrity);
  }
}

/// The single immutable instant used by one Lease authorization decision.
///
/// A backward clock jump is exposed as diagnostic metadata only: Policy B
/// never denies a still-valid signed Lease because of suspicion alone.
class LeaseDecisionClock implements Clock {
  LeaseDecisionClock._(this._observation, this._clockIntegrity);

  final ClockObservation _observation;
  final SubscriptionClockIntegrity _clockIntegrity;

  /// The exact guarded instant captured for this decision (UTC).
  DateTime get capturedNow => _observation.effectiveNow;

  /// Diagnostic only. It never changes [now] and never denies by itself.
  bool get backwardJumpSuspected => _observation.backwardJumpSuspected;

  /// Trusted evidence timestamp, never used as the current time.
  DateTime? get trustedVerifiedAt => _observation.trustedVerifiedAt;

  @override
  DateTime now() => _observation.effectiveNow;

  /// Records a successfully verified Lease timestamp as trusted evidence.
  ///
  /// Must only be called after signature and payload validation. It never
  /// advances or reduces [now].
  Future<bool> noteVerifiedLeaseTimestamp(DateTime validatedAt) =>
      _clockIntegrity.noteVerifiedPackageIssuedAt(validatedAt);
}
