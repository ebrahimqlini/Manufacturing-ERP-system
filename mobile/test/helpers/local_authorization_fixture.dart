import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite/sqflite.dart';

/// Seeds a provisioned factory-owner principal (with the owner wildcard
/// permission) into a test database and returns an authorization service
/// bound to that owner as the fallback actor.
///
/// Production wiring never uses a fallback actor; repositories resolve the
/// actor from the interactive holder updated by the sign-in flow instead.
const String kTestOwnerPrincipalId = 'principal-owner-test-account';

Future<LocalAuthorizationService> seedLocalOwner(LocalDatabase db) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('factory_profile', {
    'id': 1,
    'factory_id': 'factory-test',
    'factory_name': 'Test Factory',
    'address': '',
    'phone': '',
    'timezone': 'UTC',
    'updated_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  await db.database.insert('local_principals', {
    'id': kTestOwnerPrincipalId,
    'factory_id': 'factory-test',
    'subject': 'test-owner',
    'role': 'OWNER',
    'active': 1,
    'created_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  for (final code in ['owner.full_access', 'owner.subscription']) {
    await db.database.insert('permission_grants', {
      'principal_id': kTestOwnerPrincipalId,
      'permission_code': code,
      'granted_by': kTestOwnerPrincipalId,
      'granted_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  return LocalAuthorizationService(
    db,
    fallbackActor: () => const ActorContext(principalId: kTestOwnerPrincipalId),
  );
}
