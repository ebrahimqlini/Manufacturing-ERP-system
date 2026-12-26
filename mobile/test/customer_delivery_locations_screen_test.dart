import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/customer/customer_delivery_locations_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/customer_service.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _utf8Response(Map<String, dynamic> bodyMap, int statusCode) {
  final encoded = utf8.encode(jsonEncode(bodyMap));
  return http.Response.bytes(
    encoded,
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  Future<void> pumpTransition(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('customer can edit an existing delivery address', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storageService = await StorageService.init(
      tokenStore: InMemoryTokenStore(initialToken: 'test-customer-token'),
    );

    Map<String, dynamic>? patchedBody;
    final storedLocation = <String, dynamic>{
      'id': 7,
      'name': 'Cairo branch',
      'governorate': 'Cairo',
      'district': 'Nasr City',
      'street_building': 'Street 9',
      'delivery_phone': '01012345678',
      'notes': 'Gate 2',
      'active': true,
    };
    final mockClient = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/customer/delivery-locations/')) {
        return _utf8Response({
          'results': [storedLocation],
        }, 200);
      }
      if (request.method == 'PATCH' &&
          request.url.path.contains('/customer/delivery-locations/7/')) {
        patchedBody = jsonDecode(request.body) as Map<String, dynamic>;
        // The API persists the edit, so the following refresh reads it back.
        storedLocation.addAll(patchedBody!);
        return _utf8Response(storedLocation, 200);
      }
      return http.Response('Not Found', 404);
    });

    final apiClient = ApiClient(
      storageService: storageService,
      httpClient: mockClient,
    );
    final customerService = CustomerService(apiClient);

    await tester.pumpWidget(
      Provider<CustomerService>.value(
        value: customerService,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const CustomerDeliveryLocationsScreen(),
        ),
      ),
    );
    await pumpTransition(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await pumpTransition(tester);

    expect(find.text('Cairo branch'), findsOneWidget);
    expect(find.text('Street 9'), findsOneWidget);

    // The card exposes an explicit edit action next to the toggle.
    await tester.tap(find.byTooltip('Edit address'));
    await pumpTransition(tester);
    // A stray pencil tap must not open the form until the owner says Yes.
    expect(find.text('Do you want to edit?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await pumpTransition(tester);
    expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);

    // Existing values are pre-filled for a partial edit.
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Street/Building and landmark'),
          )
          .controller!
          .text,
      'Street 9',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Delivery phone'),
          )
          .controller!
          .text,
      '01012345678',
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Street/Building and landmark'),
      'Street 12',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Delivery phone'),
      '01099999888',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await pumpTransition(tester);

    expect(patchedBody, isNotNull);
    final body = patchedBody!;
    expect(body['street_building'], 'Street 12');
    expect(body['delivery_phone'], '01099999888');
    expect(find.text('Street 12'), findsOneWidget);
  });

  testWidgets('answering No to the edit question leaves the address intact', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storageService = await StorageService.init(
      tokenStore: InMemoryTokenStore(initialToken: 'test-customer-token'),
    );
    var patchCount = 0;
    final mockClient = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/customer/delivery-locations/')) {
        return _utf8Response({
          'results': [
            {
              'id': 7,
              'name': 'Cairo branch',
              'governorate': 'Cairo',
              'district': 'Nasr City',
              'street_building': 'Street 9',
              'delivery_phone': '01012345678',
              'notes': '',
              'active': true,
            },
          ],
        }, 200);
      }
      if (request.method == 'PATCH') patchCount++;
      return http.Response('Not Found', 404);
    });
    final apiClient = ApiClient(
      storageService: storageService,
      httpClient: mockClient,
    );

    await tester.pumpWidget(
      Provider<CustomerService>.value(
        value: CustomerService(apiClient),
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const CustomerDeliveryLocationsScreen(),
        ),
      ),
    );
    await pumpTransition(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await pumpTransition(tester);

    await tester.tap(find.byTooltip('Edit address'));
    await pumpTransition(tester);
    expect(find.text('Do you want to edit?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'No'));
    await pumpTransition(tester);

    expect(find.text('Do you want to edit?'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
    expect(find.text('Street 9'), findsOneWidget);
    expect(patchCount, 0);
  });
}
