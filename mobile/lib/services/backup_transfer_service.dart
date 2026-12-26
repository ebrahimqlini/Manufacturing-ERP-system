import 'package:flutter/services.dart';

/// User-accessible `.mfb` backup transfer: exporting an encrypted backup out
/// of the app's private documents folder and importing one from a user-picked
/// document, through the Android Storage Access Framework.
///
/// Design rules:
/// - The SAF destination is always **user-selected**; this app never writes
///   anywhere the user did not choose, and the system picker itself requires
///   confirmation before an existing file may be replaced.
/// - Cancellation is an honest, explicit outcome: no success message, no local
///   copy touched.
/// - The transfer gate carries only the encrypted backup text. Plaintext
///   database files, passphrases, private keys, refresh tokens, and sessions
///   never go through it.
/// - Drive and this flow share the same encrypted document: Drive is an
///   optional additional destination, this is the local-filesystem route that
///   works fully offline.
abstract class BackupTransferAdapter {
  /// Opens the system save picker and writes [content] back as UTF-8 text.
  ///
  /// Returns `null` when the user cancelled, or a [BackupTransferSaved]
  /// including the document provider's display name. Throws
  /// [BackupTransferException] with a stable code on failure.
  Future<BackupTransferSaved?> exportBackup({
    required String fileName,
    required String content,
  });

  /// Opens the system document picker and returns the picked file as
  /// [BackupTransferPayload].
  ///
  /// Returns `null` when the user cancelled. Throws [BackupTransferException]
  /// with a stable code on failure.
  Future<BackupTransferPayload?> importBackup();
}

class BackupTransferSaved {
  const BackupTransferSaved({required this.name});

  /// Display name of the created document, as reported by the system picker.
  final String name;
}

class BackupTransferPayload {
  const BackupTransferPayload({required this.name, required this.content});

  /// Display name reported by the system picker.
  final String name;

  /// Raw UTF-8 text of the picked `.mfb` document. Never decrypted here; the
  /// validated backup pipeline handles format, version, integrity, and the
  /// passphrase.
  final String content;
}

/// Backed by the native `paperfactory/backup_saf` MethodChannel on Android.
class SafBackupTransferAdapter implements BackupTransferAdapter {
  const SafBackupTransferAdapter({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('paperfactory/backup_saf');

  final MethodChannel _channel;

  static const String unavailableCode = 'transferUnavailable';

  @override
  Future<BackupTransferSaved?> exportBackup({
    required String fileName,
    required String content,
  }) async {
    final result = await _invoke(<String, Object?>{
      'fileName': fileName,
      'content': content,
    });
    if (result == null) return null;
    final map = _asMap(result);
    if (map == null) {
      throw const BackupTransferException(
        'transferExportFailed',
        'The exported backup could not be written to the chosen location.',
      );
    }
    return BackupTransferSaved(name: _nameOf(map));
  }

  @override
  Future<BackupTransferPayload?> importBackup() async {
    final result = await _invoke(const <String, Object?>{});
    if (result == null) return null;
    final map = _asMap(result);
    final content = map?['content'];
    if (map == null || content is! String || content.isEmpty) {
      throw const BackupTransferException(
        'transferImportFailed',
        'The selected file could not be read as a backup document.',
      );
    }
    return BackupTransferPayload(name: _nameOf(map), content: content);
  }

  Future<Object?> _invoke(Map<String, Object?> arguments) async {
    try {
      final method = arguments.isEmpty ? 'importBackup' : 'exportBackup';
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      throw const BackupTransferException(
        unavailableCode,
        'The device file chooser is not available in this environment.',
      );
    } on PlatformException catch (error) {
      if (error.code == 'pickerUnavailable') {
        throw const BackupTransferException(
          unavailableCode,
          'The device file chooser is not available in this environment.',
        );
      }
      if (error.code == 'busy') {
        throw const BackupTransferException(
          'transferBusy',
          'A file chooser is already open. Close it and try again.',
        );
      }
      if (error.code == 'importReadFailed') {
        throw const BackupTransferException(
          'transferImportFailed',
          'The selected file could not be read as a backup document.',
        );
      }
      if (error.code == 'exportWriteFailed') {
        throw const BackupTransferException(
          'transferExportFailed',
          'The exported backup could not be written to the chosen location.',
        );
      }
      throw BackupTransferException(
        'transferFailed',
        error.message ?? 'The backup file transfer failed.',
      );
    }
  }

  Map<Object?, Object?>? _asMap(Object? value) =>
      value is Map<Object?, Object?> ? value : null;

  String _nameOf(Map<Object?, Object?> map) {
    final name = map['name'];
    return name is String && name.isNotEmpty ? name : 'factory-backup.mfb';
  }
}

/// Stand-in for platforms where the SAF channel is not available (desktop,
/// tests, older Android builds without a documents provider). It never fakes
/// a successful transfer: it reports unavailability honestly.
class UnavailableBackupTransferAdapter implements BackupTransferAdapter {
  const UnavailableBackupTransferAdapter();

  static const String message =
      'The device file chooser is not available in this environment.';

  @override
  Future<BackupTransferSaved?> exportBackup({
    required String fileName,
    required String content,
  }) async {
    throw const BackupTransferException(
      SafBackupTransferAdapter.unavailableCode,
      message,
    );
  }

  @override
  Future<BackupTransferPayload?> importBackup() async {
    throw const BackupTransferException(
      SafBackupTransferAdapter.unavailableCode,
      message,
    );
  }
}

class BackupTransferException implements Exception {
  const BackupTransferException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The outcome of one export attempt. Cancellations and failure codes are
/// reported honestly to the caller; nothing here implies that a database was
/// synchronized — this is a single-file export of an encrypted document.

class BackupTransferService {
  const BackupTransferService({required this.adapter});

  final BackupTransferAdapter adapter;

  /// Exports [content] under [fileName] to a user-chosen document location.
  ///
  /// The existing local backup copy is the caller's concern and is never
  /// deleted or modified by this service. A [BackupTransferException] is
  /// propagated with its code so the UI can localize the exact failure.
  Future<TransferExportResult> export({
    required String fileName,
    required String content,
  }) async {
    if (fileName.trim().isEmpty) {
      throw const BackupTransferException(
        'transferInvalidName',
        'The export file name is empty.',
      );
    }
    if (content.trim().isEmpty) {
      throw const BackupTransferException(
        'transferInvalidContent',
        'There is no encrypted backup content to export.',
      );
    }
    final saved = await adapter.exportBackup(
      fileName: fileName.trim(),
      content: content,
    );
    if (saved == null) return const TransferExportResult.cancelled();
    return TransferExportResult.saved(saved.name);
  }

  /// Imports a user-picked `.mfb` document from the device file chooser.
  ///
  /// Validation (format, version, factory identity, integrity, passphrase)
  /// and the restore confirmation all remain in the existing local backup
  /// pipeline; this only brings the bytes into it.
  Future<TransferImportResult> import() async {
    final payload = await adapter.importBackup();
    if (payload == null) return const TransferImportResult.cancelled();
    return TransferImportResult.picked(
      name: payload.name,
      content: payload.content,
    );
  }
}

/// Result of [BackupTransferService.export].
class TransferExportResult {
  const TransferExportResult.saved(this.name) : cancelled = false;

  const TransferExportResult.cancelled() : cancelled = true, name = null;

  final bool cancelled;

  /// Display name of the created document when [cancelled] is false.
  final String? name;
}

/// Result of [BackupTransferService.import].
class TransferImportResult {
  const TransferImportResult.picked({required this.name, required this.content})
    : cancelled = false;

  const TransferImportResult.cancelled()
    : cancelled = true,
      name = null,
      content = null;

  final bool cancelled;
  final String? name;
  final String? content;
}
