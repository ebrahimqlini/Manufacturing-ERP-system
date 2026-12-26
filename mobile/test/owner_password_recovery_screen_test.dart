import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_models.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/providers/owner_session_provider.dart';
import 'package:paper_factory_mobile/screens/owner/owner_local_login_screen.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _email = 'owner@factory.example';

OwnerAccountRecord _previewAccount() => OwnerAccountRecord(
  accountId: 'account-1',
  factoryId: 'factory-1',
  ownerName: 'Owner One',
  ownerEmail: _email,
  factoryName: 'Alpha Paper Factory',
  subscriptionStart: DateTime.utc(2026, 1, 15),
  subscriptionEnd: DateTime.utc(2026, 2, 14),
  entitlementState: EntitlementState.active,
  entitlementRevision: 1,
  lastEntitlementAt: DateTime.utc(2026, 1, 15, 12),
  lastVerifiedAt: DateTime.utc(2026, 1, 15, 12),
  credentialSalt: 'salt',
  credentialHash: 'hash',
  credentialIterations: 100,
  provisionedAt: DateTime.utc(2026, 1, 15, 12),
  updatedAt: DateTime.utc(2026, 1, 15, 12),
);

/// Only the login UI is under test here; the real code lifecycle is covered
/// in `account_subscription_test.dart`.
class _PreviewService extends OwnerAccountService {
  _PreviewService()
    : super(
        database: LocalDatabase(),
        secretStore: InMemorySecretStore(),
        crypto: EntitlementCrypto(),
        clock: FixedClock(DateTime.utc(2026, 1, 15, 12)),
      );

  String? requestedEmail;
  String? submittedCode;
  String? submittedPassword;

  @override
  Future<OwnerAccountRecord?> localAccount() async => _previewAccount();

  @override
  Future<String> requestPasswordReset({required String email}) async {
    requestedEmail = email;
    if (email.trim().toLowerCase() != _email) {
      throw const OwnerAccountException(
        'Email mismatch.',
        code: 'email_mismatch',
      );
    }
    return '1234';
  }

  @override
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    submittedCode = code;
    submittedPassword = newPassword;
    if (code != '1234') {
      throw const OwnerAccountException(
        'The recovery code is incorrect.',
        code: 'invalid_code',
      );
    }
    // Prevent the real sign-in/navigation path in this UI-only test.
    throw const OwnerAccountException(
      'Sign in with the new password.',
      code: 'reset_signin_failed',
    );
  }
}

Finder field(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextFormField));

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets('the owner can request a local code and set a new password', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _PreviewService();
    final provider = OwnerSessionProvider(service);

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
          home: const OwnerLocalLoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Recover the owner password'), findsAtLeastNWidgets(1));
    expect(find.text('Get a recovery code'), findsOneWidget);

    await tester.enterText(field('Owner email'), _email);
    await tester.tap(find.widgetWithText(FilledButton, 'Get a recovery code'));
    await tester.pumpAndSettle();
    expect(service.requestedEmail, _email);
    expect(find.text('Your code:'), findsOneWidget);
    expect(find.text('1234'), findsOneWidget);
    expect(find.text('Recovery code (4 digits)'), findsOneWidget);

    await tester.enterText(field('Recovery code (4 digits)'), '0000');
    await tester.enterText(field('New password'), 'new-password-123');
    await tester.enterText(field('Confirm new password'), 'new-password-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm and sign in'));
    await tester.pumpAndSettle();
    expect(find.text('The code is incorrect.'), findsOneWidget);

    await tester.enterText(field('Recovery code (4 digits)'), '1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm and sign in'));
    await tester.pumpAndSettle();
    expect(service.submittedCode, '1234');
    expect(service.submittedPassword, 'new-password-123');
    expect(
      find.text('The password was changed. Sign in with the new password.'),
      findsOneWidget,
    );
  });
}
