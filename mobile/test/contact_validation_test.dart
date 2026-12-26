import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/validation/contact_validation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('full name rule', () {
    test('accepts at least two real words', () {
      expect(validatePersonNameKey('أحمد علي'), isNull);
      expect(validatePersonNameKey('  North   Paper  '), isNull);
    });

    test('rejects a single word, initials and empty values', () {
      expect(validatePersonNameKey('مقهى'), 'nameTwoWordsRequired');
      expect(validatePersonNameKey('ا ب'), 'nameTwoWordsRequired');
      expect(validatePersonNameKey('   '), 'requiredField');
      expect(validatePersonNameKey(null), 'requiredField');
    });
  });

  group('complete phone rule', () {
    test('accepts exactly 11 digits with flexible formatting', () {
      expect(validatePhoneKey('01012345678'), isNull);
      expect(validatePhoneKey('+010 1234 5678'), isNull);
      expect(validatePhoneKey('(010) 1234-5678'), isNull);
      expect(validatePhoneKey('٠١٠١٢٣٤٥٦٧٨'), isNull);
    });

    test('rejects any other digit count and letters', () {
      expect(validatePhoneKey('12345'), 'phoneIncomplete');
      expect(validatePhoneKey('0101'), 'phoneIncomplete');
      expect(validatePhoneKey('0101234567'), 'phoneIncomplete'); // 10 digits
      expect(validatePhoneKey('010123456789'), 'phoneIncomplete'); // 12 digits
      expect(validatePhoneKey('abc123456789'), 'phoneIncomplete');
      expect(validatePhoneKey(''), 'phoneRequired');
      expect(validatePhoneKey('', required: false), isNull);
    });
  });

  group('repository enforcement', () {
    late LocalDatabase database;
    late LocalBusinessRepository repository;
    late String path;

    setUp(() async {
      path =
          '${await getDatabasesPath()}${Platform.pathSeparator}'
          'contact_validation_${DateTime.now().microsecondsSinceEpoch}.sqlite';
      database = LocalDatabase();
      await database.open(path: path);
      repository = LocalBusinessRepository(
        database,
        authorization: await seedLocalOwner(database),
      );
    });

    tearDown(() async {
      await database.close();
      await deleteDatabase(path);
    });

    test('a short phone or single-word customer name is not stored', () async {
      await expectLater(
        repository.upsertCustomer(
          code: 'CUS-1',
          name: 'Cafe One',
          phone: '12345',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.toString(),
            'message',
            contains('phoneIncomplete'),
          ),
        ),
      );
      await expectLater(
        repository.upsertCustomer(
          code: 'CUS-2',
          name: 'مقهى',
          phone: '01012345678',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.toString(),
            'message',
            contains('nameTwoWordsRequired'),
          ),
        ),
      );
      expect(await repository.listCustomers(), isEmpty);
    });
  });
}
