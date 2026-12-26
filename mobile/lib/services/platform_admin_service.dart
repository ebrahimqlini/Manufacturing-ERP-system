import 'dart:math';

import '../config/entitlement_config.dart';
import '../data/account_models.dart';
import '../data/account_repository.dart';
import '../data/local_database.dart';
import 'clock.dart';
import 'entitlement_crypto.dart';
import 'secret_store.dart';
import 'subscription_policy.dart';

/// An authenticated platform-administrator session.
///
/// The constructor is private to this library, so factory-owner code and tests
/// outside this file cannot fabricate administrator authority. A session is
/// produced only by [PlatformAdminService.unlock], which requires the
/// administrator passphrase and the signing seed matching the build-pinned
/// issuer public key.
class AdminSession {
  AdminSession._({required this.actor, required this.unlockedAt});

  final String actor;
  final DateTime unlockedAt;
}

class PlatformAdminException implements Exception {
  const PlatformAdminException(this.message, {this.code = 'admin_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

enum AccountFilter { all, active, expired, suspended, pending, expiringSoon }

class PlatformAccountView {
  const PlatformAccountView({
    required this.account,
    required this.period,
    required this.state,
    required this.revision,
    required this.daysRemaining,
  });

  final PlatformAccountRecord account;
  final SubscriptionPeriodRecord? period;
  final SubscriptionState state;
  final int revision;
  final int? daysRemaining;

  bool get allowsProtectedAccess =>
      state == SubscriptionState.active && !account.isSuspended;
}

class PlatformAccountDetails {
  const PlatformAccountDetails({
    required this.view,
    required this.history,
    required this.entitlements,
    required this.audit,
  });

  final PlatformAccountView view;
  final List<SubscriptionPeriodRecord> history;
  final List<PlatformEntitlementRecord> entitlements;
  final List<PlatformAuditEvent> audit;
}

class PlatformDashboardSummary {
  const PlatformDashboardSummary({
    required this.total,
    required this.active,
    required this.expired,
    required this.suspended,
    required this.pending,
    required this.expiringSoon,
  });

  final int total;
  final int active;
  final int expired;
  final int suspended;
  final int pending;
  final int expiringSoon;
}

class PlatformAdminService {
  PlatformAdminService({
    required LocalDatabase database,
    required SecretStore secretStore,
    required EntitlementCrypto crypto,
    required Clock clock,
    required this.trustedIssuerPublicKey,
    this.issuerId = 'platform-admin',
    SubscriptionPolicy? policy,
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
           );

  final AccountRepository _repository;
  final SecretStore _secretStore;
  final EntitlementCrypto _crypto;
  final Clock _clock;
  final SubscriptionPolicy _policy;
  final String trustedIssuerPublicKey;
  final String issuerId;

  bool get isTrustConfigured => trustedIssuerPublicKey.trim().isNotEmpty;

  Future<AdminSession> unlock({
    required String adminUsername,
    required String passphrase,
    required String privateKeyBase64,
  }) async {
    if (!isTrustConfigured) {
      throw const PlatformAdminException(
        'This build has no pinned entitlement issuer key. Platform '
        'administration is unavailable until the build is trust-configured.',
        code: 'issuer_not_configured',
      );
    }
    if (await _repository.hasOwnerAccount()) {
      throw const PlatformAdminException(
        'This device is bound to a factory owner account. Platform '
        'administration must run on a separate administrator device.',
        code: 'device_is_factory',
      );
    }
    final seed = privateKeyBase64.trim();
    if (seed.isEmpty) {
      throw const PlatformAdminException(
        'The administrator signing key is required.',
        code: 'missing_signing_key',
      );
    }
    final derivedPublic = await _crypto.publicKeyForPrivateKey(seed);
    if (derivedPublic != trustedIssuerPublicKey.trim()) {
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: 'unknown',
        action: 'ADMIN_UNLOCK_FAILED',
        success: false,
        failureReason: 'Signing key does not match the pinned issuer key.',
        occurredAt: _nowIso(),
      );
      throw const PlatformAdminException(
        'The signing key does not match this build\'s pinned issuer key.',
        code: 'issuer_mismatch',
      );
    }

    final username = adminUsername.trim();
    final existing = await _repository.readAdminSettings();
    if (existing == null) {
      if (username.isEmpty) {
        throw const PlatformAdminException(
          'Administrator username is required.',
          code: 'missing_username',
        );
      }
      if (await _repository.isAdminUsernameTaken(username)) {
        throw const PlatformAdminException(
          'Username is already in use.',
          code: 'username_taken',
        );
      }
      if (passphrase.length < 8) {
        throw const PlatformAdminException(
          'The administrator passphrase must be at least 8 characters.',
          code: 'weak_passphrase',
        );
      }
      final verifier = await _crypto.createPasswordVerifier(passphrase);
      await _repository.writeAdminSettings(
        adminUsername: username,
        credential: verifier,
        issuerPublicKey: derivedPublic,
        now: _nowIso(),
      );
      await _secretStore.write(SecretKeys.adminSigningSeed, seed);
      await _saveAdminLogin(username: username, passphrase: passphrase);
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: username,
        action: 'ADMIN_PROVISIONED',
        success: true,
        occurredAt: _nowIso(),
      );
      return AdminSession._(actor: username, unlockedAt: _clock.now());
    }

    final effectiveUsername = _storedAdminUsername(existing);
    if (username.toLowerCase() != effectiveUsername.toLowerCase()) {
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: effectiveUsername,
        action: 'ADMIN_UNLOCK_FAILED',
        success: false,
        failureReason: 'Username does not match the stored administrator.',
        occurredAt: _nowIso(),
      );
      throw const PlatformAdminException(
        'Username does not match the stored administrator.',
        code: 'username_mismatch',
      );
    }

    final storedVerifier = CredentialVerifier(
      salt: existing['credential_salt']! as String,
      hash: existing['credential_hash']! as String,
      iterations: existing['credential_iterations']! as int,
    );
    final valid = await _crypto.verifyPassword(passphrase, storedVerifier);
    if (!valid) {
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: effectiveUsername,
        action: 'ADMIN_UNLOCK_FAILED',
        success: false,
        failureReason: 'Incorrect administrator passphrase.',
        occurredAt: _nowIso(),
      );
      throw const PlatformAdminException(
        'Incorrect administrator passphrase.',
        code: 'invalid_passphrase',
      );
    }
    if (existing['issuer_public_key'] != derivedPublic) {
      throw const PlatformAdminException(
        'Stored administrator trust data does not match the signing key.',
        code: 'issuer_mismatch',
      );
    }
    await _secretStore.write(SecretKeys.adminSigningSeed, seed);
    await _saveAdminLogin(username: effectiveUsername, passphrase: passphrase);
    await _repository.recordPlatformAudit(
      accountId: null,
      actor: effectiveUsername,
      action: 'ADMIN_UNLOCKED',
      success: true,
      occurredAt: _nowIso(),
    );
    return AdminSession._(actor: effectiveUsername, unlockedAt: _clock.now());
  }

  /// Replaces the administrator passphrase when it has been forgotten.
  ///
  /// Possession of the build-pinned signing seed and the matching username is
  /// the recovery credential; the old passphrase is never required or stored.
  Future<void> resetAdminPassphrase({
    required String adminUsername,
    required String privateKeyBase64,
    required String newPassphrase,
  }) async {
    if (!isTrustConfigured) {
      throw const PlatformAdminException(
        'This build has no pinned entitlement issuer key. Platform '
        'administration is unavailable until the build is trust-configured.',
        code: 'issuer_not_configured',
      );
    }
    if (await _repository.hasOwnerAccount()) {
      throw const PlatformAdminException(
        'This device is bound to a factory owner account. Platform '
        'administration must run on a separate administrator device.',
        code: 'device_is_factory',
      );
    }
    final seed = privateKeyBase64.trim();
    if (seed.isEmpty) {
      throw const PlatformAdminException(
        'The administrator signing key is required.',
        code: 'missing_signing_key',
      );
    }
    final derivedPublic = await _crypto.publicKeyForPrivateKey(seed);
    if (derivedPublic != trustedIssuerPublicKey.trim()) {
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: 'unknown',
        action: 'ADMIN_PASSPHRASE_RESET_FAILED',
        success: false,
        failureReason: 'Signing key does not match the pinned issuer key.',
        occurredAt: _nowIso(),
      );
      throw const PlatformAdminException(
        'The signing key does not match this build\'s pinned issuer key.',
        code: 'issuer_mismatch',
      );
    }

    final existing = await _repository.readAdminSettings();
    if (existing == null) {
      throw const PlatformAdminException(
        'Platform administration has not been provisioned on this device.',
        code: 'admin_not_provisioned',
      );
    }
    final effectiveUsername = _storedAdminUsername(existing);
    if (adminUsername.trim().toLowerCase() != effectiveUsername.toLowerCase()) {
      await _repository.recordPlatformAudit(
        accountId: null,
        actor: effectiveUsername,
        action: 'ADMIN_PASSPHRASE_RESET_FAILED',
        success: false,
        failureReason: 'Username does not match the stored administrator.',
        occurredAt: _nowIso(),
      );
      throw const PlatformAdminException(
        'Username does not match the stored administrator.',
        code: 'username_mismatch',
      );
    }
    if (existing['issuer_public_key'] != derivedPublic) {
      throw const PlatformAdminException(
        'Stored administrator trust data does not match the signing key.',
        code: 'issuer_mismatch',
      );
    }
    if (newPassphrase.length < 8) {
      throw const PlatformAdminException(
        'The administrator passphrase must be at least 8 characters.',
        code: 'weak_passphrase',
      );
    }
    final verifier = await _crypto.createPasswordVerifier(newPassphrase);
    await _repository.updateAdminPassphrase(
      credential: verifier,
      now: _nowIso(),
    );
    await _secretStore.write(SecretKeys.adminSigningSeed, seed);
    await _saveAdminLogin(
      username: effectiveUsername,
      passphrase: newPassphrase,
    );
    await _repository.recordPlatformAudit(
      accountId: null,
      actor: effectiveUsername,
      action: 'ADMIN_PASSPHRASE_RESET',
      success: true,
      occurredAt: _nowIso(),
    );
  }

  String _storedAdminUsername(Map<String, Object?> settings) {
    final stored = settings['admin_username'] as String?;
    if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    return settings['admin_name']! as String;
  }

  Future<void> _saveAdminLogin({
    required String username,
    required String passphrase,
  }) async {
    await _secretStore.write(SecretKeys.adminUsername, username);
    await _secretStore.write(SecretKeys.adminPassphrase, passphrase);
  }

  /// Whether this device can unlock administration without prompting for the
  /// username or passphrase. The saved signing seed is still verified locally.
  Future<bool> hasSavedAdminLogin() async {
    if (!isTrustConfigured) return false;
    if (await _repository.hasOwnerAccount()) return false;
    final username = await _secretStore.read(SecretKeys.adminUsername);
    final passphrase = await _secretStore.read(SecretKeys.adminPassphrase);
    final seed = await _secretStore.read(SecretKeys.adminSigningSeed);
    return username != null &&
        username.trim().isNotEmpty &&
        passphrase != null &&
        passphrase.isNotEmpty &&
        seed != null &&
        seed.isNotEmpty;
  }

  /// Username remembered on this device, used to authorize a passphrase
  /// change without asking the administrator to type it again.
  Future<String?> savedAdminUsername() =>
      _secretStore.read(SecretKeys.adminUsername);

  /// Unlocks with the credentials already held in platform secure storage.
  /// Returns null when no complete saved login exists.
  Future<AdminSession?> unlockSaved() async {
    if (!await hasSavedAdminLogin()) return null;
    return unlock(
      adminUsername: (await _secretStore.read(SecretKeys.adminUsername))!
          .trim(),
      passphrase: (await _secretStore.read(SecretKeys.adminPassphrase))!,
      privateKeyBase64: (await _secretStore.read(SecretKeys.adminSigningSeed))!,
    );
  }

  Future<PlatformDashboardSummary> dashboard(AdminSession session) async {
    final views = await listAccounts(session);
    return PlatformDashboardSummary(
      total: views.length,
      active: views
          .where((view) => view.state == SubscriptionState.active)
          .length,
      expired: views
          .where((view) => view.state == SubscriptionState.expired)
          .length,
      suspended: views
          .where((view) => view.state == SubscriptionState.suspended)
          .length,
      pending: views
          .where(
            (view) =>
                view.state == SubscriptionState.pendingActivation ||
                view.state == SubscriptionState.pendingStart ||
                view.state == SubscriptionState.noEntitlement,
          )
          .length,
      expiringSoon: views
          .where(
            (view) =>
                view.state == SubscriptionState.active &&
                (view.daysRemaining ?? 999) <= 14,
          )
          .length,
    );
  }

  Future<List<PlatformAccountView>> listAccounts(
    AdminSession session, {
    String query = '',
    AccountFilter filter = AccountFilter.all,
  }) async {
    final accounts = await _repository.platformAccounts();
    final views = <PlatformAccountView>[];
    for (final account in accounts) {
      final view = await _viewFor(account);
      await _recordAutomaticExpiry(view);
      if (!_matchesQuery(view, query)) continue;
      if (!_matchesFilter(view, filter)) continue;
      views.add(view);
    }
    return views;
  }

  Future<PlatformAccountDetails?> accountDetails(
    AdminSession session,
    String accountId,
  ) async {
    final account = await _repository.platformAccountById(accountId);
    if (account == null) return null;
    final view = await _viewFor(account);
    await _recordAutomaticExpiry(view);
    return PlatformAccountDetails(
      view: view,
      history: await _repository.subscriptionHistory(accountId),
      entitlements: await _repository.platformEntitlements(accountId),
      audit: await _repository.platformAudit(accountId),
    );
  }

  Future<PlatformAccountView> createAccount(
    AdminSession session, {
    required String ownerName,
    required String ownerEmail,
    required String factoryName,
    required String initialPassword,
    required DateTime subscriptionStart,
    required DateTime subscriptionEnd,
  }) async {
    final name = ownerName.trim();
    final email = ownerEmail.trim();
    final factory = factoryName.trim();
    if (name.isEmpty) {
      throw const PlatformAdminException('Owner name is required.');
    }
    if (!_isValidEmail(email)) {
      throw const PlatformAdminException('A valid owner email is required.');
    }
    if (factory.isEmpty) {
      throw const PlatformAdminException('Factory name is required.');
    }
    if (initialPassword.length < 8) {
      throw const PlatformAdminException(
        'The initial password must be at least 8 characters.',
      );
    }
    final start = utcDateOnly(subscriptionStart);
    final end = utcDateOnly(subscriptionEnd);
    _validateDates(start, end);
    if (end.isBefore(utcDateOnly(_clock.now()))) {
      throw const PlatformAdminException(
        'The subscription end date cannot be in the past.',
      );
    }
    if (await _repository.platformAccountByEmail(email) != null) {
      throw const PlatformAdminException(
        'An account with this email already exists.',
        code: 'duplicate_email',
      );
    }
    final factoryId = _newId();
    if (await _repository.platformAccountByFactory(factoryId) != null) {
      throw const PlatformAdminException(
        'An account for this factory already exists.',
        code: 'duplicate_factory',
      );
    }
    if (await _repository.platformAccountByFactoryName(factory) != null) {
      throw const PlatformAdminException(
        'A factory with this name already exists.',
        code: 'duplicate_factory',
      );
    }

    final now = _clock.now();
    final verifier = await _crypto.createPasswordVerifier(initialPassword);
    final accountId = _newId();
    final account = PlatformAccountRecord(
      id: accountId,
      factoryId: factoryId,
      ownerName: name,
      ownerEmail: email,
      factoryName: factory,
      activationState: AccountActivationState.pendingActivation,
      suspensionState: AccountSuspensionState.none,
      createdAt: now,
      createdBy: session.actor,
      activatedAt: null,
      suspendedAt: null,
      lastSyncAt: null,
      lastSyncStatus: null,
      lastDeviceRevision: 0,
      credentialSalt: verifier.salt,
      credentialHash: verifier.hash,
      credentialIterations: verifier.iterations,
      updatedAt: now,
    );
    final period = SubscriptionPeriodRecord(
      id: _newId(),
      accountId: accountId,
      sequence: 1,
      startDate: start,
      endDate: end,
      createdAt: now,
      createdBy: session.actor,
      reason: 'Initial subscription',
      entitlementRevision: 1,
    );
    await _repository.createPlatformAccount(account: account, period: period);
    await _repository.recordPlatformAudit(
      accountId: accountId,
      actor: session.actor,
      action: 'ACCOUNT_CREATED',
      success: true,
      details: {
        'factory_id': factoryId,
        'owner_email': email,
        'subscription_start': formatDateOnly(start),
        'subscription_end': formatDateOnly(end),
      },
      occurredAt: _nowIso(),
    );
    return _viewFor(account);
  }






  Future<void> _recordAutomaticExpiry(PlatformAccountView view) async {
    if (view.state != SubscriptionState.expired) return;
    final period = view.period;
    if (period == null) return;
    final audit = await _repository.platformAudit(view.account.id);
    final alreadyRecorded = audit.any(
      (event) =>
          event.action == 'SUBSCRIPTION_AUTO_EXPIRED' &&
          event.details['revision'] == period.entitlementRevision,
    );
    if (alreadyRecorded) return;
    await _repository.recordPlatformAudit(
      accountId: view.account.id,
      actor: 'system',
      action: 'SUBSCRIPTION_AUTO_EXPIRED',
      success: true,
      details: {
        'revision': period.entitlementRevision,
        'subscription_end': formatDateOnly(period.endDate),
        'evaluated_at': _nowIso(),
      },
      occurredAt: _nowIso(),
    );
  }

  Future<PlatformAccountView> _viewFor(PlatformAccountRecord account) async {
    final period = await _repository.latestSubscriptionPeriod(account.id);
    final entitlements = await _repository.platformEntitlements(account.id);
    final revision = entitlements.isEmpty
        ? (period?.entitlementRevision ?? 0)
        : entitlements.first.revision;
    if (period == null) {
      return PlatformAccountView(
        account: account,
        period: null,
        state: SubscriptionState.noEntitlement,
        revision: revision,
        daysRemaining: null,
      );
    }
    final state = _policy.evaluate(
      startDate: period.startDate,
      endDate: period.endDate,
      activated: account.isActivated,
      suspended: account.isSuspended,
      now: _clock.now(),
    );
    return PlatformAccountView(
      account: account,
      period: period,
      state: state,
      revision: revision,
      daysRemaining: _policy.daysRemaining(period.endDate, _clock.now()),
    );
  }


  bool _matchesQuery(PlatformAccountView view, String query) {
    final value = query.trim().toLowerCase();
    if (value.isEmpty) return true;
    return view.account.factoryName.toLowerCase().contains(value) ||
        view.account.ownerName.toLowerCase().contains(value) ||
        view.account.ownerEmail.toLowerCase().contains(value);
  }

  bool _matchesFilter(PlatformAccountView view, AccountFilter filter) {
    switch (filter) {
      case AccountFilter.all:
        return true;
      case AccountFilter.active:
        return view.state == SubscriptionState.active;
      case AccountFilter.expired:
        return view.state == SubscriptionState.expired;
      case AccountFilter.suspended:
        return view.state == SubscriptionState.suspended;
      case AccountFilter.pending:
        return view.state == SubscriptionState.pendingActivation ||
            view.state == SubscriptionState.pendingStart ||
            view.state == SubscriptionState.noEntitlement;
      case AccountFilter.expiringSoon:
        return view.state == SubscriptionState.active &&
            (view.daysRemaining ?? 999) <= 14;
    }
  }

  void _validateDates(DateTime start, DateTime end) {
    if (end.isBefore(start)) {
      throw const PlatformAdminException(
        'The subscription end date must be on or after the start date.',
        code: 'invalid_dates',
      );
    }
  }


  bool _isValidEmail(String value) {
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value);
  }

  String _nowIso() => _clock.now().toUtc().toIso8601String();

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}
