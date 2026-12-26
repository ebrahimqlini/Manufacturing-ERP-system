import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import 'token_store.dart';

class StorageService {
  static const String _languageKey = 'app_language';
  static const String _baseUrlKey = 'api_base_url';
  static const String _cachedUserKey = 'cached_user_profile';
  static const String _themeModeKey = 'app_theme_mode';

  final SharedPreferences _prefs;
  final TokenStore _tokenStore;

  String? _cachedToken;

  StorageService(this._prefs, this._tokenStore);

  static Future<StorageService> init({TokenStore? tokenStore}) async {
    final prefs = await SharedPreferences.getInstance();
    final store = tokenStore ?? SecureTokenStore();
    final service = StorageService(prefs, store);
    service._cachedToken = await store.read();
    return service;
  }

  // Token Management. The token is cached in memory for synchronous request
  // headers and persisted only through the platform secure store.
  Future<void> saveToken(String token) async {
    _cachedToken = token;
    await _tokenStore.write(token);
  }

  String? getToken() => _cachedToken;

  Future<void> clearToken() async {
    _cachedToken = null;
    await _tokenStore.delete();
  }

  // Last verified user profile. Cached only after an authenticated profile
  // fetch so an offline launch can start with a known role and permissions.
  Future<void> saveCachedUser(Map<String, dynamic> profile) async {
    await _prefs.setString(_cachedUserKey, jsonEncode(profile));
  }

  Map<String, dynamic>? getCachedUser() {
    final raw = _prefs.getString(_cachedUserKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearCachedUser() async {
    await _prefs.remove(_cachedUserKey);
  }

  // Language Preference
  Future<void> saveLanguage(String code) async {
    await _prefs.setString(_languageKey, code);
  }

  String getLanguage() {
    return _prefs.getString(_languageKey) ?? 'ar';
  }

  // Base URL Configuration
  Future<void> saveBaseUrl(String url) async {
    await _prefs.setString(_baseUrlKey, url.trim());
  }

  String getBaseUrl() {
    return _prefs.getString(_baseUrlKey) ?? ApiConfig.defaultBaseUrl;
  }

  // Theme Preference (light / dark / system)
  Future<void> saveThemeMode(String mode) async {
    await _prefs.setString(_themeModeKey, mode);
  }

  String? getThemeMode() {
    return _prefs.getString(_themeModeKey);
  }
}
