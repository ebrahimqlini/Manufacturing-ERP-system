import 'dart:convert';

import 'clock.dart';
import 'secret_store.dart';

/// Device-local subscription clock integrity.
///
/// ## The device clock is NOT tamper-proof
///
/// Every date in the local subscription model (inclusive end date, three-day
/// grace, revision ordering) is stored data. Expiry is derived from dates and
/// the current clock, never from a stored mutable flag. But the wall clock on
/// an Android device can be changed by anyone who controls the device, both
/// from Settings and from a modified OS image. This class therefore treats the
/// device clock as **plausible evidence, not trusted fact**:
///
/// 1. **Monotonic observation floor.** Every guarded clock observation records
///    the highest plausible instant ever observed on this device, in the
///    platform secure store (outside SQLite, outside backup payloads, never
///    exported or restored). A later observation that has moved backwards
///    relative to that floor could otherwise add subscription days for a
///    device owner without any platform-administrator action. Guarded
///    evaluations therefore never use a time earlier than the floor: rolling
///    the clock back cannot silently extend access, inside the grace window or
///    otherwise.
/// 2. **Backward-jump suspicion.** A backward jump larger than
///    [backwardTolerance] (default 6 hours, generous for benign NTP
///    corrections, normally seconds to minutes) is flagged as suspected clock
///    manipulation and recorded as a persistent suspicion episode. The service
///    layer writes an owner audit record when this happens during login,
///    relaunch, status refresh, provisioning, or package import. Small
///    backward corrections inside the tolerance are absorbed silently:
///    subscription time simply does not rewind for them.
/// 3. **Verified-package evidence, with bounds.** Entitlement packages are
///    signed by the pinned platform-administrator key, so their `issued_at`
///    timestamp is a *trusted* time sample, unlike the wall clock. The newest
///    plausible verified stamp (`issuedAt <= now + [futureStampTolerance]`,
///    default 48 hours, so a badly wrong administrator clock cannot dominate)
///    is persisted as durable trusted-time evidence. It never advances or
///    retards the effective "now" on its own — that would punish a device
///    whose clock is merely slightly behind the administrator's — and no
///    access decision is taken from it; rollback protection rests on the
///    observation floor. Implausible future stamps are counted and ignored.
/// 4. **Nobody can extend access backwards.** Access extensions come only from
///    newer verified packages with a higher revision, applied through the
///    normal verification flow. The floor only ever limits, never grants.
///
/// ## Residual limitations (explicit)
///
/// - The floor lives in the platform secure store on the same device. A person
///   who clears application data (or wipes and re-provisions the device)
///   clears both the factory database and the floor together. That path
///   destroys all factory data as well and requires the platform
///   administrator to re-issue a provisioning package; it is an external
///   reconstruction, not silently extended access.
/// - The floor is not hardware-backed, and there is no trusted online time
///   authority in this architecture, so none is claimed.
/// - If the device clock was genuinely fast, the floor can absorb a few hours
///   of real usable time; if it was genuinely slow, the owner loses at most
///   the backward-jump span. Fast drift beyond the tolerance surfaces later as
///   the same "suspected backward jump" record when the clock is corrected.
/// - None of this is server-grade revocation or tamper-proof time. Claiming
///   either would require a trusted online authority or suitable hardware
///   support.
///
/// The subscription policy itself is unchanged: the inclusive end date plus
/// the configured three grace days still defines access. This class only
/// controls which "today" the derivation is allowed to use.
class SubscriptionClockIntegrity {
  SubscriptionClockIntegrity({
    required this.secretStore,
    required this.clock,
    this.backwardTolerance = const Duration(hours: 6),
    this.futureStampTolerance = const Duration(hours: 48),
  });

  /// Persisted record key. Timestamps are not confidential; the secure store
  /// is used so the record is outside SQLite, outside backups, and outside
  /// any exported or restored payload.
  static const String storageKey = 'subscription_clock_integrity_v1';

  final SecretStore secretStore;
  final Clock clock;

  final Duration backwardTolerance;
  final Duration futureStampTolerance;

  /// Snapshot plus the effective "now" after a tamper-resistant observation.
  ///
  /// This advances the observation floor, so only call it on paths that make a
  /// subscription-relevant decision: login, relaunch/restore, status refresh,
  /// provisioning, and package import.
  Future<ClockObservation> observe() async {
    final wall = clock.now();
    final record = await _load();
    if (record.corrupted) {
      // Existing but undecodable state: fail closed at the decision layer.
      // Do not save, so the corrupted evidence is not silently overwritten.
      return ClockObservation(
        wallClock: wall,
        effectiveNow: wall,
        backwardJumpSuspected: false,
        suspicionCount: 0,
        lastSuspicionAt: null,
        observedFloorAt: null,
        trustedVerifiedAt: null,
        stateCorrupted: true,
      );
    }
    int? observedFloor = record.observedFloorMillis;

    final suspected =
        observedFloor != null &&
        wall.millisecondsSinceEpoch <
            observedFloor - backwardTolerance.inMilliseconds;

    DateTime effectiveNow = wall;
    if (observedFloor != null && wall.millisecondsSinceEpoch < observedFloor) {
      effectiveNow = _fromMillis(observedFloor);
    } else {
      record.observedFloorMillis = wall.toUtc().millisecondsSinceEpoch;
      observedFloor = record.observedFloorMillis;
      await _save(record);
    }

    var suspicionCount = record.suspicionCount;
    final initialSuspicionCount = suspicionCount;
    DateTime? lastSuspicionAt = record.lastSuspicionMillis == null
        ? null
        : _fromMillis(record.lastSuspicionMillis!);
    if (suspected) {
      final newEpisode = !record.suspicionCurrentlyOpen;
      if (newEpisode) {
        suspicionCount += 1;
        lastSuspicionAt = effectiveNow;
        record.suspicionCount = suspicionCount;
        record.lastSuspicionMillis = lastSuspicionAt.millisecondsSinceEpoch;
        record.suspicionCurrentlyOpen = true;
        await _save(record);
      }
    } else if (record.suspicionCurrentlyOpen) {
      record.suspicionCurrentlyOpen = false;
      await _save(record);
    }

    final verified = record.verifiedFloorMillis;
    return ClockObservation(
      wallClock: wall,
      effectiveNow: effectiveNow,
      backwardJumpSuspected: suspected,
      suspicionCount: suspicionCount,
      lastSuspicionAt: lastSuspicionAt,
      observedFloorAt: observedFloor == null
          ? null
          : _fromMillis(observedFloor),
      trustedVerifiedAt: verified == null ? null : _fromMillis(verified),
      futureStampCount: record.futureStampCount,
      suspicionEpisodeOpened: suspicionCount > initialSuspicionCount,
    );
  }

  /// Records the signed `issued_at` of a verified entitlement package.
  ///
  /// Returns `true` when the timestamp is plausible against the current wall
  /// clock and was stored as evidence; `false` when it was judged implausible
  /// (more than [futureStampTolerance] ahead) and ignored. Implausible
  /// timestamps are counted so a review can see them, but they never influence
  /// any access decision.
  Future<bool> noteVerifiedPackageIssuedAt(DateTime issuedAt) async {
    final wall = clock.now();
    final utc = issuedAt.toUtc();
    final record = await _load();
    if (utc.isAfter(wall.add(futureStampTolerance))) {
      record.futureStampCount += 1;
      record.lastFutureStampMillis = utc.millisecondsSinceEpoch;
      await _save(record);
      return false;
    }
    final millis = utc.millisecondsSinceEpoch;
    final verified = record.verifiedFloorMillis;
    if (verified == null || millis > verified) {
      record.verifiedFloorMillis = millis;
      await _save(record);
    }
    return true;
  }

  /// Read-only snapshot for diagnostics and the subscription card. Does not
  /// advance the observation floor.
  Future<ClockObservation> state() async {
    final record = await _load();
    final observed = record.observedFloorMillis;
    final verified = record.verifiedFloorMillis;
    final now = clock.now();
    return ClockObservation(
      wallClock: now,
      effectiveNow: observed != null && now.millisecondsSinceEpoch < observed
          ? _fromMillis(observed)
          : now,
      backwardJumpSuspected: false,
      suspicionCount: record.suspicionCount,
      lastSuspicionAt: record.lastSuspicionMillis == null
          ? null
          : _fromMillis(record.lastSuspicionMillis!),
      observedFloorAt: observed == null ? null : _fromMillis(observed),
      trustedVerifiedAt: verified == null ? null : _fromMillis(verified),
      futureStampCount: record.futureStampCount,
      stateCorrupted: record.corrupted,
    );
  }

  Future<_ClockRecord> _load() async {
    final raw = await secretStore.read(storageKey);
    if (raw == null || raw.isEmpty) {
      return _ClockRecord();
    }
    try {
      return _ClockRecord.fromJson(
        (jsonDecode(raw) as Map).map(
          (key, value) => MapEntry(key.toString(), value),
        ),
      );
    } catch (_) {
      // Existing but undecodable state is NOT a first run: flag it so the
      // authorization layer can fail closed and the record is not overwritten.
      return _ClockRecord()..corrupted = true;
    }
  }

  Future<void> _save(_ClockRecord record) {
    return secretStore.write(storageKey, jsonEncode(record.toJson()));
  }

  DateTime _fromMillis(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toUtc();
}

/// Result of one clock-integrity observation.
class ClockObservation {
  const ClockObservation({
    required this.wallClock,
    required this.effectiveNow,
    required this.backwardJumpSuspected,
    required this.suspicionCount,
    required this.observedFloorAt,
    required this.trustedVerifiedAt,
    required this.lastSuspicionAt,
    this.futureStampCount = 0,
    this.suspicionEpisodeOpened = false,
    this.stateCorrupted = false,
  });

  /// Raw device clock reading for this observation.
  final DateTime wallClock;

  /// The time subscription decisions must use: at least the persisted
  /// observation floor.
  final DateTime effectiveNow;

  /// True when the device clock jumped backwards beyond the tolerance.
  final bool backwardJumpSuspected;
  final int suspicionCount;
  final DateTime? lastSuspicionAt;

  /// Newest wall-clock instant this device has ever reported.
  final DateTime? observedFloorAt;

  /// Newest plausible `issued_at` from a verified signed package: trusted
  /// time evidence, never used to advance "now" by itself.
  final DateTime? trustedVerifiedAt;

  final int futureStampCount;

  /// True when the persisted clock record existed but could not be decoded.
  ///
  /// This is deliberately different from a missing record (legitimate first
  /// run). Subscription decisions must fail closed when it is true.
  final bool stateCorrupted;

  /// True only for the observation that opened a new suspicion episode, i.e.
  /// the one that incremented [suspicionCount]. Callers that audit should use
  /// this, so repeated suspected observations inside one episode are counted
  /// once.
  final bool suspicionEpisodeOpened;
}

class _ClockRecord {
  _ClockRecord({
    this.observedFloorMillis,
    this.verifiedFloorMillis,
    this.suspicionCount = 0,
    this.lastSuspicionMillis,
    this.suspicionCurrentlyOpen = false,
    this.futureStampCount = 0,
    this.lastFutureStampMillis,
  });

  /// Highest wall-clock instant ever observed on this device.
  int? observedFloorMillis;

  /// Newest plausible `issued_at` from a verified signed package.
  int? verifiedFloorMillis;

  int suspicionCount = 0;
  int? lastSuspicionMillis;
  bool suspicionCurrentlyOpen = false;
  int futureStampCount = 0;
  int? lastFutureStampMillis;

  /// True when the persisted record could not be decoded. Never serialized.
  bool corrupted = false;

  int? get effectiveFloorMillis {
    int? floor;
    if (observedFloorMillis != null) floor = observedFloorMillis;
    if (verifiedFloorMillis != null &&
        (floor == null || verifiedFloorMillis! > floor)) {
      floor = verifiedFloorMillis;
    }
    return floor;
  }

  factory _ClockRecord.fromJson(Map<String, Object?> json) => _ClockRecord(
    observedFloorMillis: _optionalInt(json['observedFloorMs']),
    verifiedFloorMillis: _optionalInt(json['verifiedFloorMs']),
    suspicionCount: (json['suspicionCount'] as num?)?.toInt() ?? 0,
    lastSuspicionMillis: _optionalInt(json['lastSuspicionMs']),
    suspicionCurrentlyOpen: json['suspicionOpen'] == true,
    futureStampCount: (json['futureStampCount'] as num?)?.toInt() ?? 0,
    lastFutureStampMillis: _optionalInt(json['lastFutureStampMs']),
  );

  Map<String, Object?> toJson() => {
    if (observedFloorMillis != null) 'observedFloorMs': observedFloorMillis,
    if (verifiedFloorMillis != null) 'verifiedFloorMs': verifiedFloorMillis,
    'suspicionCount': suspicionCount,
    if (lastSuspicionMillis != null) 'lastSuspicionMs': lastSuspicionMillis,
    'suspicionOpen': suspicionCurrentlyOpen,
    'futureStampCount': futureStampCount,
    if (lastFutureStampMillis != null)
      'lastFutureStampMs': lastFutureStampMillis,
  };

  static int? _optionalInt(Object? value) =>
      value is num ? value.toInt() : null;
}
