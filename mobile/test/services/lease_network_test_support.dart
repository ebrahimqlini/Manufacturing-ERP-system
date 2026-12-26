import 'dart:convert';
import 'dart:typed_data';

import 'package:paper_factory_mobile/services/device_identity.dart';
import 'package:paper_factory_mobile/services/device_key_service.dart';
import 'package:paper_factory_mobile/services/lease_http_transport.dart';

class RecordedLeaseRequest {
  const RecordedLeaseRequest(this.uri, this.body);

  final Uri uri;
  final String body;

  Map<String, dynamic> get json => jsonDecode(body) as Map<String, dynamic>;
}

/// Queued fake transport: records every request, never retries by itself.
class FakeLeaseHttpTransport implements LeaseHttpTransport {
  final List<RecordedLeaseRequest> requests = [];
  final List<Object> _queue = [];

  void enqueueJson(
    int statusCode,
    Object json, {
    String contentType = 'application/json',
  }) {
    _queue.add(LeaseHttpResponse(
      statusCode: statusCode,
      body: jsonEncode(json),
      contentType: contentType,
    ));
  }

  void enqueueRaw(
    int statusCode,
    String body, {
    String? contentType = 'application/json',
  }) {
    _queue.add(LeaseHttpResponse(
      statusCode: statusCode,
      body: body,
      contentType: contentType,
    ));
  }

  void enqueueError(Object error) => _queue.add(error);

  @override
  Future<LeaseHttpResponse> postJson(
    Uri uri,
    String body, {
    Map<String, String> headers = const {},
  }) async {
    requests.add(RecordedLeaseRequest(uri, body));
    if (_queue.isEmpty) {
      throw StateError('FakeLeaseHttpTransport has no queued response.');
    }
    final next = _queue.removeAt(0);
    if (next is Exception) throw next;
    return next as LeaseHttpResponse;
  }
}

class FakeDeviceIdentity implements DeviceIdentity {
  FakeDeviceIdentity({
    required this.pointBytes,
    this.pem = '-----BEGIN PUBLIC KEY-----\nTEST\n-----END PUBLIC KEY-----',
    this.signature = 'c2lnbmF0dXJl',
  });

  final Uint8List pointBytes;
  final String pem;
  final String signature;

  /// Returned by [ensureKey] after a successful [deleteKey], simulating a
  /// genuinely new Keystore identity.
  Uint8List? pointBytesAfterDelete;
  String? pemAfterDelete;
  bool _deleted = false;

  Object? ensureKeyError;
  Object? signError;
  Object? hasKeyError;
  bool hasKeyValue = true;
  String? lastSignedPayload;
  int ensureKeyCalls = 0;
  int signCalls = 0;
  int hasKeyCalls = 0;

  @override
  Future<bool> hasKey() async {
    hasKeyCalls++;
    if (hasKeyError != null) throw hasKeyError!;
    return hasKeyValue;
  }

  @override
  Future<DevicePublicKey> ensureKey() async {
    ensureKeyCalls++;
    if (ensureKeyError != null) throw ensureKeyError!;
    final useNew = _deleted && pointBytesAfterDelete != null;
    final bytes = useNew ? pointBytesAfterDelete! : pointBytes;
    final usePem = _deleted && pemAfterDelete != null ? pemAfterDelete! : pem;
    return DevicePublicKey(
      pem: usePem,
      pointBase64: base64.encode(bytes),
      pointBytes: bytes,
      algorithm: 'ECDSA-P256-SHA256',
      securityLevel: 'SOFTWARE',
      strongBoxRequested: false,
      strongBoxUsed: false,
    );
  }

  @override
  Future<String> sign(String payload) async {
    signCalls++;
    lastSignedPayload = payload;
    if (signError != null) throw signError!;
    return signature;
  }

  int deleteKeyCalls = 0;
  Object? deleteKeyError;

  @override
  Future<void> deleteKey() async {
    deleteKeyCalls++;
    if (deleteKeyError != null) throw deleteKeyError!;
    _deleted = true;
  }
}
