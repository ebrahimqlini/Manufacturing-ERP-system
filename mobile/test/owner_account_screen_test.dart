import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/app_dark_theme.dart';
import 'package:paper_factory_mobile/config/app_theme.dart';
import 'package:paper_factory_mobile/data/account_models.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/providers/owner_session_provider.dart';
import 'package:paper_factory_mobile/screens/owner/owner_account_screen.dart';
import 'package:paper_factory_mobile/screens/owner/owner_subscription_screen.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/subscription_policy.dart';
import 'package:paper_factory_mobile/widgets/subscription_status_card.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

OwnerSession _previewSession() => OwnerSession(
  accountId: 'account-1',
  factoryId: 'factory-1',
  ownerName: 'Owner One',
  ownerEmail: 'owner@factory.example',
  factoryName: 'Alpha Paper Factory',
  subscriptionStart: DateTime.utc(2026, 1, 15),
  subscriptionEnd: DateTime.utc(2026, 2, 14),
  entitlementState: EntitlementState.active,
  entitlementRevision: 1,
  state: SubscriptionState.active,
  lastVerifiedAt: DateTime.utc(2026, 1, 15, 12),
  role: 'OWNER',
);

/// The real credential change is covered by `account_subscription_test.dart`.
/// This provider keeps the widget test focused on the UI flow and on the
/// localized error messages without doing database I/O in the fake-async zone.
class _PreviewOwnerProvider extends OwnerSessionProvider {
  _PreviewOwnerProvider(this._previewSession)
    : super(
        OwnerAccountService(
          database: LocalDatabase(),
          secretStore: InMemorySecretStore(),
          crypto: EntitlementCrypto(),
          clock: FixedClock(DateTime.utc(2026, 1, 15, 12)),
        ),
      );

  final OwnerSession _previewSession;
  String? receivedCurrent;
  String? receivedNew;

  @override
  OwnerSession? get session => _previewSession;

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    receivedCurrent = currentPassword;
    receivedNew = newPassword;
    if (currentPassword != 'owner-password-123') {
      throw const OwnerAccountException(
        'The current password is incorrect.',
        code: 'invalid_current_password',
      );
    }
  }
}

double _contrastRatio(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  final lighter = a > b ? a : b;
  final darker = a > b ? b : a;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets('the account screen shows owner data and changes the password', (
    tester,
  ) async {
    final provider = _PreviewOwnerProvider(_previewSession());

    await tester.pumpWidget(
      ChangeNotifierProvider<OwnerSessionProvider>.value(
        value: provider,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const OwnerAccountScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Factory owner account'), findsOneWidget);
    expect(find.text('Owner One'), findsAtLeastNWidgets(1));
    expect(find.text('owner@factory.example'), findsAtLeastNWidgets(1));
    expect(find.text('Alpha Paper Factory'), findsAtLeastNWidgets(1));
    expect(find.text('2026-02-14'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
    await tester.pumpAndSettle();
    expect(find.text('Current password'), findsOneWidget);
    expect(find.text('New password'), findsOneWidget);
    expect(find.text('Confirm new password'), findsOneWidget);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'wrong-password');
    await tester.enterText(fields.at(1), 'new-owner-password-456');
    await tester.enterText(fields.at(2), 'new-owner-password-456');
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pumpAndSettle();

    expect(find.text('The current password is incorrect.'), findsOneWidget);
    expect(provider.receivedNew, 'new-owner-password-456');

    await tester.enterText(fields.at(0), 'owner-password-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Password changed. Use the new password the next time you sign in.',
      ),
      findsOneWidget,
    );
    expect(provider.receivedCurrent, 'owner-password-123');
  });

  Finder selectable(String value) => find.byWidgetPredicate(
    (widget) => widget is SelectableText && widget.data == value,
  );

  testWidgets('subscription contact details follow the app language', (
    tester,
  ) async {
    final provider = _PreviewOwnerProvider(_previewSession());

    Future<void> pumpWith(Locale locale) => tester.pumpWidget(
      ChangeNotifierProvider<OwnerSessionProvider>.value(
        value: provider,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const OwnerSubscriptionScreen(),
        ),
      ),
    );

    await pumpWith(const Locale('en'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(selectable('Eng/ Ibrahim Killiny'), findsOneWidget);
    expect(selectable('01101751490'), findsOneWidget);
    expect(selectable('ebrahimkalliny4321@gmail.com'), findsOneWidget);

    await pumpWith(const Locale('ar'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(selectable('م/ ابراهيم قلينى'), findsOneWidget);
    expect(selectable('Eng/ Ibrahim Killiny'), findsNothing);
    expect(selectable('01101751490'), findsOneWidget);
    expect(selectable('ebrahimkalliny4321@gmail.com'), findsOneWidget);
  });

  testWidgets('subscription status text is high contrast, not faded grey', (
    tester,
  ) async {
    Future<void> pumpWith(ThemeData theme) => tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: SingleChildScrollView(
            child: SubscriptionStatusCard(
              state: SubscriptionState.active,
              startDate: DateTime.utc(2026, 1, 15),
              endDate: DateTime.utc(2030, 1, 15),
              lastVerifiedAt: DateTime.utc(2026, 1, 15, 12),
              revision: 1,
            ),
          ),
        ),
      ),
    );

    for (final theme in [
      AppTheme.lightTheme('en'),
      darkTheme('en'),
    ]) {
      await pumpWith(theme);
      await tester.pumpAndSettle();
      final cardColor = tester.widget<Card>(find.byType(Card).first).color!;
      final message = tester.widget<Text>(
        find.text(
          'Subscription active — all factory operations are available.',
        ),
      );
      final label = tester.widget<Text>(find.text('Subscription Start'));
      final value = tester.widget<Text>(find.text('2026-01-15').first);

      expect(message.style?.color, theme.colorScheme.onSurface);
      expect(message.style?.fontWeight, FontWeight.w600);
      expect(label.style?.color, theme.colorScheme.onSurfaceVariant);
      expect(label.style?.fontSize, 13);
      expect(value.style?.color, theme.colorScheme.onSurface);
      expect(value.style?.fontWeight, FontWeight.w700);

      for (final color in [
        message.style!.color!,
        label.style!.color!,
        value.style!.color!,
      ]) {
        expect(
          _contrastRatio(color, cardColor),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.brightness.name} status text must stay legible',
        );
      }
    }
  });
}
