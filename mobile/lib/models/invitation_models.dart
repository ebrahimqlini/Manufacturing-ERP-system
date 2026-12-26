/// Owner invitation metadata as exposed by /owner/invitations/.
///
/// The raw invitation code is intentionally absent here: it is returned
/// exactly once by the create endpoint and never by listings.
class OwnerInvitationItem {
  final int id;
  final String role; // 'employee' | 'customer'
  final String status; // ACTIVE | EXPIRED | REVOKED | REDEEMED
  final String createdBy;
  final String createdAt;
  final String expiresAt;
  final String? revokedAt;
  final String? redeemedAt;
  final String? redeemedBy;

  const OwnerInvitationItem({
    required this.id,
    required this.role,
    required this.status,
    required this.createdBy,
    required this.createdAt,
    required this.expiresAt,
    required this.revokedAt,
    required this.redeemedAt,
    required this.redeemedBy,
  });

  bool get isActive => status == 'ACTIVE';
  bool get canBeRevoked => status == 'ACTIVE';

  factory OwnerInvitationItem.fromJson(Map<String, dynamic> json) {
    return OwnerInvitationItem(
      id: json['id'] as int? ?? 0,
      role: json['role'] as String? ?? '',
      status: json['status'] as String? ?? '',
      createdBy: json['created_by'] as String? ?? '',
      createdAt: json['created_at']?.toString() ?? '',
      expiresAt: json['expires_at']?.toString() ?? '',
      revokedAt: json['revoked_at']?.toString(),
      redeemedAt: json['redeemed_at']?.toString(),
      redeemedBy: json['redeemed_by']?.toString(),
    );
  }
}

/// Create-invitation response that carries the raw code for display-once.
class OwnerInvitationCode {
  final OwnerInvitationItem invitation;
  final String code;

  const OwnerInvitationCode({required this.invitation, required this.code});

  factory OwnerInvitationCode.fromJson(Map<String, dynamic> json) {
    return OwnerInvitationCode(
      invitation: OwnerInvitationItem.fromJson(json),
      code: json['code'] as String? ?? '',
    );
  }
}
