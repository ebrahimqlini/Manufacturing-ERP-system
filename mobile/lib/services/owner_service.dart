import '../models/invitation_models.dart';
import '../models/owner_models.dart';
import 'api_client.dart';

class OwnerService {
  final ApiClient _apiClient;

  OwnerService(this._apiClient);

  Future<OwnerDashboardSummary> getDashboardSummary({
    String? startDate,
    String? endDate,
  }) async {
    final queryParams = <String, String>{};
    if (startDate != null && endDate != null) {
      queryParams['start_date'] = startDate;
      queryParams['end_date'] = endDate;
    }
    final res = await _apiClient.get(
      '/owner/dashboard/',
      queryParams: queryParams.isNotEmpty ? queryParams : null,
    );
    return OwnerDashboardSummary.fromJson(res as Map<String, dynamic>);
  }

  Future<List<OwnerCostingPeriodItem>> getCostingPeriods() async {
    final res = await _apiClient.get('/owner/costing/periods/');
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map(
            (e) => OwnerCostingPeriodItem.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    }
    return [];
  }

  Future<List<OwnerStockRowItem>> getStockRows() async {
    final res = await _apiClient.get('/owner/inventory/stock/');
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map((e) => OwnerStockRowItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Issue a single-use invitation; the raw code comes back exactly once.
  Future<OwnerInvitationCode> createInvitation({required String role}) async {
    final res = await _apiClient.post(
      '/owner/invitations/',
      body: {'role': role},
    ) as Map<String, dynamic>;
    final invitationCode = OwnerInvitationCode.fromJson(res);
    if (invitationCode.code.isEmpty) {
      throw ApiException(
        statusCode: 500,
        message: 'لم يصل رمز الدعوة من الخادم؛ يجب اعتبار الدعوة غير مستخدمة.',
      );
    }
    return invitationCode;
  }

  /// List invitation metadata; listings never contain raw codes.
  Future<List<OwnerInvitationItem>> getInvitations() async {
    final res = await _apiClient.get('/owner/invitations/');
    if (res is List) {
      return res
          .map(
            (e) => OwnerInvitationItem.fromJson(
              (e as Map).cast<String, dynamic>(),
            ),
          )
          .toList();
    }
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map(
            (e) => OwnerInvitationItem.fromJson(
              (e as Map).cast<String, dynamic>(),
            ),
          )
          .toList();
    }
    return [];
  }

  /// Revoke an unused invitation after explicit owner confirmation upstream.
  Future<OwnerInvitationItem> revokeInvitation(int id) async {
    final res = await _apiClient.post(
      '/owner/invitations/$id/revoke/',
    ) as Map<String, dynamic>;
    return OwnerInvitationItem.fromJson(res);
  }

  /// The owner's factory business profile (single row; may not exist yet).
  Future<OwnerFactoryProfile> getFactoryProfile() async {
    final res = await _apiClient.get('/owner/factory-profile/');
    return OwnerFactoryProfile.fromJson(res as Map<String, dynamic>);
  }

  /// Create or update the factory business profile; owner only.
  Future<OwnerFactoryProfile> saveFactoryProfile({
    required String ownerFullName,
    required String factoryName,
    required String factoryAddress,
    required String phone,
    String? whatsapp,
  }) async {
    final res = await _apiClient.put(
      '/owner/factory-profile/',
      body: {
        'owner_full_name': ownerFullName,
        'factory_name': factoryName,
        'factory_address': factoryAddress,
        'phone': phone,
        'whatsapp': whatsapp ?? '',
      },
    );
    return OwnerFactoryProfile.fromJson(res as Map<String, dynamic>);
  }

  /// Operational staff info (identity/job/phone only; no payroll data).
  Future<List<OwnerEmployeeItem>> getEmployees() async {
    final res = await _apiClient.get('/owner/employees/');
    if (res is Map && res.containsKey('results') && res['results'] is List) {
      return (res['results'] as List)
          .map((e) => OwnerEmployeeItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<OwnerEmployeeItem> updateEmployee(
    int id, {
    String? fullName,
    String? phone,
    String? whatsapp,
    String? jobTitle,
    String? employmentStatus,
  }) async {
    final body = <String, dynamic>{
      if (fullName != null && fullName.isNotEmpty) 'full_name': fullName,
      if (phone != null) 'phone': phone,
      if (whatsapp != null) 'whatsapp': whatsapp,
      if (jobTitle != null) 'job_title': jobTitle,
      if (employmentStatus != null) 'employment_status': employmentStatus,
    };
    final res = await _apiClient.patch('/owner/employees/$id/', body: body);
    return OwnerEmployeeItem.fromJson(res as Map<String, dynamic>);
  }
}
