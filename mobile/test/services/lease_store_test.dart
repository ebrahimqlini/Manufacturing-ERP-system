import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/lease_store.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();
  late String rawEnvelope;
  late InMemorySecretStore secrets;
  late LeaseStore store;

  setUpAll(() async {
    await fixture.initialize();
    rawEnvelope = await fixture.signedEnvelopeJson();
  });

  setUp(() {
    secrets = InMemorySecretStore();
    store = LeaseStore(secretStore: secrets);
  });

  test('empty storage reads as null and status empty', () async {
    expect(await store.read(), isNull);
    expect((await store.status()).state, LeaseStorageState.empty);
  });

  test('save and read preserve the exact original envelope text', () async {
    await store.saveRawEnvelope(rawEnvelope);
    final stored = await store.read();

    expect(stored, isNotNull);
    // Byte-for-byte equality with what the server sent.
    expect(stored!.rawEnvelopeJson, rawEnvelope);
    expect(jsonEncode(stored.envelope), rawEnvelope);
    expect(stored.metadata.storageVersion, LeaseStore.storageVersion);
    expect(stored.metadata.keyId, fixture.kid);
    expect(stored.metadata.algorithm, 'Ed25519');
    expect(stored.metadata.leaseExpiresAt, DateTime.utc(2026, 1, 5));
  });

  test('save replaces the previous stored lease', () async {
    final second = await fixture.signedEnvelopeJson(
      overrides: {'factory_username': 'second-factory'},
    );
    await store.saveRawEnvelope(rawEnvelope);
    await store.saveRawEnvelope(second);

    final stored = await store.read();
    expect(stored!.rawEnvelopeJson, second);
    expect(stored.envelope['payload']['factory_username'], 'second-factory');
  });

  test('clear removes the stored lease', () async {
    await store.saveRawEnvelope(rawEnvelope);
    await store.clear();

    expect(await store.read(), isNull);
    expect((await store.status()).state, LeaseStorageState.empty);
  });

  test('malformed storage envelope is rejected', () async {
    await secrets.write(LeaseStore.storageKey, 'this is not json');

    await expectLater(
      store.read(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'malformed_storage')),
    );
    expect((await store.status()).state, LeaseStorageState.corrupted);
  });

  test('unsupported storage version is rejected', () async {
    await secrets.write(
      LeaseStore.storageKey,
      jsonEncode({
        'format': LeaseStore.storageFormat,
        'version': 99,
        'raw_envelope': rawEnvelope,
      }),
    );

    await expectLater(
      store.read(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'unsupported_version')),
    );
    expect((await store.status()).state, LeaseStorageState.corrupted);
  });

  test('truncated or corrupted stored content is rejected', () async {
    await secrets.write(
      LeaseStore.storageKey,
      jsonEncode({
        'format': LeaseStore.storageFormat,
        'version': 1,
        'raw_envelope': '{"schema_version":"1","payload":',
      }),
    );

    await expectLater(
      store.read(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'malformed_lease')),
    );
    expect((await store.status()).state, LeaseStorageState.corrupted);
  });

  test('secure storage failures are reported predictably', () async {
    const failing = FailingSecretStore();
    final failingStore = LeaseStore(secretStore: failing);

    await expectLater(
      failingStore.saveRawEnvelope(rawEnvelope),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'storage_failure')),
    );
    await expectLater(
      failingStore.read(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'storage_failure')),
    );
    await expectLater(
      failingStore.clear(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'storage_failure')),
    );
    await expectLater(
      failingStore.status(),
      throwsA(isA<LeaseStoreException>()
          .having((e) => e.code, 'code', 'storage_failure')),
    );
  });

  test('all lease data lives in the namespaced secure-store key', () async {
    await store.saveRawEnvelope(rawEnvelope);

    // Nothing may leak into another store; the only key written is ours.
    expect(secrets.debugValues.keys, [LeaseStore.storageKey]);
    expect(LeaseStore.storageKey, 'paperfactory.lease.envelope.v1');
  });
}
