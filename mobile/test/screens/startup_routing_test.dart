import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/screens/owner/owner_home_screen.dart';
import 'package:paper_factory_mobile/screens/owner/owner_local_login_screen.dart';
import 'package:paper_factory_mobile/screens/splash_screen.dart';

void main() {
  test('a signed-in owner goes to the owner home', () {
    expect(
      ownerStartupDestination(ownerSignedIn: true),
      isA<OwnerHomeScreen>(),
    );
  });

  test('first launch without an owner goes to local owner provisioning', () {
    expect(
      ownerStartupDestination(ownerSignedIn: false),
      isA<OwnerLocalLoginScreen>(),
    );
  });

  test('startup only returns supported local Owner destinations', () {
    expect(
      ownerStartupDestination(ownerSignedIn: true),
      isA<OwnerHomeScreen>(),
    );
    expect(
      ownerStartupDestination(ownerSignedIn: false),
      isA<OwnerLocalLoginScreen>(),
    );
  });
}
