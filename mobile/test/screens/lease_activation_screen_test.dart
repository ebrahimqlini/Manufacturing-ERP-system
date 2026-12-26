import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_models.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/providers/owner_session_provider.dart';
import 'package:paper_factory_mobile/screens/owner/owner_account_creation_screen.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/screens/license/lease_activation_screen.dart';
import 'package:paper_factory_mobile/screens/license/lease_subscription_status_screen.dart';
import 'package:paper_factory_mobile/screens/owner/owner_local_login_screen.dart';
import 'package:paper_factory_mobile/screens/owner/owner_home_screen.dart';
import 'package:paper_factory_mobile/services/lease_activation_controller.dart';
import 'package:paper_factory_mobile/services/lease_activation_service.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/lease_status_service.dart';

import '../services/lease_test_support.dart';

class _NotActivatedReader implements LeaseStatusReader {
  @override
  Future<LeaseSubscriptionStatus> inspect() async =>
      const LeaseSubscriptionStatus(state: LeasePresentationState.notActivated);
}

class _AuthorizedReader implements LeaseStatusReader {
  @override
  Future<LeaseSubscriptionStatus> inspect() async =>
      const LeaseSubscriptionStatus(
        state: LeasePresentationState.active,
        isOfflineValid: true,
      );
}

class _PreviewOwner extends OwnerSessionProvider {
  _PreviewOwner()
      : super(
          OwnerAccountService(
            database: LocalDatabase(),
            secretStore: InMemorySecretStore(),
            crypto: EntitlementCrypto(),
            clock: FixedClock(DateTime.utc(2026, 1, 15, 12)),
          ),
        );

  @override
  OwnerSession? get session => null;

  @override
  Future<bool> hasLocalAccount() async => false;

  @override
  Future<void> restore() async {}
}

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: ChangeNotifierProvider<OwnerSessionProvider>(
      create: (_) => _PreviewOwner(),
      child: child,
    ),
      );

  LeaseActivationResult successResult() => LeaseActivationResult(
        lease: LicenseLeaseModel.fromJson(fixture.payload()),
        inGrace: false,
        effectiveExpiresAt: DateTime.utc(2026, 1, 5),
      );

  String text(String key) => enTranslations[key]!;

  testWidgets('shows the token field before activation', (tester) async {
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _NotActivatedReader(),
    )));

    expect(find.text(text('leaseEnrollmentToken')), findsOneWidget);
    expect(find.text(text('leaseActivationStart')), findsOneWidget);
  });

  testWidgets('success hides the token field and the activation button',
      (tester) async {
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _NotActivatedReader(),
    )));

    await tester.enterText(find.byType(TextField), 'token');
    await tester.tap(find.text(text('leaseActivationStart')));
    await tester.pumpAndSettle();

    expect(find.text(text('leaseActivationSuccessTitle')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text(text('leaseActivationStart')), findsNothing);
    expect(find.text(text('leaseActivationViewStatus')), findsOneWidget);
  });

  testWidgets('view status navigates to the status screen', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _NotActivatedReader(),
    )));

    await tester.enterText(find.byType(TextField), 'token');
    await tester.tap(find.text(text('leaseActivationStart')));
    await tester.pumpAndSettle();
    final viewStatus = find.text(text('leaseActivationViewStatus'));
    await tester.ensureVisible(viewStatus);
    await tester.pumpAndSettle();
    await tester.tap(viewStatus);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(LeaseSubscriptionStatusScreen), findsOneWidget);
  });

  testWidgets('failure keeps the field and allows retry', (tester) async {
    var attempts = 0;
    final controller = LeaseActivationController(
      activate: (_) async {
        attempts++;
        if (attempts == 1) {
          throw const LeaseOperationException(
            LeaseOperationFailure.enrollmentTokenRejected,
          );
        }
        return successResult();
      },
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _NotActivatedReader(),
    )));

    await tester.enterText(find.byType(TextField), 'token');
    await tester.tap(find.text(text('leaseActivationStart')));
    await tester.pumpAndSettle();

    expect(find.text(text('leaseErrorTokenRejected')), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text(text('leaseActivationStart')));
    await tester.pumpAndSettle();
    expect(find.text(text('leaseActivationSuccessTitle')), findsOneWidget);
    expect(attempts, 2);
  });

  testWidgets('duplicate submissions while running are ignored',
      (tester) async {
    final completer = Completer<LeaseActivationResult>();
    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) {
        calls++;
        return completer.future;
      },
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _NotActivatedReader(),
    )));

    await tester.enterText(find.byType(TextField), 'token');
    await tester.tap(find.text(text('leaseActivationStart')));
    await tester.pump();
    await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
    expect(calls, 1);

    completer.complete(successResult());
    await tester.pumpAndSettle();
  });

  testWidgets('an already authorized lease redirects once without the form',
      (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    var redirected = 0;
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
    );
    await tester.pumpWidget(wrap(LeaseActivationScreen(
      controller: controller,
      statusReader: _AuthorizedReader(),
      onActivated: () => redirected++,
    )));
    await tester.pump();
    await tester.pump();

    expect(redirected, 1);
    expect(find.byType(TextField), findsNothing);

    await tester.pump();
    expect(redirected, 1);
  });

  test('destination follows the owner session', () {
    expect(
      activationCompletionDestination(ownerSignedIn: true, hasOwnerAccount: true),
      isA<OwnerHomeScreen>(),
    );
    expect(
      activationCompletionDestination(ownerSignedIn: false, hasOwnerAccount: true),
      isA<OwnerLocalLoginScreen>(),
    );
  });
}
