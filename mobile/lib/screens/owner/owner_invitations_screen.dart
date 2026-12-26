import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../models/invitation_models.dart';
import '../../services/api_client.dart';
import '../../services/owner_service.dart';

/// Owner screen: issue, review, and revoke account invitations.
///
/// The raw invitation code is shown exactly once (at creation) with a copy
/// action for WhatsApp sharing; listings never contain raw codes.
class OwnerInvitationsScreen extends StatefulWidget {
  const OwnerInvitationsScreen({super.key});

  @override
  State<OwnerInvitationsScreen> createState() => _OwnerInvitationsScreenState();
}

class _OwnerInvitationsScreenState extends State<OwnerInvitationsScreen> {
  List<OwnerInvitationItem>? _invitations;
  String? _error;
  bool _isLoading = true;
  bool _creating = false;
  int? _revokingId;

  @override
  void initState() {
    super.initState();
    _fetchInvitations();
  }

  OwnerService get _service =>
      Provider.of<OwnerService>(context, listen: false);

  Future<void> _fetchInvitations() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final rows = await _service.getInvitations();
      if (!mounted) return;
      setState(() {
        _invitations = rows;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '${context.tr('error')} ($e)';
        _isLoading = false;
      });
    }
  }

  Future<void> _createInvitation() async {
    final selectedRole = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('invitationRole')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.maxFinite,
              child: ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: Text(context.tr('inviteEmployeeRole')),
                onTap: () => Navigator.of(dialogContext).pop('employee'),
              ),
            ),
            SizedBox(
              width: double.maxFinite,
              child: ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text(context.tr('inviteCustomerRole')),
                onTap: () => Navigator.of(dialogContext).pop('customer'),
              ),
            ),
          ],
        ),
      ),
    );
    if (selectedRole == null) return;

    setState(() => _creating = true);
    try {
      final invitationCode = await _service.createInvitation(
        role: selectedRole,
      );
      if (!mounted) return;
      setState(() {
        _creating = false;
        _invitations ??= [invitationCode.invitation];
      });
      await _fetchInvitations(); // refresh statuses from the server
      if (!mounted) return;
      _showCodeOnceDialog(invitationCode.code, selectedRole);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.message,
            style: TextStyle(color: semantic.onErrorContainer),
          ),
          backgroundColor: semantic.errorContainer,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.tr('registerFailed')}: $e',
            style: TextStyle(color: semantic.onErrorContainer),
          ),
          backgroundColor: semantic.errorContainer,
        ),
      );
    }
  }

  void _showCodeOnceDialog(String code, String role) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.verified_outlined,
              color: dialogContext.appColors.success,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${_roleLabel(role)} - ${context.tr('invitationCreated')}',
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: dialogContext.appColors.infoContainer,
                border: Border.all(
                  color: dialogContext.appColors.info.withValues(alpha: 0.4),
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                code,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                  color: dialogContext.appColors.onInfoContainer,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              context.tr('invitationCodeOnce'),
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              icon: const Icon(Icons.copy),
              label: Text(context.tr('copy')),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text(dialogContext.tr('copied'))),
                  );
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.tr('close')),
          ),
        ],
      ),
    );
  }

  Future<void> _revoke(OwnerInvitationItem invitation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('revokeConfirmTitle')),
        content: Text(context.tr('revokeConfirmBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: dialogContext.appColors.error,
              foregroundColor: dialogContext.appColors.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('revoke')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _revokingId = invitation.id);
    try {
      await _service.revokeInvitation(invitation.id);
      if (!mounted) return;
      await _fetchInvitations();
      if (!mounted) return;
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('revokeSuccess'),
            style: TextStyle(color: semantic.onSuccessContainer),
          ),
          backgroundColor: semantic.successContainer,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.message,
            style: TextStyle(color: semantic.onErrorContainer),
          ),
          backgroundColor: semantic.errorContainer,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.tr('error')} ($e)',
            style: TextStyle(color: semantic.onErrorContainer),
          ),
          backgroundColor: semantic.errorContainer,
        ),
      );
    } finally {
      if (mounted) setState(() => _revokingId = null);
    }
  }

  Color _statusContainerColor(String status) {
    final semantic = context.appColors;
    switch (status) {
      case 'ACTIVE':
        return semantic.successContainer;
      case 'REDEEMED':
        return semantic.infoContainer;
      case 'REVOKED':
        return semantic.errorContainer;
      default:
        return semantic.warningContainer;
    }
  }

  Color _statusColor(String status) {
    final semantic = context.appColors;
    switch (status) {
      case 'ACTIVE':
        return semantic.onSuccessContainer;
      case 'REDEEMED':
        return semantic.onInfoContainer;
      case 'REVOKED':
        return semantic.onErrorContainer;
      default:
        return semantic.onWarningContainer;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'ACTIVE':
        return context.tr('statusActive');
      case 'REDEEMED':
        return context.tr('statusRedeemed');
      case 'REVOKED':
        return context.tr('statusRevoked');
      default:
        return context.tr('statusExpired');
    }
  }

  String _roleLabel(String role) {
    return role == 'customer'
        ? context.tr('roleInviteCustomer')
        : context.tr('roleInviteEmployee');
  }

  IconData _roleIcon(String role) {
    return role == 'customer'
        ? Icons.storefront_outlined
        : Icons.badge_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('invitations'))),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'invitation-create',
        onPressed: _creating ? null : _createInvitation,
        icon: _creating
            ? SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.onPrimary,
                ),
              )
            : const Icon(Icons.card_giftcard_outlined),
        label: Text(context.tr('createInvitation')),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: context.appColors.error,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _fetchInvitations,
                      child: Text(context.tr('refresh')),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(onRefresh: _fetchInvitations, child: _buildList()),
    );
  }

  Widget _buildList() {
    final invitations = _invitations ?? const <OwnerInvitationItem>[];
    if (invitations.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.card_giftcard_outlined,
                  size: 48,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  context.tr('invitationsSubtitle'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: invitations.length,
      padding: const EdgeInsets.only(bottom: 88),
      itemBuilder: (itemContext, index) {
        final invitation = invitations[index];
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: ListTile(
            leading: Icon(_roleIcon(invitation.role)),
            title: Text(_roleLabel(invitation.role)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${context.tr('createdBy')}: ${invitation.createdBy}'),
                Text('${context.tr('expiresAt')}: ${invitation.expiresAt}'),
                if (invitation.redeemedBy != null)
                  Text('${context.tr('usedBy')}: ${invitation.redeemedBy}'),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _statusContainerColor(invitation.status),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _statusLabel(invitation.status),
                    style: TextStyle(
                      color: _statusColor(invitation.status),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (invitation.canBeRevoked)
                  (_revokingId == invitation.id)
                      ? const Padding(
                          padding: EdgeInsetsDirectional.only(start: 8),
                          child: SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          icon: Icon(
                            Icons.block,
                            color: context.appColors.error,
                          ),
                          tooltip: context.tr('revoke'),
                          onPressed: () => _revoke(invitation),
                        ),
              ],
            ),
          ),
        );
      },
    );
  }
}
