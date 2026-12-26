import '../models/user_model.dart';
import 'api_client.dart';
import 'storage_service.dart';

class AuthService {
  final ApiClient apiClient;
  final StorageService storageService;

  AuthService({required this.apiClient, required this.storageService});

  Future<CurrentUser> login(String username, String password) async {
    // 1. Obtain Token
    final tokenRes = await apiClient.post(
      '/auth/token/',
      body: {'username': username.trim(), 'password': password},
      authenticated: false,
    );

    if (tokenRes is! Map || !tokenRes.containsKey('token')) {
      throw ApiException(
        statusCode: 500,
        message: 'استجابة غير صالحة من خادم المصادقة.',
      );
    }

    final String token = tokenRes['token'].toString();
    await storageService.saveToken(token);

    // 2. Fetch authenticated profile and role via /auth/me/. If identity or
    // role discovery fails, do not leave a token that the app cannot use.
    try {
      return await getCurrentUser();
    } catch (_) {
      await storageService.clearToken();
      rethrow;
    }
  }

  /// Register a customer account and establish its authenticated session.
  ///
  /// The server contract is deliberately allow-listed here so registration
  /// can never send invitation, role, or pricing fields.
  Future<CurrentUser> register(Map<String, dynamic> fields) async {
    final phone = (fields['phone'] as String? ?? '').trim();
    final whatsapp = _nonEmptyString(fields['whatsapp']);
    final payload = <String, dynamic>{
      'username': (fields['username'] as String? ?? '').trim(),
      'password': fields['password'],
      'customer_name_ar': (fields['customer_name_ar'] as String? ?? '').trim(),
      'phone': phone,
      'delivery_locations': _registrationDeliveryLocations(
        fields['delivery_locations'],
      ),
      if (whatsapp != null && whatsapp != phone) 'whatsapp': whatsapp,
      if (_nonEmptyString(fields['email']) != null)
        'email': _nonEmptyString(fields['email']),
    };
    if ((payload['delivery_locations'] as List).isEmpty) {
      throw ApiException(
        statusCode: 400,
        message: 'At least one delivery location is required.',
      );
    }

    // 1. Obtain the token via the registration endpoint.
    final tokenRes = await apiClient.post(
      '/auth/register/',
      body: payload,
      authenticated: false,
    );

    if (tokenRes is! Map || !tokenRes.containsKey('token')) {
      throw ApiException(
        statusCode: 500,
        message: 'استجابة غير صالحة من خادم المصادقة.',
      );
    }

    final String token = tokenRes['token'].toString();
    await storageService.saveToken(token);

    // 2. Load the profile and role via /auth/me/. If identity discovery
    // fails, do not leave a token that the app cannot use.
    try {
      return await getCurrentUser();
    } catch (_) {
      await storageService.clearToken();
      rethrow;
    }
  }

  List<Map<String, dynamic>> _registrationDeliveryLocations(dynamic value) {
    if (value is! List) return const [];
    return value.whereType<Map>().map((location) {
      final result = <String, dynamic>{
        'name': (location['name'] as String? ?? '').trim(),
        'governorate': (location['governorate'] as String? ?? '').trim(),
        'street_building': (location['street_building'] as String? ?? '')
            .trim(),
      };
      for (final key in ['district', 'delivery_phone', 'notes']) {
        final optionalValue = _nonEmptyString(location[key]);
        if (optionalValue != null) result[key] = optionalValue;
      }
      return result;
    }).toList();
  }

  String? _nonEmptyString(dynamic value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  Future<CurrentUser> getCurrentUser() async {
    try {
      final res = await apiClient.get('/auth/me/');
      if (res is! Map<String, dynamic>) {
        throw ApiException(
          statusCode: 500,
          message: 'فشل استرجاع بيانات المستخدم.',
        );
      }
      final user = CurrentUser.fromJson(res);
      await storageService.saveCachedUser(user.toJson());
      return user;
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await storageService.clearToken();
        await storageService.clearCachedUser();
      }
      rethrow;
    }
  }

  /// The last profile verified against the server. Used only when a saved
  /// session token exists and the server cannot be reached.
  CurrentUser? getCachedUser() {
    final profile = storageService.getCachedUser();
    if (profile == null) return null;
    try {
      return CurrentUser.fromJson(profile);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLocalSession() async {
    await storageService.clearToken();
    await storageService.clearCachedUser();
  }

  Future<void> logout() async {
    try {
      await apiClient.post('/auth/logout/');
    } catch (_) {
      // Ignore network errors on logout
    } finally {
      await clearLocalSession();
    }
  }

  bool hasSavedToken() {
    final token = storageService.getToken();
    return token != null && token.isNotEmpty;
  }
}
