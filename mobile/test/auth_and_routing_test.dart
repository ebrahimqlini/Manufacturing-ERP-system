import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/models/user_model.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Build a mock [http.Response] that correctly encodes [body] as UTF-8.
/// Using [http.Response] directly with a plain Dart string encodes via Latin-1,
/// which fails on any non-ASCII characters (e.g. Arabic text in JSON fixtures).
http.Response _utf8Response(Map<String, dynamic> bodyMap, int statusCode) {
  final encoded = utf8.encode(jsonEncode(bodyMap));
  return http.Response.bytes(
    encoded,
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  group('Authentication and Role Routing Tests', () {
    late StorageService storageService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storageService = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
    });

    test(
      'Login success exchanges credentials for token and fetches current user',
      () async {
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/token/')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (body['username'] == 'valid_user' &&
                body['password'] == 'valid_pass') {
              return http.Response(
                jsonEncode({'token': 'mock-token-xyz-123'}),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'non_field_errors': [
                  'Unable to log in with provided credentials.',
                ],
              }),
              400,
            );
          } else if (request.url.path.endsWith('/auth/me/')) {
            expect(
              request.headers['Authorization'],
              'Token mock-token-xyz-123',
            );
            return _utf8Response({
              'username': 'valid_user',
              'first_name': 'محمد',
              'last_name': 'علي',
              'email': 'user@factory.local',
              'is_superuser': false,
              'is_staff': true,
              'is_owner': false,
              'is_employee': true,
              'is_customer': false,
              'role': 'EMPLOYEE',
              'customer_id': null,
              'permissions': ['manufacturing.record_counter_reading'],
            }, 200);
          }
          return http.Response('Not Found', 404);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final authService = AuthService(
          apiClient: apiClient,
          storageService: storageService,
        );

        final user = await authService.login('valid_user', 'valid_pass');

        expect(user.username, 'valid_user');
        expect(user.role, UserRole.employee);
        expect(storageService.getToken(), 'mock-token-xyz-123');
        expect(authService.hasSavedToken(), isTrue);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('auth_token'), isNull);
      },
    );

    test(
      'Login failure throws ApiException with backend error message',
      () async {
        final mockClient = MockClient((request) async {
          return _utf8Response({
            'error': {
              'status': 400,
              'detail': {
                'non_field_errors': ['بيانات الدخول غير صحيحة.'],
              },
            },
          }, 400);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final authService = AuthService(
          apiClient: apiClient,
          storageService: storageService,
        );

        expect(
          () async => await authService.login('wrong_user', 'wrong_pass'),
          throwsA(isA<ApiException>()),
        );
        expect(storageService.getToken(), isNull);
      },
    );

    test('Login clears token when profile discovery fails', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/token/')) {
          return http.Response(jsonEncode({'token': 'orphan-token'}), 200);
        }
        return _utf8Response({
          'error': {'status': 401, 'detail': 'Invalid token.'},
        }, 401);
      });

      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: mockClient,
      );
      final authService = AuthService(
        apiClient: apiClient,
        storageService: storageService,
      );

      await expectLater(
        authService.login('valid_user', 'valid_pass'),
        throwsA(isA<ApiException>()),
      );
      expect(storageService.getToken(), isNull);
      expect(authService.hasSavedToken(), isFalse);
    });

    test(
      'authenticated protected 401 clears token and propagates the failure',
      () async {
        await storageService.saveToken('expired-token');
        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: MockClient((request) async {
            expect(request.headers['Authorization'], 'Token expired-token');
            return _utf8Response({'detail': 'Invalid token.'}, 401);
          }),
        );

        await expectLater(
          apiClient.get('/customer/profile/'),
          throwsA(
            isA<ApiException>().having(
              (error) => error.statusCode,
              'status',
              401,
            ),
          ),
        );
        expect(storageService.getToken(), isNull);
      },
    );

    test('unauthenticated 401 does not clear a saved token', () async {
      await storageService.saveToken('unrelated-token');
      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: MockClient((request) async {
          expect(request.headers.containsKey('Authorization'), isFalse);
          return _utf8Response({'detail': 'Registration rejected.'}, 401);
        }),
      );

      await expectLater(
        apiClient.post('/auth/register/', authenticated: false),
        throwsA(
          isA<ApiException>().having(
            (error) => error.statusCode,
            'status',
            401,
          ),
        ),
      );
      expect(storageService.getToken(), 'unrelated-token');
    });

    test(
      'protected 401 also clears the in-memory authenticated user',
      () async {
        var protectedRequest = false;
        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/auth/token/')) {
              return http.Response(jsonEncode({'token': 'live-token'}), 200);
            }
            if (request.url.path.endsWith('/auth/me/')) {
              return _utf8Response({
                'username': 'valid_user',
                'role': 'EMPLOYEE',
                'is_staff': true,
                'is_employee': true,
              }, 200);
            }
            protectedRequest = true;
            return _utf8Response({'detail': 'Invalid token.'}, 401);
          }),
        );
        final authProvider = AuthProvider(
          AuthService(apiClient: apiClient, storageService: storageService),
        );

        expect(await authProvider.login('valid_user', 'valid_pass'), isTrue);
        expect(authProvider.isAuthenticated, isTrue);
        await expectLater(
          apiClient.get('/employee/orders/'),
          throwsA(isA<ApiException>()),
        );

        expect(protectedRequest, isTrue);
        expect(authProvider.isAuthenticated, isFalse);
        expect(authProvider.currentUser, isNull);
      },
    );

    test('Logout clears local token', () async {
      await storageService.saveToken('token-to-be-deleted');
      expect(storageService.getToken(), 'token-to-be-deleted');

      final mockClient = MockClient((request) async {
        return http.Response('', 204);
      });

      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: mockClient,
      );
      final authService = AuthService(
        apiClient: apiClient,
        storageService: storageService,
      );

      await authService.logout();
      expect(storageService.getToken(), isNull);
      expect(authService.hasSavedToken(), isFalse);
      expect(storageService.getCachedUser(), isNull);
    });

    test('offline startup reuses the last verified profile when the server is unreachable', () async {
      await storageService.saveToken('saved-token');
      await storageService.saveCachedUser({
        'username': 'offline_owner',
        'first_name': 'أحمد',
        'last_name': 'حسن',
        'email': 'owner@factory.local',
        'is_superuser': false,
        'is_staff': true,
        'is_owner': true,
        'is_employee': false,
        'is_customer': false,
        'role': 'OWNER',
        'permissions': ['inventory.view', 'reports.view_profit'],
      });

      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: MockClient((request) async {
          throw http.ClientException('offline', request.url);
        }),
      );
      final authProvider = AuthProvider(
        AuthService(apiClient: apiClient, storageService: storageService),
      );

      await authProvider.checkAuthStatus();

      expect(authProvider.isAuthenticated, isTrue);
      expect(authProvider.isOfflineSession, isTrue);
      expect(authProvider.currentUser?.role, UserRole.owner);
      expect(authProvider.currentUser?.displayName, 'أحمد حسن');
      expect(
        authProvider.currentUser?.permissions,
        containsAll(['inventory.view', 'reports.view_profit']),
      );
      expect(storageService.getToken(), 'saved-token');
    });

    test(
      'a reachable server ends offline mode and refreshes the cache',
      () async {
        await storageService.saveToken('saved-token');
        await storageService.saveCachedUser({
          'username': 'owner',
          'role': 'OWNER',
          'is_owner': true,
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: MockClient((request) async {
            expect(request.url.path.endsWith('/auth/me/'), isTrue);
            return _utf8Response({
              'username': 'owner',
              'role': 'OWNER',
              'is_owner': true,
              'permissions': ['financial.view'],
            }, 200);
          }),
        );
        final authProvider = AuthProvider(
          AuthService(apiClient: apiClient, storageService: storageService),
        );

        await authProvider.checkAuthStatus();

        expect(authProvider.isAuthenticated, isTrue);
        expect(authProvider.isOfflineSession, isFalse);
        expect(authProvider.currentUser?.permissions, ['financial.view']);
        expect(storageService.getCachedUser()?['permissions'], [
          'financial.view',
        ]);
      },
    );

    test(
      'an invalid saved session signs out and clears the cached profile',
      () async {
        await storageService.saveToken('expired-token');
        await storageService.saveCachedUser({
          'username': 'stale_owner',
          'role': 'OWNER',
          'is_owner': true,
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: MockClient((request) async {
            return _utf8Response({'detail': 'Invalid token.'}, 401);
          }),
        );
        final authProvider = AuthProvider(
          AuthService(apiClient: apiClient, storageService: storageService),
        );

        await authProvider.checkAuthStatus();

        expect(authProvider.isAuthenticated, isFalse);
        expect(authProvider.isOfflineSession, isFalse);
        expect(authProvider.currentUser, isNull);
        expect(storageService.getToken(), isNull);
        expect(storageService.getCachedUser(), isNull);
      },
    );

    test('cached profile serialization round-trips all identity fields', () {
      const user = CurrentUser(
        username: 'cashier',
        firstName: 'Sara',
        lastName: 'Ali',
        email: 'sara@factory.local',
        isSuperuser: false,
        isStaff: true,
        isOwner: false,
        isEmployee: true,
        isCustomer: false,
        role: UserRole.employee,
        permissions: ['manufacturing.record_progress'],
      );

      final restored = CurrentUser.fromJson(user.toJson());

      expect(restored.username, user.username);
      expect(restored.displayName, 'Sara Ali');
      expect(restored.role, UserRole.employee);
      expect(restored.permissions, ['manufacturing.record_progress']);
    });
  });
}
