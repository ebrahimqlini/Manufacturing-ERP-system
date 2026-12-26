import '../data/local_database.dart';
import 'local_permissions.dart';

/// The acting principal for a repository call.
///
/// The principal identifier references a row in the existing
/// `local_principals` table on this device's database. A context missing
/// either field is never created and missing context is never permissive.
class ActorContext {
  const ActorContext({required this.principalId});

  final String principalId;

  @override
  String toString() => 'ActorContext($principalId)';
}

/// Thrown by [LocalAuthorizationService.require] and by every guarded
/// repository when the actor context is missing, unknown, inactive, or
/// lacks the required permission.
class LocalAuthorizationException implements Exception {
  const LocalAuthorizationException(
    this.message, {
    this.code = 'authorization_denied',
  });

  final String message;
  final String code;

  /// Localization key for this error, resolved by the UI through `tr`.
  String get messageKey {
    switch (code) {
      case 'authorization_context_missing':
        return 'authorizationContextMissing';
      case 'authorization_unknown_principal':
        return 'authorizationUnknownPrincipal';
      case 'authorization_permission_denied':
        return 'authorizationPermissionDenied';
      case 'authorization_factory_mismatch':
        return 'authorizationFactoryMismatch';
      case 'subscription_locked':
        return 'authorizationSubscriptionLocked';
      default:
        return 'authorizationDenied';
    }
  }

  @override
  String toString() => message;
}

/// Holds the interactive actor of the current device session.
///
/// The owner login/provisioning flow stores the provisioned owner principal
/// here; a local employee or customer sign-in stores that principal instead;
/// logout clears it. Repositories consult this holder so that UI-triggered
/// calls do not need to thread an actor through every widget. Direct
/// repository calls may still pass an explicit actor, which takes
/// precedence.
class LocalActorHolder {
  ActorContext? _actor;

  ActorContext? get current => _actor;

  void update(ActorContext? actor) {
    _actor = actor;
  }

  void clear() {
    _actor = null;
  }
}

/// Enforces permission checks at the local repository/service boundary.
///
/// Resolution order for the acting principal:
/// 1. the explicit per-call actor, when the caller supplied one;
/// 2. the interactive actor from [holder], when one is configured;
/// 3. the optional [fallbackActor] supplied at construction (used by test
///    harnesses only; production wiring never sets it).
///
/// If none resolves, or the resolved principal is unknown or inactive on
/// this device's database, or the principal lacks the required permission
/// and the [LocalPermissions.ownerWildcard], the call is rejected.
///
/// When [subscriptionLocked] is supplied (production wiring), owner and
/// employee calls are additionally rejected while the factory subscription is
/// expired or suspended. Customer public catalog calls use
/// [requireCustomerPublicAccess] and are never subscription-gated. This keeps
/// the lock at the data boundary, so a direct repository or service call cannot
/// bypass a UI-only gate. Tests that construct the service without the callback
/// keep the pre-lock behavior.
class LocalAuthorizationService {
  LocalAuthorizationService(
    this._localDatabase, {
    this.holder,
    this.fallbackActor,
    this.subscriptionLocked,
  });

  final LocalDatabase _localDatabase;
  final LocalActorHolder? holder;
  final ActorContext? Function()? fallbackActor;

  /// Returns true when normal application functionality must be blocked for
  /// every role. Production wiring supplies
  /// `FactorySubscriptionAccess.isLocked`; renewal and restore flows go
  /// through services that do not consult this authorization boundary.
  final Future<bool> Function()? subscriptionLocked;

  Future<void> _rejectIfSubscriptionLocked() async {
    final check = subscriptionLocked;
    if (check == null) return;
    if (await check()) {
      throw const LocalAuthorizationException(
        'Access denied: the factory subscription is expired or suspended.',
        code: 'subscription_locked',
      );
    }
  }

  /// Rejects when the factory subscription is locked. Exposed for protected
  /// services whose operation is not permission-gated but still mutates
  /// accounts or protected data.
  Future<void> requireSubscriptionAccess() => _rejectIfSubscriptionLocked();

  /// Permission codes granted to an active local principal.
  Future<Set<String>> grantedPermissions(String principalId) async {
    final rows = await _localDatabase.database.rawQuery(
      'SELECT g.permission_code AS permission_code '
      'FROM permission_grants g '
      'JOIN local_principals p ON p.id = g.principal_id '
      'WHERE g.principal_id = ? AND p.active = 1',
      [principalId],
    );
    return rows.map((row) => row['permission_code']! as String).toSet();
  }

  /// Verifies that [actor] (when explicitly given), otherwise the held
  /// interactive actor, otherwise the configured fallback, is an active
  /// principal holding [permission] or the owner wildcard.
  ///
  /// Returns the verified [ActorContext] so callers can attribute audits.
  Future<ActorContext> require(String permission, {ActorContext? actor}) {
    return _require(permission, actor: actor, enforceSubscription: true);
  }

  /// Customer public access is deliberately independent of the factory
  /// subscription. A customer has no factory subscription, payment, or
  /// internal-factory relationship, so expiry and suspension must never stop
  /// the published catalog, published prices, or public factory information.
  ///
  /// This still verifies the principal, factory boundary, and
  /// [LocalPermissions.catalogView]; it only skips the subscription lock.
  Future<ActorContext> requireCustomerPublicAccess(
    String permission, {
    ActorContext? actor,
  }) {
    return _require(permission, actor: actor, enforceSubscription: false);
  }

  Future<ActorContext> _require(
    String permission, {
    ActorContext? actor,
    required bool enforceSubscription,
  }) async {
    if (enforceSubscription) {
      await _rejectIfSubscriptionLocked();
    }
    final resolved = actor ?? holder?.current ?? fallbackActor?.call();
    if (resolved == null) {
      throw const LocalAuthorizationException(
        'Permission denied: no actor context is available for this call.',
        code: 'authorization_context_missing',
      );
    }
    final principalRows = await _localDatabase.database.query(
      'local_principals',
      columns: ['active', 'factory_id'],
      where: 'id = ?',
      whereArgs: [resolved.principalId],
      limit: 1,
    );
    if (principalRows.isEmpty || principalRows.single['active'] != 1) {
      throw LocalAuthorizationException(
        'Permission denied: the acting principal is unknown or inactive.',
        code: 'authorization_unknown_principal',
      );
    }
    // Factory boundary: a principal may only act on the factory provisioned
    // on this device. This blocks cross-factory actors even if a grant row
    // were copied between databases.
    final principalFactoryId = principalRows.single['factory_id']! as String;
    final profileRows = await _localDatabase.database.query(
      'factory_profile',
      columns: ['factory_id'],
      limit: 1,
    );
    if (profileRows.isEmpty ||
        profileRows.single['factory_id'] != principalFactoryId) {
      throw LocalAuthorizationException(
        'Permission denied: the acting principal belongs to another factory.',
        code: 'authorization_factory_mismatch',
      );
    }
    final grants = await grantedPermissions(resolved.principalId);
    if (grants.contains(LocalPermissions.ownerWildcard) ||
        grants.contains(permission)) {
      return resolved;
    }
    throw LocalAuthorizationException(
      'Permission denied: "$permission" is required for this operation.',
      code: 'authorization_permission_denied',
    );
  }

  /// Convenience for entrypoints that additionally need a second,
  /// distinct permission (e.g. publishing while editing a product).
  Future<ActorContext> requireAll(
    List<String> permissions, {
    ActorContext? actor,
  }) async {
    if (permissions.isEmpty) {
      await _rejectIfSubscriptionLocked();
      final resolved = actor ?? holder?.current ?? fallbackActor?.call();
      if (resolved == null) {
        throw const LocalAuthorizationException(
          'Permission denied: no actor context is available for this call.',
          code: 'authorization_context_missing',
        );
      }
      return resolved;
    }
    for (final permission in permissions) {
      await require(permission, actor: actor);
    }
    final resolved = actor ?? holder?.current ?? fallbackActor?.call();
    if (resolved == null) {
      throw const LocalAuthorizationException(
        'Permission denied: no actor context is available for this call.',
        code: 'authorization_context_missing',
      );
    }
    return resolved;
  }
}
