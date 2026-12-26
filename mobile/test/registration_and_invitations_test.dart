import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/models/invitation_models.dart';
import 'package:paper_factory_mobile/models/user_model.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/providers/locale_provider.dart';
import 'package:paper_factory_mobile/screens/register_screen.dart';
import 'package:paper_factory_mobile/screens/owner/owner_invitations_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/owner_service.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// UTF-8-safe mock response (Arabic fixtures would break via Latin-1).
http.Response _utf8Response(Map<String, dynamic> bodyMap, int statusCode) {
  final encoded = utf8.encode(jsonEncode(bodyMap));
  return http.Response.bytes(
    encoded,
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

/// UTF-8-safe mock response carrying a JSON array body.
http.Response _utf8ListResponse(List<dynamic> items, int statusCode) {
  final encoded = utf8.encode(jsonEncode(items));
  return http.Response.bytes(
    encoded,
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  group('Customer registration service tests', () {
    late StorageService storageService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storageService = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
    });

    test(
      'registration sends the exact customer contract and establishes session',
      () async {
        Map<String, dynamic>? sentBody;
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/register/')) {
            expect(request.method, 'POST');
            sentBody = jsonDecode(request.body) as Map<String, dynamic>;
            return _utf8Response({'token': 'reg-token-customer'}, 201);
          } else if (request.url.path.endsWith('/auth/me/')) {
            expect(
              request.headers['Authorization'],
              'Token reg-token-customer',
            );
            return _utf8Response({
              'username': 'new-customer',
              'first_name': '',
              'last_name': '',
              'email': '',
              'is_superuser': false,
              'is_staff': false,
              'is_owner': false,
              'is_employee': false,
              'is_customer': true,
              'role': 'CUSTOMER',
              'customer_id': 12,
              'customer_code': 'CUST-TEST',
              'customer_name_ar': 'مقهى الورق',
              'permissions': [],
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

        final user = await authService.register({
          'username': ' new-customer ',
          'password': 'Abc12345!x',
          'customer_name_ar': ' مقهى الورق ',
          'phone': '0500000000',
          'whatsapp': '0500000001',
          'email': ' customer@example.com ',
          'delivery_locations': [
            {
              'name': 'Main café',
              'governorate': 'Cairo',
              'district': 'Downtown',
              'street_building': '12 Main Street',
              'delivery_phone': '0500000002',
              'notes': 'Side entrance',
              'id': 42,
            },
          ],
          'invitation_code': 'must-not-be-sent',
          'role': 'employee',
          'custom_pricing': true,
        });

        expect(sentBody, isNotNull);
        expect(sentBody!.keys.toSet(), {
          'username',
          'password',
          'customer_name_ar',
          'phone',
          'whatsapp',
          'email',
          'delivery_locations',
        });
        expect(sentBody!['username'], 'new-customer');
        expect(sentBody!['customer_name_ar'], 'مقهى الورق');
        expect(sentBody!['phone'], '0500000000');
        expect(sentBody!['whatsapp'], '0500000001');
        expect(sentBody!['email'], 'customer@example.com');
        expect(sentBody!['delivery_locations'], [
          {
            'name': 'Main café',
            'governorate': 'Cairo',
            'district': 'Downtown',
            'street_building': '12 Main Street',
            'delivery_phone': '0500000002',
            'notes': 'Side entrance',
          },
        ]);
        expect(user.role, UserRole.customer);
        expect(storageService.getToken(), 'reg-token-customer');
      },
    );

    test(
      'optional fields are omitted and zero locations are rejected locally',
      () async {
        Map<String, dynamic>? sentBody;
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/register/')) {
            sentBody = jsonDecode(request.body) as Map<String, dynamic>;
            return _utf8Response({'token': 'unused'}, 201);
          }
          if (request.url.path.endsWith('/auth/me/')) {
            return _utf8Response({
              'username': 'someone',
              'role': 'CUSTOMER',
              'is_customer': true,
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

        await expectLater(
          authService.register({
            'username': 'someone',
            'password': 'Abc12345!x',
            'customer_name_ar': 'مقهى',
            'phone': '0500000000',
            'delivery_locations': [],
          }),
          throwsA(
            isA<ApiException>().having(
              (error) => error.statusCode,
              'status',
              400,
            ),
          ),
        );
        expect(sentBody, isNull);
        await authService.register({
          'username': 'someone',
          'password': 'Abc12345!x',
          'customer_name_ar': 'مقهى',
          'phone': '0500000000',
          'whatsapp': '0500000000',
          'email': '',
          'delivery_locations': [
            {
              'name': 'Main',
              'governorate': 'Cairo',
              'street_building': '1 Main Street',
              'district': '',
              'delivery_phone': '',
              'notes': ' ',
            },
          ],
        });
        expect(sentBody!.keys.toSet(), {
          'username',
          'password',
          'customer_name_ar',
          'phone',
          'delivery_locations',
        });
        expect(sentBody!['delivery_locations'], [
          {
            'name': 'Main',
            'governorate': 'Cairo',
            'street_building': '1 Main Street',
          },
        ]);
      },
    );

    test(
      'unauthenticated registration failure does not clear an existing token',
      () async {
        await storageService.saveToken('existing-session');
        final mockClient = MockClient((request) async {
          expect(request.headers.containsKey('Authorization'), isFalse);
          return _utf8Response({'detail': 'Registration rejected.'}, 401);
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
          authService.register({
            'username': 'someone',
            'password': 'Abc12345!x',
            'customer_name_ar': 'مقهى',
            'phone': '0500000000',
            'delivery_locations': [
              {
                'name': 'Main',
                'governorate': 'Cairo',
                'street_building': '1 Main Street',
              },
            ],
          }),
          throwsA(
            isA<ApiException>().having(
              (error) => error.statusCode,
              'status',
              401,
            ),
          ),
        );
        expect(storageService.getToken(), 'existing-session');
      },
    );
  });

  group('Owner invitation management services', () {
    late StorageService storageService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storageService = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
    });

    test(
      'createInvitation posts the role and returns the raw code once',
      () async {
        Map<String, dynamic>? sentBody;
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/owner/invitations/') &&
              request.method == 'POST') {
            sentBody = jsonDecode(request.body) as Map<String, dynamic>;
            return _utf8Response({
              'id': 77,
              'role': 'customer',
              'status': 'ACTIVE',
              'created_by': 'owner-user',
              'created_at': '2026-10-28T10:00:00Z',
              'expires_at': '2026-10-29T10:00:00Z',
              'revoked_at': null,
              'redeemed_at': null,
              'redeemed_by': null,
              'code': 'Q2W3E4-R5T6Y7',
            }, 201);
          }
          return http.Response('Not Found', 404);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final ownerService = OwnerService(apiClient);

        final invitationCode = await ownerService.createInvitation(
          role: 'customer',
        );

        expect(sentBody!['role'], 'customer');
        expect(invitationCode.code, 'Q2W3E4-R5T6Y7');
        expect(invitationCode.invitation.id, 77);
        expect(invitationCode.invitation.role, 'customer');
        expect(invitationCode.invitation.status, 'ACTIVE');
      },
    );

    test(
      'createInvitation with missing code in response is treated as failure',
      () async {
        final mockClient = MockClient((request) async {
          return _utf8Response({
            'id': 78,
            'role': 'customer',
            'status': 'ACTIVE',
            'created_by': 'owner',
            'created_at': '2026-10-28T10:00:00Z',
            'expires_at': '2026-10-29T10:00:00Z',
            'revoked_at': null,
            'redeemed_at': null,
            'redeemed_by': null,
          }, 201);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final ownerService = OwnerService(apiClient);

        await expectLater(
          ownerService.createInvitation(role: 'customer'),
          throwsA(isA<ApiException>()),
        );
      },
    );

    test(
      'getInvitations parses metadata without raw codes and canBeRevoked',
      () async {
        final mockClient = MockClient((request) async {
          expect(request.method, 'GET');
          return _utf8ListResponse([
            {
              'id': 1,
              'role': 'employee',
              'status': 'ACTIVE',
              'created_by': 'owner-user',
              'created_at': '2026-10-28T10:00:00Z',
              'expires_at': '2026-10-29T10:00:00Z',
              'revoked_at': null,
              'redeemed_at': null,
              'redeemed_by': null,
            },
            {
              'id': 2,
              'role': 'customer',
              'status': 'REVOKED',
              'created_by': 'owner-user',
              'created_at': '2026-10-27T10:00:00Z',
              'expires_at': '2026-10-28T10:00:00Z',
              'revoked_at': '2026-10-27T11:00:00Z',
              'redeemed_at': null,
              'redeemed_by': null,
            },
            {
              'id': 1,
              'role': 'employee',
              'status': 'REDEEMED',
              'created_by': 'owner-user',
              'created_at': '2026-10-26T10:00:00Z',
              'expires_at': '2026-10-27T10:00:00Z',
              'revoked_at': null,
              'redeemed_at': '2026-10-26T12:00:00Z',
              'redeemed_by': 'worker-1',
            },
          ], 200);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final ownerService = OwnerService(apiClient);

        final invitations = await ownerService.getInvitations();

        expect(invitations.length, 3);
        expect(invitations.first.status, 'ACTIVE');
        expect(invitations.first.canBeRevoked, isTrue);
        expect(invitations[1].canBeRevoked, isFalse);
        expect(invitations[2].redeemedBy, 'worker-1');
        expect(invitations[2].status, 'REDEEMED');
      },
    );

    test(
      'revokeInvitation posts to the revoke endpoint and returns REVOKED',
      () async {
        Map<String, dynamic> sentBodyJson = {};
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/owner/invitations/9/revoke/') &&
              request.method == 'POST') {
            sentBodyJson = jsonDecode(
              request.body.isEmpty ? '{}' : request.body,
            ) as Map<String, dynamic>;
            return _utf8Response({
              'id': 9,
              'role': 'employee',
              'status': 'REVOKED',
              'created_by': 'owner-user',
              'created_at': '2026-10-28T10:00:00Z',
              'expires_at': '2026-10-29T10:00:00Z',
              'revoked_at': '2026-10-28T10:05:00Z',
              'redeemed_at': null,
              'redeemed_by': null,
            }, 200);
          }
          return http.Response('Not Found', 404);
        });

        final apiClient = ApiClient(
          storageService: storageService,
          httpClient: mockClient,
        );
        final ownerService = OwnerService(apiClient);

        final revoked = await ownerService.revokeInvitation(9);

        expect(sentBodyJson, isEmpty); // revoke accepts an empty body
        expect(revoked.status, 'REVOKED');
        expect(revoked.revokedAt, '2026-10-28T10:05:00Z');
      },
    );

    test('OwnerInvitationItem.fromJson tolerates null timestamps', () {
      final item = OwnerInvitationItem.fromJson({
        'id': 5,
        'role': 'employee',
        'status': 'ACTIVE',
        'created_by': 'owner',
        'created_at': '2026-10-28T10:00:00Z',
        'expires_at': '2026-10-29T10:00:00Z',
      });
      expect(item.revokedAt, isNull);
      expect(item.redeemedAt, isNull);
      expect(item.canBeRevoked, isTrue);
    });
  });

  group('RegisterScreen widget tests', () {
    Future<void> pumpArabic(
      WidgetTester tester, {
      required http.Client mockClient,
    }) async {
      SharedPreferences.setMockInitialValues({'app_language': 'ar'});
      final storageService = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: mockClient,
      );
      final authService = AuthService(
        apiClient: apiClient,
        storageService: storageService,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storageService),
            ChangeNotifierProvider<LocaleProvider>(
              create: (_) => LocaleProvider(storageService),
            ),
            ChangeNotifierProvider<AuthProvider>(
              create: (_) => AuthProvider(authService),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const RegisterScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('customer form always retains at least one delivery address', (
      WidgetTester tester,
    ) async {
      final mockClient = MockClient(
        (request) async => http.Response('Not Found', 404),
      );
      await pumpArabic(tester, mockClient: mockClient);

      expect(find.text('اسم العميل بالعربية'), findsOneWidget);
      expect(find.text('رمز الدعوة'), findsNothing);
      expect(find.text('موظف تشغيلي'), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);

      await tester.ensureVisible(find.text('إضافة عنوان'));
      await tester.tap(find.text('إضافة عنوان'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      await tester.ensureVisible(find.byIcon(Icons.delete_outline).last);
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });

    testWidgets(
      'empty form shows localized required validation without API calls',
      (WidgetTester tester) async {
        var registerCalled = false;
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/register/')) {
            registerCalled = true;
          }
          return http.Response('Not Found', 404);
        });
        await pumpArabic(tester, mockClient: mockClient);

        await tester.ensureVisible(find.byType(ElevatedButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ElevatedButton));
        await tester.pumpAndSettle();

        expect(find.text('يرجى إدخال اسم المستخدم'), findsOneWidget);
        expect(
          find.text('يرجى إدخال اسم المقهى أو النشاط التجاري'),
          findsOneWidget,
        );
        expect(find.text('يرجى إدخال رقم الهاتف'), findsOneWidget);
        expect(find.text('هذا الحقل مطلوب'), findsNWidgets(3));
        expect(registerCalled, isFalse);
      },
    );
  });

  group('OwnerInvitationsScreen widget tests', () {
    Future<void> pumpArabic(
      WidgetTester tester, {
      required http.Client mockClient,
    }) async {
      SharedPreferences.setMockInitialValues({'app_language': 'ar'});
      final storageService = await StorageService.init(
        tokenStore: InMemoryTokenStore(),
      );
      final apiClient = ApiClient(
        storageService: storageService,
        httpClient: mockClient,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storageService),
            ChangeNotifierProvider<LocaleProvider>(
              create: (_) => LocaleProvider(storageService),
            ),
            Provider<OwnerService>(create: (_) => OwnerService(apiClient)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const OwnerInvitationsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders loading then invitation rows without raw codes', (
      WidgetTester tester,
    ) async {
      final mockClient = MockClient((request) async {
        expect(request.method, 'GET');
        return _utf8ListResponse([
          {
            'id': 1,
            'role': 'customer',
            'status': 'ACTIVE',
            'created_by': 'owner-user',
            'created_at': '2026-10-28T10:00:00Z',
            'expires_at': '2026-10-29T10:00:00Z',
            'revoked_at': null,
            'redeemed_at': null,
            'redeemed_by': null,
          },
        ], 200);
      });

      await pumpArabic(tester, mockClient: mockClient);

      expect(find.text('دعوة عميل'), findsOneWidget);
      expect(find.text('صالحة'), findsOneWidget);
      // A revoked action is available for active invitations only.
      expect(find.byIcon(Icons.block), findsOneWidget);
    });

    testWidgets('empty listing shows the subtitle hint, not rows', (
      WidgetTester tester,
    ) async {
      final mockClient = MockClient(
        (request) async => _utf8ListResponse([], 200),
      );
      await pumpArabic(tester, mockClient: mockClient);

      expect(
        find.text('إنشاء ومراجعة وسحب رموز الدعوة للحسابات الجديدة'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.block), findsNothing);
    });

    testWidgets('server failure shows the error state with refresh action', (
      WidgetTester tester,
    ) async {
      final mockClient = MockClient((request) async {
        return _utf8Response({
          'error': {'status': 500, 'detail': 'خطأ داخلي.'},
        }, 500);
      });

      await pumpArabic(tester, mockClient: mockClient);

      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.text('تحديث'), findsOneWidget);
    });
  });
}
