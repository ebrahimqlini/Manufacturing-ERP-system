import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/providers/auth_provider.dart';
import 'package:paper_factory_mobile/providers/employee_provider.dart';
import 'package:paper_factory_mobile/screens/employee/employee_home_screen.dart';
import 'package:paper_factory_mobile/screens/employee/order_detail_screen.dart';
import 'package:paper_factory_mobile/services/api_client.dart';
import 'package:paper_factory_mobile/services/auth_service.dart';
import 'package:paper_factory_mobile/services/employee_service.dart';
import 'package:paper_factory_mobile/services/storage_service.dart';
import 'package:paper_factory_mobile/services/token_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _order = <String, dynamic>{
  'id': 1, 'order_number': 'ORD-1', 'status': 'IN_PROGRESS',
  'product_id': 2, 'product': 'Paper cups', 'production_line': 'Cup forming',
  'planned_quantity': '10', 'planned_unit_id': 3, 'unit': 'cartons',
  'planned_quantity_base': '10', 'source_location_id': 4,
  'operations': <dynamic>[], 'materials': <dynamic>[], 'results': <dynamic>[],
  'counters': <dynamic>[], 'material_waste': <dynamic>[],
};
const _user = <String, dynamic>{
  'username': 'operator', 'first_name': 'Operator', 'last_name': '',
  'role': 'EMPLOYEE', 'is_employee': true, 'is_staff': true,
  'permissions': <String>[],
};

Future<({AuthProvider auth, EmployeeService employee})> _services() async {
  SharedPreferences.setMockInitialValues({});
  final storage = await StorageService.init(
    tokenStore: InMemoryTokenStore(initialToken: 'employee-token'),
  );
  final client = ApiClient(storageService: storage, httpClient: MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/auth/me/')) return http.Response(jsonEncode(_user), 200);
    if (path.endsWith('/employee/production/orders/')) return http.Response(jsonEncode([_order]), 200);
    if (path.endsWith('/employee/production/orders/1/')) return http.Response(jsonEncode(_order), 200);
    if (path.endsWith('/employee/materials/')) return http.Response('{"materials":[],"locations":[],"stock":[]}', 200);
    return http.Response('{}', 200);
  }));
  final auth = AuthProvider(AuthService(apiClient: client, storageService: storage));
  await auth.checkAuthStatus();
  return (auth: auth, employee: EmployeeService(client));
}

Widget _localized(Widget child, String language) => MaterialApp(
  locale: Locale(language),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
  home: child,
);

void main() {
  testWidgets('employee order card displays the assigned line in English', (tester) async {
    final services = await _services();
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: services.auth),
      Provider<EmployeeService>.value(value: services.employee),
      ChangeNotifierProvider(create: (_) => EmployeeProvider(services.employee)),
    ], child: _localized(const EmployeeHomeScreen(), 'en')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Production line: Cup forming'), findsOneWidget);
  });

  testWidgets('order details displays the assigned line with Arabic localization', (tester) async {
    final services = await _services();
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<EmployeeService>.value(value: services.employee),
    ], child: _localized(const OrderDetailScreen(orderId: 1), 'ar')));
    await tester.pumpAndSettle();
    expect(find.textContaining('خط الإنتاج: Cup forming'), findsOneWidget);
  });
}
