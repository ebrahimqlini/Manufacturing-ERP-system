import 'dart:async';

import 'package:flutter/material.dart';

import '../models/user_model.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';

enum AuthStatus { initial, loading, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  final AuthService _authService;

  /// A saved session may start from the last verified profile when the server
  /// is unreachable. The refresh still runs so an invalid token signs out.
  static const Duration _identityRefreshTimeout = Duration(seconds: 4);

  AuthStatus _status = AuthStatus.initial;
  CurrentUser? _currentUser;
  String? _errorMessage;
  bool _isOfflineSession = false;

  AuthProvider(this._authService) {
    _authService.apiClient.onUnauthorized = _handleUnauthorized;
  }

  AuthStatus get status => _status;
  CurrentUser? get currentUser => _currentUser;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated =>
      _status == AuthStatus.authenticated && _currentUser != null;
  bool get isOfflineSession => isAuthenticated && _isOfflineSession;

  Future<void> _handleUnauthorized() async {
    _status = AuthStatus.unauthenticated;
    _currentUser = null;
    _errorMessage = null;
    _isOfflineSession = false;
    notifyListeners();
    await _authService.clearLocalSession();
  }

  Future<void> checkAuthStatus() async {
    if (!_authService.hasSavedToken()) {
      _currentUser = null;
      _isOfflineSession = false;
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    final cached = _authService.getCachedUser();
    if (cached != null) {
      _currentUser = cached;
      _isOfflineSession = true;
    }
    _status = AuthStatus.loading;
    notifyListeners();

    try {
      _currentUser = await _authService.getCurrentUser().timeout(
        _identityRefreshTimeout,
      );
      _isOfflineSession = false;
      _status = AuthStatus.authenticated;
      _errorMessage = null;
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        _currentUser = null;
        _isOfflineSession = false;
        _status = AuthStatus.unauthenticated;
        _errorMessage = e.message;
      } else if (cached != null) {
        _currentUser = cached;
        _isOfflineSession = true;
        _status = AuthStatus.authenticated;
        _errorMessage = null;
      } else {
        _currentUser = null;
        _isOfflineSession = false;
        _status = AuthStatus.unauthenticated;
        _errorMessage = e.message;
      }
    } on TimeoutException {
      if (cached != null) {
        _currentUser = cached;
        _isOfflineSession = true;
        _status = AuthStatus.authenticated;
        _errorMessage = null;
      } else {
        _currentUser = null;
        _isOfflineSession = false;
        _status = AuthStatus.unauthenticated;
        _errorMessage = 'انتهت مهلة التحقق من جلسة الدخول.';
      }
    } catch (e) {
      if (cached != null) {
        _currentUser = cached;
        _isOfflineSession = true;
        _status = AuthStatus.authenticated;
        _errorMessage = null;
      } else {
        _currentUser = null;
        _isOfflineSession = false;
        _status = AuthStatus.unauthenticated;
        _errorMessage = 'حدث خطأ أثناء فحص جلسة الدخول: $e';
      }
    }
    notifyListeners();
  }

  Future<bool> login(String username, String password) async {
    _status = AuthStatus.loading;
    _errorMessage = null;
    _isOfflineSession = false;
    notifyListeners();

    try {
      _currentUser = await _authService.login(username, password);
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _status = AuthStatus.unauthenticated;
      _currentUser = null;
      _errorMessage = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _status = AuthStatus.unauthenticated;
      _currentUser = null;
      _errorMessage = 'فشل الاتصال بالخادم: $e';
      notifyListeners();
      return false;
    }
  }

  /// Register a customer account and establish the session on success.
  Future<bool> register(Map<String, dynamic> fields) async {
    _status = AuthStatus.loading;
    _errorMessage = null;
    _isOfflineSession = false;
    notifyListeners();

    try {
      _currentUser = await _authService.register(fields);
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _status = AuthStatus.unauthenticated;
      _currentUser = null;
      _errorMessage = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _status = AuthStatus.unauthenticated;
      _currentUser = null;
      _errorMessage = 'فشل الاتصال بالخادم: $e';
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    _status = AuthStatus.loading;
    notifyListeners();

    await _authService.logout();
    _currentUser = null;
    _isOfflineSession = false;
    _status = AuthStatus.unauthenticated;
    _errorMessage = null;
    notifyListeners();
  }
}
