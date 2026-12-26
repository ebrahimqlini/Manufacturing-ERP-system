import 'package:flutter/foundation.dart';

import '../data/account_models.dart';
import '../services/platform_admin_service.dart';

class AdminProvider extends ChangeNotifier {
  AdminProvider(this._service);

  final PlatformAdminService _service;

  AdminSession? _session;
  List<PlatformAccountView> _accounts = const [];
  PlatformDashboardSummary? _summary;
  PlatformAccountDetails? _details;
  IssuedEntitlementPackage? _lastPackage;
  AccountFilter _filter = AccountFilter.all;
  String _query = '';
  bool _loading = false;
  String? _error;
  String? _errorCode;

  AdminSession? get session => _session;
  bool get isUnlocked => _session != null;
  bool get isTrustConfigured => _service.isTrustConfigured;
  List<PlatformAccountView> get accounts => _accounts;
  PlatformDashboardSummary? get summary => _summary;
  PlatformAccountDetails? get details => _details;
  IssuedEntitlementPackage? get lastPackage => _lastPackage;
  AccountFilter get filter => _filter;
  String get query => _query;
  bool get isLoading => _loading;
  String? get error => _error;
  String? get errorCode => _errorCode;

  Future<bool> unlock({
    required String adminUsername,
    required String passphrase,
    required String privateKeyBase64,
  }) async {
    _loading = true;
    _error = null;
    _errorCode = null;
    notifyListeners();
    try {
      _session = await _service.unlock(
        adminUsername: adminUsername,
        passphrase: passphrase,
        privateKeyBase64: privateKeyBase64,
      );
      await _reloadInternal();
      return true;
    } catch (error) {
      _setError(error);
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Unlocks with the login saved in platform secure storage. No credentials
  /// are requested from the user when a complete saved login exists.
  Future<bool> restoreSavedLogin() async {
    _loading = true;
    _error = null;
    _errorCode = null;
    notifyListeners();
    try {
      final session = await _service.unlockSaved();
      if (session == null) return false;
      _session = session;
      await _reloadInternal();
      return true;
    } catch (error) {
      _setError(error);
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<String?> savedAdminUsername() => _service.savedAdminUsername();

  /// Recovery entry point used when the administrator passphrase is forgotten.
  /// The pinned signing seed proves ownership, so the old passphrase is not
  /// needed and the username is read from the device's saved login.
  Future<bool> resetPassphrase({
    required String privateKeyBase64,
    required String newPassphrase,
  }) async {
    _loading = true;
    _error = null;
    _errorCode = null;
    notifyListeners();
    try {
      final username =
          _session?.actor ?? await _service.savedAdminUsername() ?? '';
      await _service.resetAdminPassphrase(
        adminUsername: username,
        privateKeyBase64: privateKeyBase64,
        newPassphrase: newPassphrase,
      );
      return true;
    } catch (error) {
      _setError(error);
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void _setError(Object error) {
    _error = error.toString();
    _errorCode = error is PlatformAdminException ? error.code : null;
  }

  Future<void> reload() async {
    if (_session == null) return;
    _loading = true;
    notifyListeners();
    try {
      await _reloadInternal();
      _error = null;
    } catch (error) {
      _setError(error);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> _reloadInternal() async {
    final session = _session;
    if (session == null) return;
    _accounts = await _service.listAccounts(
      session,
      query: _query,
      filter: _filter,
    );
    _summary = await _service.dashboard(session);
  }

  Future<void> setFilter(AccountFilter filter) async {
    _filter = filter;
    await reload();
  }

  Future<void> setQuery(String query) async {
    _query = query;
    await reload();
  }

  Future<void> openAccount(String accountId) async {
    final session = _session;
    if (session == null) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _details = await _service.accountDetails(session, accountId);
    } catch (error) {
      _setError(error);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<bool> createAccount({
    required String ownerName,
    required String ownerEmail,
    required String factoryName,
    required String initialPassword,
    required DateTime subscriptionStart,
    required DateTime subscriptionEnd,
  }) async {
    final session = _session;
    if (session == null) return false;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await _service.createAccount(
        session,
        ownerName: ownerName,
        ownerEmail: ownerEmail,
        factoryName: factoryName,
        initialPassword: initialPassword,
        subscriptionStart: subscriptionStart,
        subscriptionEnd: subscriptionEnd,
      );
      await _reloadInternal();
      return true;
    } catch (error) {
      _setError(error);
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }






  void clearLastPackage() {
    _lastPackage = null;
    notifyListeners();
  }
}
