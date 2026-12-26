import 'secret_store.dart';

/// Durable flag written after a verified device revocation.
///
/// Stored in the secure store (outside SQLite and backups) so the UI can
/// detect a revocation that happened in a background worker.
class LicenseRevocationMarker {
  LicenseRevocationMarker({required SecretStore secretStore})
      : _secretStore = secretStore;

  static const String storageKey = 'paperfactory.license.revoked.v1';

  final SecretStore _secretStore;

  Future<bool> isRevoked() async {
    try {
      final value = await _secretStore.read(storageKey);
      return value != null && value.isNotEmpty;
    } catch (_) {
      // Unreadable marker must not grant access by itself; the Lease check
      // still decides. Treat it as absent.
      return false;
    }
  }

  Future<void> markRevoked([DateTime? at]) async {
    final timestamp = (at ?? DateTime.now()).toUtc().toIso8601String();
    try {
      await _secretStore.write(storageKey, timestamp);
    } catch (_) {
      // The verified revocation already cleared the Lease and binding.
    }
  }

  Future<void> clear() async {
    try {
      await _secretStore.delete(storageKey);
    } catch (_) {
      // Best effort.
    }
  }
}
