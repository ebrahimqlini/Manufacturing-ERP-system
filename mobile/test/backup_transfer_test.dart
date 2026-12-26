import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/backup_transfer_service.dart';

/// Deterministic adapter used instead of the real SAF channel, so the
/// transfer rules are testable without a device.
class _FakeAdapter implements BackupTransferAdapter {
  _FakeAdapter({this.savedName, this.picked, this.error});

  final String? savedName;
  final BackupTransferPayload? picked;
  final BackupTransferException? error;

  String? exportedContent;
  String? exportedFileName;

  @override
  Future<BackupTransferSaved?> exportBackup({
    required String fileName,
    required String content,
  }) async {
    if (error != null) throw error!;
    exportedContent = content;
    exportedFileName = fileName;
    final name = savedName;
    return name == null ? null : BackupTransferSaved(name: name);
  }

  @override
  Future<BackupTransferPayload?> importBackup() async {
    if (error != null) throw error!;
    return picked;
  }
}

const _content =
    '{"formatVersion":"MFB-1","cipher":"AES-GCM","payload":"x-encrypted"}';

void main() {
  group('export', () {
    test(
      'writes to the user-chosen destination and reports the saved name',
      () async {
        final adapter = _FakeAdapter(savedName: 'factory-backup-2.mfb');
        final service = BackupTransferService(adapter: adapter);

        final result = await service.export(
          fileName: 'factory-backup-2.mfb',
          content: _content,
        );

        expect(result.cancelled, isFalse);
        expect(result.name, 'factory-backup-2.mfb');
        expect(adapter.exportedContent, _content);
        expect(adapter.exportedFileName, 'factory-backup-2.mfb');
      },
    );

    test('cancellation is honest and nothing is claimed as saved', () async {
      final adapter = _FakeAdapter(); // simulates the user pressing "back"
      final service = BackupTransferService(adapter: adapter);

      final result = await service.export(
        fileName: 'factory-backup-2.mfb',
        content: _content,
      );

      expect(result.cancelled, isTrue);
      expect(result.name, isNull);
    });

    test('empty content is rejected before any picker is opened', () async {
      final adapter = _FakeAdapter();
      final service = BackupTransferService(adapter: adapter);

      await expectLater(
        service.export(fileName: 'a.mfb', content: '  '),
        throwsA(
          isA<BackupTransferException>().having(
            (error) => error.code,
            'code',
            'transferInvalidContent',
          ),
        ),
      );
      expect(adapter.exportedContent, isNull);
    });

    test(
      'an unsupported platform reports unavailability, never a fake save',
      () async {
        const adapter = UnavailableBackupTransferAdapter();
        final service = BackupTransferService(adapter: adapter);

        await expectLater(
          service.export(fileName: 'a.mfb', content: _content),
          throwsA(
            isA<BackupTransferException>().having(
              (error) => error.code,
              'code',
              SafBackupTransferAdapter.unavailableCode,
            ),
          ),
        );
        await expectLater(
          service.import(),
          throwsA(
            isA<BackupTransferException>().having(
              (error) => error.code,
              'code',
              SafBackupTransferAdapter.unavailableCode,
            ),
          ),
        );
      },
    );

    test('pick failures surface their own localized code', () async {
      final adapter = _FakeAdapter(
        error: const BackupTransferException(
          'transferExportFailed',
          'The exported backup could not be written to the chosen location.',
        ),
      );
      final service = BackupTransferService(adapter: adapter);
      await expectLater(
        service.export(fileName: 'a.mfb', content: _content),
        throwsA(
          isA<BackupTransferException>().having(
            (error) => error.code,
            'code',
            'transferExportFailed',
          ),
        ),
      );
    });
  });

  group('import', () {
    test(
      'hands the picked encrypted document to the validation pipeline',
      () async {
        final adapter = _FakeAdapter(
          picked: const BackupTransferPayload(
            name: 'restore-from-downloads.mfb',
            content: _content,
          ),
        );
        final service = BackupTransferService(adapter: adapter);

        final result = await service.import();

        expect(result.cancelled, isFalse);
        expect(result.name, 'restore-from-downloads.mfb');
        expect(result.content, _content);
      },
    );

    test(
      'cancellation keeps the local backups untouched and returns null',
      () async {
        final adapter = _FakeAdapter();
        final service = BackupTransferService(adapter: adapter);

        final result = await service.import();

        expect(result.cancelled, isTrue);
        expect(result.content, isNull);
        expect(result.name, isNull);
      },
    );

    test(
      'unreadable files report a read failure, not a silent success',
      () async {
        final adapter = _FakeAdapter(
          error: const BackupTransferException(
            'transferImportFailed',
            'The selected file could not be read as a backup document.',
          ),
        );
        final service = BackupTransferService(adapter: adapter);
        await expectLater(
          service.import(),
          throwsA(
            isA<BackupTransferException>().having(
              (error) => error.code,
              'code',
              'transferImportFailed',
            ),
          ),
        );
      },
    );
  });
}
