import 'package:flutter/foundation.dart';

import '../data/account_models.dart';
import '../services/local_authorization.dart';
import '../services/owner_account_service.dart';

class OwnerSessionProvider extends ChangeNotifier {
  OwnerSessionProvider(this._service, {this.actorHolder});

  final OwnerAccountService _service;

  /// Updates the repository-authorization holder whenever the session
  /// changes; absent when the provider is used without app-level wiring.
  final LocalActorHolder? actorHolder;

  OwnerSession? _session;
  bool _loading = false;
  String? _error;

  OwnerSession? get session => _session;
  bool get isLoading => _loading;
  String? get error => _error;
  bool get isAuthenticated => _session != null;
  bool get canUseProtectedFeatures =>
      _session?.canUseProtectedFeatures ?? false;
  bool get isProvisioned => _session != null;

  OwnerAccountService get service => _service;

  void _syncActorHolder() {
    final session = _session;
    if (actorHolder == null) return;
    actorHolder!.update(
      session == null
          ? null
          : ActorContext(
              principalId: _service.principalIdForAccount(session.accountId),
            ),
    );
  }

  Future<void> restore() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _session = await _service.restoreSession();
      _syncActorHolder();
    } catch (error) {
      _error = error.toString();
      _session = null;
      _syncActorHolder();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Whether this installation already has a local Owner account.
  Future<bool> hasLocalAccount() async {
    try {
      return await _service.isProvisioned;
    } catch (_) {
      return false;
    }
  }

  /// One-time Owner bootstrap after a verified Lease and Factory Binding.
  Future<bool> bootstrapOwner({
    required String ownerName,
    required String email,
    required String password,
    required int factoryAccountId,
    required String factoryUsername,
    required DateTime subscriptionStart,
    required DateTime subscriptionEnd,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _session = await _service.bootstrapOwner(
        ownerName: ownerName,
        email: email,
        password: password,
        factoryAccountId: factoryAccountId,
        factoryUsername: factoryUsername,
        subscriptionStart: subscriptionStart,
        subscriptionEnd: subscriptionEnd,
      );
      _syncActorHolder();
      return true;
    } catch (error) {
      _error = error.toString();
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<bool> loginOffline({
    required String email,
    required String password,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _session = await _service.loginOffline(email: email, password: password);
      _syncActorHolder();
      return true;
    } catch (error) {
      _error = error.toString();
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }


  Future<void> refreshStatus() async {
    final current = _session;
    if (current == null) return;
    try {
      _session = await _service.refreshStatus(current);
      _error = null;
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    }
  }

  /// Throws [OwnerAccountException] with a stable `code` so the screen can
  /// show a localized message for the exact failure.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final current = _session;
    if (current == null) {
      throw const OwnerAccountException(
        'Sign in before changing the password.',
        code: 'not_signed_in',
      );
    }
    await _service.changePassword(
      session: current,
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
  }

  /// Issues the locally displayed recovery code. Throws
  /// [OwnerAccountException] with a stable `code` for localized errors.
  Future<String> requestPasswordReset({required String email}) =>
      _service.requestPasswordReset(email: email);

  /// Resets the local password with a recovery code and signs the owner in
  /// with the new password. Throws [OwnerAccountException] on failure.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await _service.resetPassword(
      email: email,
      code: code,
      newPassword: newPassword,
    );
    final signedIn = await loginOffline(email: email, password: newPassword);
    if (!signedIn) {
      throw const OwnerAccountException(
        'The password was reset. Sign in with the new password.',
        code: 'reset_signin_failed',
      );
    }
  }

  /// Local owner-account password check. Backup encryption now uses the
  /// dedicated backup password managed by `BackupKeyService`, not this value.
  Future<bool> verifyAppPassword(String password) =>
      _service.verifyAppPassword(password: password);

  Future<void> logout() async {
    _loading = true;
    notifyListeners();
    try {
      await _service.logout();
    } finally {
      _session = null;
      _error = null;
      _loading = false;
      _syncActorHolder();
      notifyListeners();
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }
}
