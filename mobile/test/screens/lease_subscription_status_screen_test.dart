import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/ar.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/screens/license/lease_subscription_status_screen.dart';
import 'package:paper_factory_mobile/services/lease_activation_controller.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/lease_status_service.dart';

class _FakeReader implements LeaseStatusReader {
  _FakeReader(this.status);

  final LeaseSubscriptionStatus status;
  int calls = 0;

  @override
  Future<LeaseSubscriptionStatus> inspect() async {
    calls++;
    return status;
  }
}

void main() {
  Widget wrap(Widget child, {Locale locale = const Locale('en')}) {
    return MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );
  }

  String text(String key) => enTranslations[key]!;
  String arabic(String key) => arTranslations[key]!;

  /// Pumps without pumpAndSettle: the screen runs a 1-second countdown timer.
  Future<void> show(
    WidgetTester tester,
    Widget widget, {
    Locale locale = const Locale('en'),
  }) async {
    // Tall viewport so the lazy ListView builds every section.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(widget, locale: locale));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> disposeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  LeaseSubscriptionStatus activeStatus({
    DateTime? graceEndsAt,
    DateTime? evaluatedAt,
  }) {
    final base = evaluatedAt ?? DateTime.utc(2025, 12, 31);
    return LeaseSubscriptionStatus(
      state: LeasePresentationState.active,
      factoryUsername: 'factory-one',
      subscriptionStartsOn: '2025-12-01',
      subscriptionEndsOn: '2026-01-01',
      graceEndsAt: graceEndsAt ?? DateTime.utc(2026, 1, 5),
      leaseExpiresAt: DateTime.utc(2026, 1, 5),
      effectiveExpiresAt: DateTime.utc(2026, 1, 5),
      offlineLimitAt: DateTime.utc(2026, 1, 15),
      lastValidatedAt: DateTime.utc(2026, 1, 1),
      evaluatedAt: base,
      subscriptionEndsAt: DateTime.utc(2026, 1, 2),
      remainingSubscription: const Duration(days: 2),
      remainingEffective: const Duration(days: 5),
      remainingOffline: const Duration(days: 14),
      remainingGrace: const Duration(days: 5),
      isOfflineValid: true,
    );
  }

  testWidgets('active status shows the four verified sections', (tester) async {
    await show(tester, LeaseSubscriptionStatusScreen(statusReader: _FakeReader(activeStatus())));

    expect(find.text(text('leaseStatusActive')), findsOneWidget);
    expect(find.text(text('leaseStatusOfflineValid')), findsOneWidget);
    expect(find.text('factory-one'), findsOneWidget);
    expect(find.text(text('leaseSectionSubscription')), findsOneWidget);
    expect(find.text(text('leaseSectionGrace')), findsOneWidget);
    expect(find.text(text('leaseSectionOffline')), findsOneWidget);
    expect(find.text(text('leaseSectionEffective')), findsOneWidget);
    expect(find.text(text('leaseSubscriptionStart')), findsOneWidget);
    expect(find.text(text('leaseSubscriptionEnd')), findsOneWidget);
    expect(find.text(text('leaseStatusEffectiveExpiry')), findsOneWidget);
    // No raw UTC timestamps in the UI.
    expect(find.textContaining('UTC'), findsNothing);

    await disposeScreen(tester);
  });

  testWidgets('grace status shows grace remaining', (tester) async {
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(LeaseSubscriptionStatus(
        state: LeasePresentationState.grace,
        factoryUsername: 'factory-one',
        graceEndsAt: DateTime.utc(2026, 1, 5),
        effectiveExpiresAt: DateTime.utc(2026, 1, 5),
        evaluatedAt: DateTime.utc(2026, 1, 3),
        remainingEffective: const Duration(days: 2),
        remainingGrace: const Duration(days: 2),
        remainingOffline: const Duration(days: 12),
        isOfflineValid: true,
        needsRevalidation: true,
      )),
    ));

    expect(find.text(text('leaseStatusGrace')), findsWidgets);
    expect(find.text(text('leaseStatusGraceRemaining')), findsOneWidget);
    expect(find.text(text('leaseStatusRevalidationNote')), findsOneWidget);

    await disposeScreen(tester);
  });

  testWidgets('revalidation-required status is presented separately',
      (tester) async {
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(LeaseSubscriptionStatus(
        state: LeasePresentationState.revalidationRequired,
        evaluatedAt: DateTime.utc(2026, 1, 13),
        effectiveExpiresAt: DateTime.utc(2026, 1, 15),
        offlineLimitAt: DateTime.utc(2026, 1, 15),
        remainingEffective: const Duration(days: 2),
        remainingOffline: const Duration(days: 2),
        remainingGrace: const Duration(days: 19),
        isOfflineValid: true,
        needsRevalidation: true,
      )),
    ));

    expect(find.text(text('leaseStatusRevalidationRequired')), findsOneWidget);
    expect(find.text(text('leaseStatusRevalidationNote')), findsOneWidget);

    await disposeScreen(tester);
  });

  testWidgets('expired status does not display unverified data',
      (tester) async {
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(const LeaseSubscriptionStatus(
        state: LeasePresentationState.expired,
        needsRevalidation: true,
      )),
    ));

    expect(find.text(text('leaseStatusExpired')), findsOneWidget);
    expect(find.text(text('leaseStatusFactory')), findsNothing);
    expect(find.text(text('leaseSectionSubscription')), findsNothing);

    await disposeScreen(tester);
  });

  testWidgets('clock and storage errors are distinct', (tester) async {
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(const LeaseSubscriptionStatus(
        state: LeasePresentationState.clockError,
      )),
    ));
    expect(find.text(text('leaseStatusClockError')), findsOneWidget);

    await disposeScreen(tester);
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(const LeaseSubscriptionStatus(
        state: LeasePresentationState.storageError,
      )),
    ));
    expect(find.text(text('leaseStatusStorageError')), findsOneWidget);

    await disposeScreen(tester);
  });

  testWidgets('not-activated status offers activation', (tester) async {
    var opened = 0;
    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: _FakeReader(
        const LeaseSubscriptionStatus(state: LeasePresentationState.notActivated),
      ),
      onGoToActivation: () => opened++,
    ));

    await tester.tap(find.text(text('leaseStatusGoToActivation')));
    expect(opened, 1);

    await disposeScreen(tester);
  });

  testWidgets('refresh re-reads the status', (tester) async {
    final reader = _FakeReader(activeStatus());
    await show(tester, LeaseSubscriptionStatusScreen(statusReader: reader));
    expect(reader.calls, 1);

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reader.calls, 2);

    await disposeScreen(tester);
  });

  testWidgets('revalidation failure is shown safely and reloads status',
      (tester) async {
    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) async => throw UnimplementedError(),
      revalidate: (_) async {
        calls++;
        throw const LeaseOperationException(
          LeaseOperationFailure.networkUnavailable,
        );
      },
    );
    final reader = _FakeReader(LeaseSubscriptionStatus(
      state: LeasePresentationState.revalidationRequired,
      evaluatedAt: DateTime.utc(2026, 1, 13),
      effectiveExpiresAt: DateTime.utc(2026, 1, 15),
      remainingEffective: const Duration(days: 2),
      isOfflineValid: true,
      needsRevalidation: true,
    ));

    await show(tester, LeaseSubscriptionStatusScreen(
      statusReader: reader,
      activationController: controller,
    ));

    await tester.tap(find.text(text('leaseStatusRevalidate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    expect(calls, 1);
    expect(find.text(text('leaseErrorNetwork')), findsOneWidget);
    expect(reader.calls, 2);

    // Let the SnackBar timer finish before disposal.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
    await disposeScreen(tester);
  });

  testWidgets('Arabic renders right-to-left with Arabic labels',
      (tester) async {
    await show(
      tester,
      LeaseSubscriptionStatusScreen(statusReader: _FakeReader(activeStatus())),
      locale: const Locale('ar'),
    );

    final finder = find.text(arabic('leaseSectionSubscription'));
    expect(finder, findsOneWidget);
    expect(
      Directionality.of(tester.element(finder)),
      TextDirection.rtl,
    );

    await disposeScreen(tester);
  });

  testWidgets('countdowns tick from the trusted instant without network',
      (tester) async {
    final evaluatedAt = DateTime.utc(2026, 1, 4, 23, 0, 0);
    await show(
      tester,
      LeaseSubscriptionStatusScreen(
        statusReader: _FakeReader(activeStatus(
          evaluatedAt: evaluatedAt,
          graceEndsAt: evaluatedAt.add(const Duration(hours: 2)),
        )),
      ),
    );

    expect(find.text('02:00:00'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('01:59:58'), findsOneWidget);

    await disposeScreen(tester);
  });

  testWidgets('AppBar back leaves to the ERP destination once',
      (tester) async {
    var left = 0;
    await show(
      tester,
      LeaseSubscriptionStatusScreen(
        statusReader: _FakeReader(activeStatus()),
        onLeave: () => left++,
      ),
    );

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    expect(left, 1);

    await disposeScreen(tester);
  });

  testWidgets('Android back uses the same leave callback', (tester) async {
    var left = 0;
    await show(
      tester,
      LeaseSubscriptionStatusScreen(
        statusReader: _FakeReader(activeStatus()),
        onLeave: () => left++,
      ),
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(left, 1);

    await disposeScreen(tester);
  });
}
