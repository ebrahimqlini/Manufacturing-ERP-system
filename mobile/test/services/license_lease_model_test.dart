import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/services/lease_verifier.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  Future<Map<String, dynamic>> envelopeWith(
    Object? value, {
    bool remove = false,
  }) async {
    final envelope = await fixture.signedEnvelope();
    if (remove) {
      envelope.remove('schema_version');
    } else {
      envelope['schema_version'] = value;
    }
    return envelope;
  }

  Matcher rejectsEnvelope() => throwsA(isA<FormatException>());

  group('LicenseLeaseResponse envelope schema version', () {
    test('accepts the server numeric schema version', () async {
      final response = LicenseLeaseResponse.fromJson(await fixture.signedEnvelope());
      expect(response.schemaVersion, 1);
    });

    test('rejects a string schema version', () async {
      final json = await envelopeWith('1');
      expect(() => LicenseLeaseResponse.fromJson(json), rejectsEnvelope());
    });

    test('rejects a floating-point schema version', () async {
      final json = await envelopeWith(1.0);
      expect(() => LicenseLeaseResponse.fromJson(json), rejectsEnvelope());
    });

    test('rejects a boolean schema version', () async {
      final json = await envelopeWith(true);
      expect(() => LicenseLeaseResponse.fromJson(json), rejectsEnvelope());
    });

    test('rejects a null schema version', () async {
      final json = await envelopeWith(null);
      expect(() => LicenseLeaseResponse.fromJson(json), rejectsEnvelope());
    });

    test('rejects a missing schema version', () async {
      final json = await envelopeWith(null, remove: true);
      expect(() => LicenseLeaseResponse.fromJson(json), rejectsEnvelope());
    });

    test('rejects unsupported schema versions', () async {
      for (final version in [0, 2, 99]) {
        final json = await envelopeWith(version);
        expect(
          () => LicenseLeaseResponse.fromJson(json),
          rejectsEnvelope(),
          reason: '$version',
        );
      }
    });

    test('a real-contract envelope proceeds through verification', () async {
      final response = LicenseLeaseResponse.fromJson(
        await fixture.signedEnvelope(),
      );
      final result = await fixture.verifier().verify(response);
      expect(result.status, LeaseVerificationStatus.valid);
      expect(result.isValid, isTrue);
    });
  });
}
