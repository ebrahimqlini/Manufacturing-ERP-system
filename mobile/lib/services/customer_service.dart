import '../models/customer_models.dart';
import 'api_client.dart';

class CustomerService {
  final ApiClient _apiClient;

  CustomerService(this._apiClient);

  Future<CustomerProfile> getProfile() async {
    final res = await _apiClient.get('/customer/profile/');
    return CustomerProfile.fromJson(res as Map<String, dynamic>);
  }

  Future<List<CustomerProduct>> getProducts({
    String? category,
    String? search,
  }) async {
    final queryParams = <String, String>{};
    if (category != null && category.isNotEmpty) {
      queryParams['category'] = category;
    }
    if (search != null && search.isNotEmpty) {
      queryParams['q'] = search;
    }
    final res = await _apiClient.get(
      '/customer/products/',
      queryParams: queryParams.isNotEmpty ? queryParams : null,
    );
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map((e) => CustomerProduct.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<CustomerOrderSummary>> getOrders({String? status}) async {
    final queryParams = <String, String>{};
    if (status != null && status.isNotEmpty) {
      queryParams['status'] = status;
    }
    final res = await _apiClient.get(
      '/customer/orders/',
      queryParams: queryParams.isNotEmpty ? queryParams : null,
    );
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map((e) => CustomerOrderSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> submitOrderRequest({
    String? requestedDeliveryDate,
    String? customerReference,
    int? deliveryLocationId,
    String? notes,
    required List<CustomerOrderRequestLine> lines,
  }) async {
    final body = <String, dynamic>{
      if (requestedDeliveryDate != null && requestedDeliveryDate.isNotEmpty)
        'requested_delivery_date': requestedDeliveryDate,
      if (customerReference != null && customerReference.isNotEmpty)
        'customer_reference': customerReference,
      if (deliveryLocationId != null) 'delivery_location': deliveryLocationId,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
      'lines': lines.map((l) => l.toJson()).toList(),
    };
    final res = await _apiClient.post('/customer/order-requests/', body: body);
    return res as Map<String, dynamic>;
  }

  /// The customer's own commercial delivery destinations (all locations,
  /// including deactivated ones for history; only active ones are selectable
  /// for new requests).
  Future<List<CustomerDeliveryLocation>> getDeliveryLocations() async {
    final res = await _apiClient.get('/customer/delivery-locations/');
    if (res is List) {
      return res
          .map(
            (e) => CustomerDeliveryLocation.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    }
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map(
            (e) => CustomerDeliveryLocation.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    }
    return [];
  }

  Future<CustomerDeliveryLocation> createDeliveryLocation(
    String name, {
    required String governorate,
    String district = '',
    required String streetBuilding,
    String deliveryPhone = '',
    String notes = '',
  }) async {
    final location = CustomerDeliveryLocation(
      id: 0,
      name: name,
      governorate: governorate,
      district: district,
      streetBuilding: streetBuilding,
      deliveryPhone: deliveryPhone,
      notes: notes,
      active: true,
    );
    final res = await _apiClient.post(
      '/customer/delivery-locations/',
      body: location.toCreateJson(),
    );
    return CustomerDeliveryLocation.fromJson(res as Map<String, dynamic>);
  }

  /// Edits every field of an existing delivery address (name, governorate,
  /// district, street, phone, notes) through the full-update PATCH endpoint.
  Future<CustomerDeliveryLocation> updateDeliveryLocation(
    CustomerDeliveryLocation location,
  ) async {
    final res = await _apiClient.patch(
      '/customer/delivery-locations/${location.id}/',
      body: location.toUpdateJson(),
    );
    return CustomerDeliveryLocation.fromJson(res as Map<String, dynamic>);
  }

  Future<CustomerDeliveryLocation> updateDeliveryLocationStatus(
    CustomerDeliveryLocation location, {
    required bool active,
  }) async {
    final res = await _apiClient.patch(
      '/customer/delivery-locations/${location.id}/',
      body: {'active': active},
    );
    return CustomerDeliveryLocation.fromJson(res as Map<String, dynamic>);
  }

  Future<void> deleteDeliveryLocation(int locationId) async {
    await _apiClient.delete('/customer/delivery-locations/$locationId/');
  }
}
