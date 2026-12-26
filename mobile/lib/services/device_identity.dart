import 'device_key_service.dart';

/// Device private-key operations required by the Lease flow.
///
/// This interface exists so orchestration can be tested without Android
/// platform channels. The private key never leaves [KeystoreDeviceIdentity].
abstract class DeviceIdentity {
  Future<DevicePublicKey> ensureKey();

  Future<bool> hasKey();

  Future<String> sign(String payload);

  /// Removes the device key. Only used after a verified revocation.
  Future<void> deleteKey();
}

/// Production adapter over the existing `paperfactory/device_key` channel.
class KeystoreDeviceIdentity implements DeviceIdentity {
  const KeystoreDeviceIdentity({
    DeviceKeyService deviceKeyService = const DeviceKeyService(),
  }) : _deviceKeyService = deviceKeyService;

  final DeviceKeyService _deviceKeyService;

  @override
  Future<DevicePublicKey> ensureKey() => _deviceKeyService.ensureKey();

  @override
  Future<bool> hasKey() => _deviceKeyService.hasKey();

  @override
  Future<String> sign(String payload) => _deviceKeyService.sign(payload);

  @override
  Future<void> deleteKey() async {
    await _deviceKeyService.deleteKey();
  }
}
