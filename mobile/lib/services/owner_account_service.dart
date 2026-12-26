import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../config/entitlement_config.dart';
import '../data/account_models.dart';
import '../data/account_repository.dart';
import '../data/local_database.dart';
import 'clock.dart';
import 'entitlement_crypto.dart';
import 'secret_store.dart';
import 'subscription_clock_integrity.dart';
import 'subscription_policy.dart';

class OwnerAccountException implements Exception {
  const OwnerAccountException(this.message, {this.code = 'owner_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// Lifecycle of the locally displayed password-reset code. Only a salted hash
/// is persisted; the four digits themselves are returned to the UI once.
const Duration passwordResetCodeTtl = Duration(minutes: 5);
const int passwordResetMaxAttempts = 5;

class _PasswordResetChallenge {
  const _PasswordResetChallenge({
    required this.email,
    required this.salt,
    required this.codeHash,
    required this.expiresAt,
    required this.attempts,
  });

  final String email;
  final String salt;
  final String codeHash;
  final DateTime expiresAt;
  final int attempts;

  _PasswordResetChallenge copyWith({int? attempts}) => _PasswordResetChallenge(
    email: email,
    salt: salt,
    codeHash: codeHash,
    expiresAt: expiresAt,
    attempts: attempts ?? this.attempts,
  );

  Map<String, dynamic> toJson() => {
    'email': email,
    'salt': salt,
    'codeHash': codeHash,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'attempts': attempts,
  };

  static _PasswordResetChallenge? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = decoded.map((key, value) => MapEntry(key.toString(), value));
      final email = map['email'];
      final salt = map['salt'];
      final codeHash = map['codeHash'];
      final rawExpiry = map['expiresAt'];
      final attempts = map['attempts'];
      if (email is! String ||
          salt is! String ||
          codeHash is! String ||
          rawExpiry is! String ||
          attempts is! int) {
        return null;
      }
      return _PasswordResetChallenge(
        email: email,
        salt: salt,
        codeHash: codeHash,
        expiresAt: DateTime.parse(rawExpiry),
        attempts: attempts,
      );
    } catch (_) {
      return null;
    }
  }
}

class OwnerAccountService {
  OwnerAccountService({
    required LocalDatabase database,
    required SecretStore secretStore,
    required EntitlementCrypto crypto,
    required Clock clock,
    SubscriptionPolicy? policy,
    SubscriptionClockIntegrity? clockIntegrity,
  }) : _repository = AccountRepository(database),
       // ignore: prefer_initializing_formals
       _secretStore = secretStore,
       // ignore: prefer_initializing_formals
       _crypto = crypto,
       // ignore: prefer_initializing_formals
       _clock = clock,
       _policy =
           policy ??
           SubscriptionPolicy(
             offlineGraceDays: EntitlementConfig.offlineGraceDays,
           ),
       _integrity =
           clockIntegrity ??
           SubscriptionClockIntegrity(secretStore: secretStore, clock: clock);

  final AccountRepository _repository;
  final SecretStore _secretStore;
  final EntitlementCrypto _crypto;
  final Clock _clock;
  final SubscriptionPolicy _policy;

  /// Tamper-resistant clock evidence. The device wall clock is plausible, not
  /// trusted; see [SubscriptionClockIntegrity] for the exact policy.
  final SubscriptionClockIntegrity _integrity;

  Future<bool> get isProvisioned => _repository.hasOwnerAccount();

  Future<OwnerAccountRecord?> localAccount() => _repository.ownerAccount();

  Future<List<AppliedEntitlementRecord>> appliedEntitlements() =>
      _repository.appliedEntitlements();


  /// One-time local Owner bootstrap authorized by a verified Lease.
  ///
  /// The Lease/Factory Binding/device checks happen before this call (startup
  /// routing). This method only enforces the local single-account invariant and
  /// establishes the session.
  Future<OwnerSession> bootstrapOwner({
    required String ownerName,
    required String email,
    required String password,
    required int factoryAccountId,
    required String factoryUsername,
    required DateTime subscriptionStart,
    required DateTime subscriptionEnd,
  }) async {
    if (await _repository.hasOwnerAccount()) {
      throw const OwnerAccountException(
        'This device already contains a provisioned factory account.',
        code: 'already_provisioned',
      );
    }
    final normalizedName = ownerName.trim();
    final normalizedEmail = email.trim().toLowerCase();
    if (normalizedName.isEmpty) {
      throw const OwnerAccountException(
        'The owner name is required.',
        code: 'invalid_owner_name',
      );
    }
    if (!normalizedEmail.contains('@') ||
        !normalizedEmail.split('@').last.contains('.')) {
      throw const OwnerAccountException(
        'A valid email address is required.',
        code: 'invalid_email',
      );
    }
    if (password.length < 8) {
      throw const OwnerAccountException(
        'The password must be at least 8 characters long.',
        code: 'weak_password',
      );
    }

    final clockState = await _guardedClock();
    final now = clockState.effectiveNow;
    final state = _policy.evaluate(
      startDate: subscriptionStart,
      endDate: subscriptionEnd,
      activated: true,
      suspended: false,
      now: now,
    );
    if (state == SubscriptionState.expired) {
      throw const OwnerAccountException(
        'The subscription has expired.',
        code: 'subscription_expired',
      );
    }

    final verifier = await _crypto.createPasswordVerifier(password);
    final accountId = _newId();
    final account = OwnerAccountRecord(
      accountId: accountId,
      factoryId: 'factory-$factoryAccountId',
      ownerName: normalizedName,
      ownerEmail: normalizedEmail,
      factoryName: factoryUsername,
      subscriptionStart: subscriptionStart,
      subscriptionEnd: subscriptionEnd,
      entitlementState: EntitlementState.active,
      entitlementRevision: 1,
      lastEntitlementAt: now,
      lastVerifiedAt: now,
      credentialSalt: verifier.salt,
      credentialHash: verifier.hash,
      credentialIterations: verifier.iterations,
      provisionedAt: now,
      updatedAt: now,
    );
    try {
      await _repository.bootstrapOwner(
        account: account,
        principalId: _principalId(accountId),
        appliedAt: now.toUtc().toIso8601String(),
      );
    } on StateError catch (error) {
      throw OwnerAccountException(error.message, code: 'already_provisioned');
    }
    return _createSession(account, state, clockObservation: clockState);
  }

  Future<OwnerSession> loginOffline({
    required String email,
    required String password,
  }) async {
    final account = await _repository.ownerAccount();
    if (account == null) {
      throw const OwnerAccountException(
        'No factory account is provisioned on this device.',
        code: 'not_provisioned',
      );
    }
    final verifier = CredentialVerifier(
      salt: account.credentialSalt,
      hash: account.credentialHash,
      iterations: account.credentialIterations,
    );
    if (account.ownerEmail.toLowerCase() != email.trim().toLowerCase() ||
        !await _crypto.verifyPassword(password, verifier)) {
      await _repository.recordOwnerAudit(
        actorPrincipalId: _principalId(account.accountId),
        action: 'OWNER_LOGIN_FAILED',
        entityId: account.accountId,
        details: const {'reason': 'Invalid local credentials.'},
        occurredAt: _clock.now(),
      );
      throw const OwnerAccountException(
        'Invalid email or password.',
        code: 'invalid_credentials',
      );
    }
    final result = await _guardedStateFor(account);
    await _repository.touchOwnerVerification(account.accountId, _clock.now());
    return _createSession(account, result.state);
  }

  /// Replaces the password that unlocks this device's factory account.
  ///
  /// The current password is always required, the stored PBKDF2 verifier is
  /// regenerated with a fresh salt, and any other session is revoked so only
  /// this device stays signed in. Nothing is sent to a remote server: the
  /// owner's password never leaves the phone.
  Future<void> changePassword({
    required OwnerSession session,
    required String currentPassword,
    required String newPassword,
  }) async {
    _requireOwner(session);
    final account = await _repository.ownerAccount();
    if (account == null || account.accountId != session.accountId) {
      throw const OwnerAccountException(
        'The local factory account no longer matches this session.',
        code: 'session_account_mismatch',
      );
    }
    if (newPassword.length < 8) {
      throw const OwnerAccountException(
        'The new password must be at least 8 characters.',
        code: 'password_too_short',
      );
    }
    final current = CredentialVerifier(
      salt: account.credentialSalt,
      hash: account.credentialHash,
      iterations: account.credentialIterations,
    );
    if (!await _crypto.verifyPassword(currentPassword, current)) {
      await _repository.recordOwnerAudit(
        actorPrincipalId: _principalId(account.accountId),
        action: 'OWNER_PASSWORD_CHANGE_FAILED',
        entityId: account.accountId,
        details: const {'reason': 'Incorrect current password.'},
        occurredAt: _clock.now(),
      );
      throw const OwnerAccountException(
        'The current password is incorrect.',
        code: 'invalid_current_password',
      );
    }
    if (await _crypto.verifyPassword(newPassword, current)) {
      throw const OwnerAccountException(
        'The new password must be different from the current password.',
        code: 'password_unchanged',
      );
    }
    final verifier = await _crypto.createPasswordVerifier(newPassword);
    final now = _clock.now();
    final nowIso = now.toUtc().toIso8601String();
    await _repository.updateOwnerCredential(
      accountId: account.accountId,
      credential: verifier,
      updatedAt: nowIso,
    );
    final token = await _secretStore.read(SecretKeys.ownerSessionToken);
    if (token != null && token.isNotEmpty) {
      final hash = await _tokenHash(token);
      final active = await _repository.sessionByTokenHash(hash);
      if (active != null) {
        await _repository.revokeOtherSessions(
          accountId: account.accountId,
          keepSessionId: active['id']! as String,
          now: nowIso,
        );
      }
    }
    await _repository.recordOwnerAudit(
      actorPrincipalId: _principalId(account.accountId),
      action: 'OWNER_PASSWORD_CHANGED',
      entityId: account.accountId,
      details: const {},
      occurredAt: now,
    );
  }

  /// Issues the local four-digit recovery code.
  ///
  /// This offline build has no mail server, so the code is returned to the
  /// caller to be shown once on this device. Only a salted hash, the expiry
  /// and the attempt count are stored. Requesting another code replaces the
  /// previous challenge.
  Future<String> requestPasswordReset({required String email}) async {
    final account = await _requireLocalAccountForReset(email);
    final code = (1000 + Random.secure().nextInt(9000)).toString();
    final salt = _randomToken();
    final challenge = _PasswordResetChallenge(
      email: account.ownerEmail.toLowerCase(),
      salt: salt,
      codeHash: await _tokenHash('$salt:$code'),
      expiresAt: _clock.now().toUtc().add(passwordResetCodeTtl),
      attempts: 0,
    );
    await _secretStore.write(
      SecretKeys.ownerPasswordReset,
      jsonEncode(challenge.toJson()),
    );
    await _repository.recordOwnerAudit(
      actorPrincipalId: _principalId(account.accountId),
      action: 'OWNER_PASSWORD_RESET_CODE_ISSUED',
      entityId: account.accountId,
      details: const {'channel': 'local_code'},
      occurredAt: _clock.now(),
    );
    return code;
  }

  /// Consumes the four-digit code and installs a new local password.
  ///
  /// The challenge is single-use, expires after [passwordResetCodeTtl], and
  /// allows at most [passwordResetMaxAttempts] failed codes. Other sessions
  /// are revoked; the current one, if any, is kept.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final account = await _requireLocalAccountForReset(email);
    final raw = await _secretStore.read(SecretKeys.ownerPasswordReset);
    if (raw == null) {
      throw const OwnerAccountException(
        'Request a recovery code first.',
        code: 'no_reset_request',
      );
    }
    var challenge = _PasswordResetChallenge.tryParse(raw);
    if (challenge == null ||
        challenge.email != account.ownerEmail.toLowerCase()) {
      await _secretStore.delete(SecretKeys.ownerPasswordReset);
      throw const OwnerAccountException(
        'Request a recovery code first.',
        code: 'no_reset_request',
      );
    }
    if (!_clock.now().toUtc().isBefore(challenge.expiresAt)) {
      await _secretStore.delete(SecretKeys.ownerPasswordReset);
      await _repository.recordOwnerAudit(
        actorPrincipalId: _principalId(account.accountId),
        action: 'OWNER_PASSWORD_RESET_FAILED',
        entityId: account.accountId,
        details: const {'reason': 'code_expired'},
        occurredAt: _clock.now(),
      );
      throw const OwnerAccountException(
        'The recovery code has expired. Request a new one.',
        code: 'code_expired',
      );
    }

    final entered = code.trim();
    final validFormat = entered.length == 4 && int.tryParse(entered) != null;
    final matches =
        validFormat &&
        await _tokenHash('${challenge.salt}:$entered') == challenge.codeHash;
    if (!matches) {
      final attempts = challenge.attempts + 1;
      if (attempts >= passwordResetMaxAttempts) {
        await _secretStore.delete(SecretKeys.ownerPasswordReset);
        await _repository.recordOwnerAudit(
          actorPrincipalId: _principalId(account.accountId),
          action: 'OWNER_PASSWORD_RESET_FAILED',
          entityId: account.accountId,
          details: const {'reason': 'too_many_attempts'},
          occurredAt: _clock.now(),
        );
        throw const OwnerAccountException(
          'Too many incorrect codes. Request a new one.',
          code: 'too_many_attempts',
        );
      }
      challenge = challenge.copyWith(attempts: attempts);
      await _secretStore.write(
        SecretKeys.ownerPasswordReset,
        jsonEncode(challenge.toJson()),
      );
      await _repository.recordOwnerAudit(
        actorPrincipalId: _principalId(account.accountId),
        action: 'OWNER_PASSWORD_RESET_FAILED',
        entityId: account.accountId,
        details: const {'reason': 'invalid_code'},
        occurredAt: _clock.now(),
      );
      throw const OwnerAccountException(
        'The recovery code is incorrect.',
        code: 'invalid_code',
      );
    }

    if (newPassword.length < 8) {
      throw const OwnerAccountException(
        'The new password must be at least 8 characters.',
        code: 'password_too_short',
      );
    }
    final current = CredentialVerifier(
      salt: account.credentialSalt,
      hash: account.credentialHash,
      iterations: account.credentialIterations,
    );
    if (await _crypto.verifyPassword(newPassword, current)) {
      throw const OwnerAccountException(
        'The new password must be different from the current password.',
        code: 'password_unchanged',
      );
    }
    final verifier = await _crypto.createPasswordVerifier(newPassword);
    final now = _clock.now();
    final nowIso = now.toUtc().toIso8601String();
    await _repository.updateOwnerCredential(
      accountId: account.accountId,
      credential: verifier,
      updatedAt: nowIso,
    );
    await _secretStore.delete(SecretKeys.ownerPasswordReset);
    final token = await _secretStore.read(SecretKeys.ownerSessionToken);
    if (token != null && token.isNotEmpty) {
      final active = await _repository.sessionByTokenHash(
        await _tokenHash(token),
      );
      if (active != null) {
        await _repository.revokeOtherSessions(
          accountId: account.accountId,
          keepSessionId: active['id']! as String,
          now: nowIso,
        );
      } else {
        await _repository.revokeAllSessions(account.accountId, nowIso);
      }
    } else {
      await _repository.revokeAllSessions(account.accountId, nowIso);
    }
    await _repository.recordOwnerAudit(
      actorPrincipalId: _principalId(account.accountId),
      action: 'OWNER_PASSWORD_RESET_COMPLETED',
      entityId: account.accountId,
      details: const {'channel': 'local_code'},
      occurredAt: now,
    );
  }

  /// True when [password] unlocks this device's owner account. Used by the
  /// backup screen so an encrypted copy uses the same password as the app.
  Future<bool> verifyAppPassword({required String password}) async {
    final account = await _repository.ownerAccount();
    if (account == null) {
      throw const OwnerAccountException(
        'No factory account is provisioned on this device.',
        code: 'not_provisioned',
      );
    }
    return _crypto.verifyPassword(
      password,
      CredentialVerifier(
        salt: account.credentialSalt,
        hash: account.credentialHash,
        iterations: account.credentialIterations,
      ),
    );
  }

  Future<OwnerAccountRecord> _requireLocalAccountForReset(String email) async {
    final account = await _repository.ownerAccount();
    if (account == null) {
      throw const OwnerAccountException(
        'No factory account is provisioned on this device.',
        code: 'not_provisioned',
      );
    }
    if (email.trim().toLowerCase() != account.ownerEmail.toLowerCase()) {
      await _repository.recordOwnerAudit(
        actorPrincipalId: _principalId(account.accountId),
        action: 'OWNER_PASSWORD_RESET_FAILED',
        entityId: account.accountId,
        details: const {'reason': 'email_mismatch'},
        occurredAt: _clock.now(),
      );
      throw const OwnerAccountException(
        'This email does not match the factory owner account on this device.',
        code: 'email_mismatch',
      );
    }
    return account;
  }

  Future<OwnerSession?> restoreSession() async {
    final token = await _secretStore.read(SecretKeys.ownerSessionToken);
    if (token == null || token.isEmpty) return null;
    final hash = await _tokenHash(token);
    final session = await _repository.sessionByTokenHash(hash);
    if (session == null) {
      await _secretStore.delete(SecretKeys.ownerSessionToken);
      return null;
    }
    final account = await _repository.ownerAccount();
    if (account == null) {
      await _secretStore.delete(SecretKeys.ownerSessionToken);
      return null;
    }
    final result = await _guardedStateFor(account);
    await _repository.touchSession(session['id']! as String, _nowIso());
    await _repository.touchOwnerVerification(account.accountId, _clock.now());
    return _sessionFor(
      account,
      result.state,
      clockObservation: result.observation,
    );
  }

  Future<OwnerSession> refreshStatus(OwnerSession session) async {
    _requireOwner(session);
    final account = await _repository.ownerAccount();
    if (account == null || account.accountId != session.accountId) {
      throw const OwnerAccountException(
        'The local factory account no longer matches this session.',
        code: 'session_account_mismatch',
      );
    }
    final result = await _guardedStateFor(account);
    await _repository.touchOwnerVerification(account.accountId, _clock.now());
    return _sessionFor(
      account,
      result.state,
      clockObservation: result.observation,
    );
  }


  Future<void> logout() async {
    final token = await _secretStore.read(SecretKeys.ownerSessionToken);
    if (token != null && token.isNotEmpty) {
      final hash = await _tokenHash(token);
      final session = await _repository.sessionByTokenHash(hash);
      if (session != null) {
        await _repository.revokeSession(session['id']! as String, _nowIso());
      }
    }
    await _secretStore.delete(SecretKeys.ownerSessionToken);
  }

  Future<OwnerSession> _createSession(
    OwnerAccountRecord account,
    SubscriptionState state, {
    ClockObservation? clockObservation,
  }) async {
    await _repository.revokeAllSessions(account.accountId, _nowIso());
    final token = _randomToken();
    final hash = await _tokenHash(token);
    final sessionId = _newId();
    await _repository.insertSession(
      id: sessionId,
      accountId: account.accountId,
      tokenHash: hash,
      now: _nowIso(),
    );
    await _secretStore.write(SecretKeys.ownerSessionToken, token);
    return _sessionFor(account, state, clockObservation: clockObservation);
  }

  OwnerSession _sessionFor(
    OwnerAccountRecord account,
    SubscriptionState state, {
    ClockObservation? clockObservation,
  }) {
    return OwnerSession(
      accountId: account.accountId,
      factoryId: account.factoryId,
      ownerName: account.ownerName,
      ownerEmail: account.ownerEmail,
      factoryName: account.factoryName,
      subscriptionStart: account.subscriptionStart,
      subscriptionEnd: account.subscriptionEnd,
      entitlementState: account.entitlementState,
      entitlementRevision: account.entitlementRevision,
      state: state,
      lastVerifiedAt: account.lastVerifiedAt,
      role: 'OWNER',
      clockBackwardSuspected: clockObservation?.backwardJumpSuspected ?? false,
      trustedClockFloorAt: clockObservation?.trustedVerifiedAt,
    );
  }

  Future<ClockObservation> _guardedClock({OwnerAccountRecord? account}) async {
    final observation = await _integrity.observe();
    // One audit record per episode: repeated suspected observations inside
    // an still-open episode are counted once, and an honest observation
    // closes the episode so a later manipulation opens a new one.
    if (observation.suspicionEpisodeOpened) {
      await _repository.recordOwnerAudit(
        actorPrincipalId: account == null
            ? null
            : _principalId(account.accountId),
        action: 'SUBSCRIPTION_CLOCK_BACKWARD',
        entityId: account?.accountId ?? '',
        details: {
          'observedWallClock': observation.wallClock.toUtc().toIso8601String(),
          'observedFloorAt': observation.observedFloorAt!
              .toUtc()
              .toIso8601String(),
          'effectiveNow': observation.effectiveNow.toUtc().toIso8601String(),
          'suspicionCount': observation.suspicionCount,
        },
        occurredAt: observation.effectiveNow,
      );
    }
    return observation;
  }

  Future<_GuardedSubscription> _guardedStateFor(
    OwnerAccountRecord account,
  ) async {
    final observation = await _guardedClock(account: account);
    final state = _policy.evaluate(
      startDate: account.subscriptionStart,
      endDate: account.subscriptionEnd,
      activated: true,
      suspended: account.isSuspended,
      now: observation.effectiveNow,
    );
    return _GuardedSubscription(state, observation);
  }

  void _requireOwner(OwnerSession session) {
    if (!session.isOwner) {
      throw const OwnerAccountException(
        'This operation requires the factory-owner role.',
        code: 'not_owner',
      );
    }
  }





  Future<String> _tokenHash(String token) async {
    final hash = await Sha256().hash(utf8.encode(token));
    return base64Encode(hash.bytes);
  }

  String _randomToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  String _principalId(String accountId) => 'principal-owner-$accountId';

  /// The principal identifier provisioned for [accountId] on this device.
  /// Used by the authorization holder when a session becomes interactive.
  String principalIdForAccount(String accountId) => _principalId(accountId);

  String _nowIso() => _clock.now().toUtc().toIso8601String();

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// Subscription state plus the clock-integrity observation it was derived
/// from, so the caller can surface staleness or suspicion alongside it.
class _GuardedSubscription {
  const _GuardedSubscription(this.state, this.observation);

  final SubscriptionState state;
  final ClockObservation observation;
}
