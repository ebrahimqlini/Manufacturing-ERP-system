import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

/// Proves that the running revalidation still owns the lock.
///
/// A process whose lock was reclaimed after the TTL must not commit results.
class LeaseRevalidationOwnership {
  const LeaseRevalidationOwnership(this._lockFile, this._ownerToken);

  final File _lockFile;
  final String _ownerToken;

  Future<bool> isStillOwner() async {
    try {
      final decoded = jsonDecode(await _lockFile.readAsString());
      return decoded is Map && decoded['owner'] == _ownerToken;
    } catch (_) {
      return false;
    }
  }
}

/// Cross-isolate lock for license revalidation.
///
/// A Dart mutex would not protect the UI isolate from the WorkManager isolate,
/// so this uses an atomically created lock file in the app support directory,
/// which both isolates share. A stale lock older than [staleAfter] is
/// reclaimed, so a crash cannot block revalidation forever.
class LeaseRevalidationLock {
  LeaseRevalidationLock({
    Future<Directory> Function()? directoryProvider,
    this.staleAfter = const Duration(minutes: 10),
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  static const String lockName = 'lease_revalidation.lock';

  final Future<Directory> Function() _directoryProvider;
  final Duration staleAfter;

  /// Runs [action] while holding the lock, or returns null when another
  /// revalidation already holds it.
  ///
  /// [action] receives an ownership handle and must check it before any
  /// permanent change.
  Future<T?> runExclusive<T>(
    Future<T> Function(LeaseRevalidationOwnership ownership) action,
  ) async {
    final Directory base;
    try {
      base = await _directoryProvider();
    } catch (_) {
      // The lock location is unavailable: skip rather than touch licensing.
      return null;
    }
    final lockFile = File(
      '${base.path}${Platform.pathSeparator}$lockName',
    );
    final ownerToken = _newOwnerToken();
    if (!await _tryAcquire(lockFile, ownerToken)) return null;
    final ownership = LeaseRevalidationOwnership(lockFile, ownerToken);
    try {
      return await action(ownership);
    } finally {
      // Only the owner may release the lock.
      if (await ownership.isStillOwner()) {
        try {
          await lockFile.delete();
        } catch (_) {
          // A stale lock is reclaimed by the TTL on the next attempt.
        }
      }
    }
  }

  static String _newOwnerToken() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<bool> _tryAcquire(File lockFile, String ownerToken) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        // Exclusive creation is atomic across isolates and processes.
        await lockFile.create(exclusive: true);
        try {
          await lockFile.writeAsString(jsonEncode({
            'owner': ownerToken,
            'acquiredAt': DateTime.now().toUtc().toIso8601String(),
          }));
        } catch (_) {
          // The mtime is enough for stale detection.
        }
        return true;
      } on FileSystemException {
        DateTime modified;
        try {
          modified = (await lockFile.stat()).modified.toUtc();
        } catch (_) {
          continue; // Released between create and stat: retry.
        }
        final age = DateTime.now().toUtc().difference(modified);
        if (age <= staleAfter) return false;
        // Reclaim a lock whose owner has certainly stopped: the TTL is longer
        // than any bounded revalidation. Renaming is atomic, so a newer owner
        // that recreated the file is not deleted by a stale reader.
        final stalePath = '${lockFile.path}.stale.$ownerToken';
        try {
          await lockFile.rename(stalePath);
          await File(stalePath).delete();
        } catch (_) {
          return false;
        }
      }
    }
    return false;
  }
}
