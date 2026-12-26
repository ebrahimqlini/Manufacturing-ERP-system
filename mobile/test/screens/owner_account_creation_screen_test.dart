import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/screens/owner/owner_account_creation_screen.dart';
import 'package:paper_factory_mobile/services/lease_status_service.dart';

class _Reader implements LeaseStatusReader {
  _Reader(this.status);

  final LeaseSubscriptionStatus status;

  @override
  Future<LeaseSubscriptionStatus> inspect() async => status;
}

void main() {
  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      );

  String text(String key) => enTranslations[key]!;

  LeaseSubscriptionStatus authorized() => const LeaseSubscriptionStatus(
        state: LeasePresentationState.active,
        factoryUsername: 'factory-one',
        factoryAccountId: 7,
        subscriptionStartsOn: '2026-12-01',
        subscriptionEndsOn: '2026-12-31',
        isOfflineValid: true,
      );

  Future<void> pumpScreen(WidgetTester tester, LeaseStatusReader reader) async {
    await tester.pumpWidget(
      wrap(OwnerAccountCreationScreen(statusReader: reader)),
    );
    await tester.pump();
  }

  testWidgets('authorized Lease shows the Owner creation form',
      (tester) async {
    await pumpScreen(tester, _Reader(authorized()));

    expect(find.text(text('ownerCreateAccountTitle')), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(4));
    expect(find.text(text('ownerBootstrapRequiresLease')), findsNothing);
  });

  testWidgets('unauthorized Lease denies bootstrap', (tester) async {
    await pumpScreen(
      tester,
      _Reader(
        const LeaseSubscriptionStatus(state: LeasePresentationState.invalidLease),
      ),
    );

    expect(find.text(text('ownerBootstrapRequiresLease')), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets('revoked or expired Lease denies bootstrap', (tester) async {
    for (final state in [
      LeasePresentationState.expired,
      LeasePresentationState.notActivated,
    ]) {
      await pumpScreen(
        tester,
        _Reader(LeaseSubscriptionStatus(state: state)),
      );
      expect(
        find.text(text('ownerBootstrapRequiresLease')),
        findsOneWidget,
        reason: state.name,
      );
      expect(find.byType(TextFormField), findsNothing, reason: state.name);
    }
  });

  testWidgets('password confirmation mismatch is rejected', (tester) async {
    await pumpScreen(tester, _Reader(authorized()));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Owner Name');
    await tester.enterText(fields.at(1), 'owner@example.com');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'password124');

    final button = find.text(text('ownerCreateAccountButton'));
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();

    expect(find.text(text('ownerPasswordMismatch')), findsOneWidget);
  });

  testWidgets('password visibility toggles are independent',
      (tester) async {
    await pumpScreen(tester, _Reader(authorized()));
    List<EditableText> fields() => tester
        .widgetList<EditableText>(find.byType(EditableText))
        .toList();

    expect(fields()[2].obscureText, isTrue);
    expect(fields()[3].obscureText, isTrue);

    await tester.tap(find.byIcon(Icons.visibility_outlined).first);
    await tester.pump();

    expect(fields()[2].obscureText, isFalse);
    expect(fields()[3].obscureText, isTrue);
  });
}
