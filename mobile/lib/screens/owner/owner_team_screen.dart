import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/local_identity_service.dart';
import '../../services/local_permissions.dart';

/// Owner screen for local employees, customers, permissions, and invitations.
///
/// The screen never implements authentication or permission rules itself: it
/// calls [LocalIdentityService], which enforces `identity.manage` and the
/// assignable-permission allowlists.
class OwnerTeamScreen extends StatefulWidget {
  const OwnerTeamScreen({super.key});

  @override
  State<OwnerTeamScreen> createState() => _OwnerTeamScreenState();
}

class _OwnerTeamScreenState extends State<OwnerTeamScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<LocalPrincipalSummary> _principals = const [];
  List<LocalInvitation> _invitations = const [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  LocalIdentityService get _service => context.read<LocalIdentityService>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _service.principals(),
        _service.invitations(),
      ]);
      if (!mounted) return;
      setState(() {
        _principals = results[0] as List<LocalPrincipalSummary>;
        _invitations = results[1] as List<LocalInvitation>;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = localizedError(context, error);
        _loading = false;
      });
    }
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: error
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: error
            ? semantic.errorContainer
            : semantic.successContainer,
      ),
    );
  }

  Future<void> _createInvitation() async {
    final role = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(context.tr('invitationRole')),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop('EMPLOYEE'),
            child: ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(context.tr('createEmployeeInvitation')),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop('CUSTOMER'),
            child: ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: Text(context.tr('createCustomerInvitation')),
            ),
          ),
        ],
      ),
    );
    if (role == null) return;
    if (!mounted) return;
    var permissions = <String>[];
    if (role == 'EMPLOYEE') {
      final selected = await _selectPermissions(
        title: context.tr('employeePermissions'),
        selected: const [],
      );
      if (selected == null || selected.isEmpty) return;
      permissions = selected;
    }
    setState(() => _busy = true);
    try {
      final invitation = await _service.createInvitation(
        role: role,
        permissions: permissions,
      );
      await _load();
      if (!mounted) return;
      await _showCode(invitation);
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<String>?> _selectPermissions({
    required String title,
    required List<String> selected,
  }) {
    final chosen = selected.toSet();
    return showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: LocalPermissions.employeeAssignable
                  .map(
                    (code) => CheckboxListTile(
                      value: chosen.contains(code),
                      title: Text(permissionLabel(context, code)),
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          chosen.add(code);
                        } else {
                          chosen.remove(code);
                        }
                      }),
                    ),
                  )
                  .toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: chosen.isEmpty
                  ? null
                  : () => Navigator.of(dialogContext).pop(chosen.toList()),
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCode(LocalInvitation invitation) async {
    final code = invitation.code;
    if (code == null) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('invitationCreated')),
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
              child: SelectableText(
                code,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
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
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(content: Text(dialogContext.tr('copied'))),
                );
              }
            },
            icon: const Icon(Icons.copy),
            label: Text(context.tr('copy')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.tr('close')),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleActive(LocalPrincipalSummary principal) async {
    final activate = !principal.active;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          context.tr(activate ? 'activateAccount' : 'deactivateAccount'),
        ),
        content: Text(
          context.tr(
            activate ? 'activateAccountConfirm' : 'deactivateAccountConfirm',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              context.tr(activate ? 'activateAccount' : 'deactivateAccount'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _service.setPrincipalActive(
        principalId: principal.id,
        active: activate,
      );
      if (!mounted) return;
      _message(
        context.tr(
          activate ? 'accountActivatedMessage' : 'accountDeactivatedMessage',
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    }
  }

  Future<void> _editPermissions(LocalPrincipalSummary principal) async {
    final selected = await _selectPermissions(
      title: context.tr('employeePermissions'),
      selected: principal.permissions,
    );
    if (selected == null) return;
    try {
      await _service.updatePrincipalPermissions(
        principalId: principal.id,
        permissions: selected,
      );
      if (!mounted) return;
      _message(context.tr('permissionsUpdated'));
      await _load();
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    }
  }

  Future<void> _revoke(LocalInvitation invitation) async {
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
          FilledButton(
            style: FilledButton.styleFrom(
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
    try {
      await _service.revokeInvitation(invitation.id);
      if (!mounted) return;
      _message(context.tr('revokeSuccess'));
      await _load();
    } catch (error) {
      if (!mounted) return;
      _message(localizedError(context, error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('ownerTeam')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: context.tr('accounts')),
            Tab(text: context.tr('invitations')),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'owner-team-invite',
        onPressed: _busy ? null : _createInvitation,
        icon: const Icon(Icons.card_giftcard_outlined),
        label: Text(context.tr('createInvitation')),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: context.appColors.error,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(context.tr('refresh')),
                    ),
                  ],
                ),
              ),
            )
          : TabBarView(
              controller: _tabs,
              children: [_accounts(), _invitationsList()],
            ),
    );
  }

  Widget _accounts() {
    if (_principals.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(context.tr('noTeamMembers'), textAlign: TextAlign.center),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: _principals.length,
        itemBuilder: (context, index) {
          final principal = _principals[index];
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        principal.isCustomer
                            ? Icons.storefront_outlined
                            : Icons.badge_outlined,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          principal.subject,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Chip(
                        label: Text(
                          context.tr(
                            principal.active
                                ? 'accountActive'
                                : 'accountInactive',
                          ),
                          style: TextStyle(
                            color: principal.active
                                ? context.appColors.onSuccessContainer
                                : context.appColors.onErrorContainer,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: principal.active
                            ? context.appColors.successContainer
                            : context.appColors.errorContainer,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(
                      principal.isCustomer ? 'roleCustomer' : 'roleEmployee',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (principal.isCustomer)
                    Text(
                      context.tr('customerPermissionsNote'),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: principal.permissions
                          .map(
                            (code) => Chip(
                              label: Text(permissionLabel(context, code)),
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                          .toList(),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (principal.isEmployee)
                        TextButton.icon(
                          onPressed: () => _editPermissions(principal),
                          icon: const Icon(Icons.tune),
                          label: Text(context.tr('editPermissions')),
                        ),
                      TextButton.icon(
                        onPressed: () => _toggleActive(principal),
                        icon: Icon(
                          principal.active
                              ? Icons.block
                              : Icons.check_circle_outline,
                        ),
                        label: Text(
                          context.tr(
                            principal.active
                                ? 'deactivateAccount'
                                : 'activateAccount',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _invitationsList() {
    if (_invitations.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(context.tr('noInvitations'), textAlign: TextAlign.center),
          ],
        ),
      );
    }
    final now = DateTime.now();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: _invitations.length,
        itemBuilder: (context, index) {
          final invitation = _invitations[index];
          final expired = invitation.isExpiredAt(now);
          final status = expired ? 'EXPIRED' : invitation.status;
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: ListTile(
              leading: Icon(
                invitation.role == 'CUSTOMER'
                    ? Icons.storefront_outlined
                    : Icons.badge_outlined,
              ),
              title: Text(
                context.tr(
                  invitation.role == 'CUSTOMER'
                      ? 'inviteCustomerRole'
                      : 'inviteEmployeeRole',
                ),
              ),
              subtitle: Text(
                '${context.tr('created')}: ${_formatDate(invitation.createdAt)}\n'
                '${context.tr('expiresAt')}: ${_formatDate(invitation.expiresAt)}',
              ),
              isThreeLine: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Chip(
                    label: Text(
                      context.tr(
                        status == 'ACTIVE'
                            ? 'statusActive'
                            : status == 'REDEEMED'
                            ? 'statusRedeemed'
                            : status == 'REVOKED'
                            ? 'statusRevoked'
                            : 'statusExpired',
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  if (invitation.status == 'ACTIVE' && !expired)
                    IconButton(
                      tooltip: context.tr('revoke'),
                      icon: Icon(
                        Icons.block,
                        color: context.appColors.error,
                      ),
                      onPressed: () => _revoke(invitation),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatDate(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }
}
