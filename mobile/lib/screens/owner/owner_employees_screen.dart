import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../models/owner_models.dart';
import '../../services/api_client.dart';
import '../../services/owner_service.dart';
import '../../validation/contact_validation.dart';
import '../../widgets/confirm_edit_dialog.dart';

/// Owner screen: operational employee info (identity, job title, phone, and
/// employment status). NO payroll data exists anywhere in this workflow.
class OwnerEmployeesScreen extends StatefulWidget {
  const OwnerEmployeesScreen({super.key});

  @override
  State<OwnerEmployeesScreen> createState() => _OwnerEmployeesScreenState();
}

class _OwnerEmployeesScreenState extends State<OwnerEmployeesScreen> {
  List<OwnerEmployeeItem>? _employees;
  String? _error;
  bool _isLoading = true;
  int? _updatingId;

  @override
  void initState() {
    super.initState();
    _fetchEmployees();
  }

  OwnerService get _service =>
      Provider.of<OwnerService>(context, listen: false);

  /// Confirms the pencil tap before opening the employee edit form.
  Future<void> _confirmThen(VoidCallback edit) async {
    if (!await confirmEdit(context)) return;
    if (!mounted) return;
    edit();
  }

  Future<void> _fetchEmployees() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final rows = await _service.getEmployees();
      if (!mounted) return;
      setState(() {
        _employees = rows;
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

  Future<void> _editEmployee(OwnerEmployeeItem employee) async {
    final phoneController = TextEditingController(text: employee.phone);
    final whatsappController = TextEditingController(text: employee.whatsapp);
    final jobTitleController = TextEditingController(text: employee.jobTitle);
    String status = employee.employmentStatus;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 16,
        ),
        child: StatefulBuilder(
          builder: (sheetContext, setSheetState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                employee.fullName,
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: jobTitleController,
                decoration: InputDecoration(
                  labelText: context.tr('jobTitle'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: context.tr('phone'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: whatsappController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: context.tr('whatsappOptional'),
                  helperText: context.tr('whatsappOptionalHelp'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: status,
                decoration: InputDecoration(
                  labelText: context.tr('employmentStatus'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'ACTIVE',
                    child: Text(context.tr('employmentActive')),
                  ),
                  DropdownMenuItem(
                    value: 'INACTIVE',
                    child: Text(context.tr('employmentInactive')),
                  ),
                ],
                onChanged: (value) =>
                    setSheetState(() => status = value ?? 'ACTIVE'),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  final key =
                      validatePhoneKey(phoneController.text) ??
                      validatePhoneKey(
                        whatsappController.text,
                        required: false,
                      );
                  if (key != null) {
                    ScaffoldMessenger.of(sheetContext).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.tr(key),
                          style: TextStyle(
                            color: sheetContext.appColors.onErrorContainer,
                          ),
                        ),
                        backgroundColor: sheetContext.appColors.errorContainer,
                      ),
                    );
                    return;
                  }
                  Navigator.of(sheetContext).pop(true);
                },
                child: Text(context.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != true) return;

    setState(() => _updatingId = employee.id);
    try {
      // Empty WhatsApp means "same as phone"; the backend stores it only when
      // it genuinely differs from the phone number.
      await _service.updateEmployee(
        employee.id,
        fullName: employee.fullName,
        phone: phoneController.text.trim(),
        whatsapp: whatsappController.text.trim(),
        jobTitle: jobTitleController.text.trim(),
        employmentStatus: status,
      );
      if (!mounted) return;
      setState(() => _updatingId = null);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _updatingId = null);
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
      setState(() => _updatingId = null);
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
    }
    await _fetchEmployees();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('employees'))),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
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
                    onPressed: _fetchEmployees,
                    child: Text(context.tr('refresh')),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _fetchEmployees,
              child: (_employees ?? []).isEmpty
                  ? ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            context.tr('noEmployees'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(10),
                      itemCount: _employees!.length,
                      itemBuilder: (context, index) {
                        final employee = _employees![index];
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              Icons.badge_outlined,
                              color: employee.accountActive
                                  ? context.appColors.success
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                            ),
                            title: Text(employee.fullName),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  employee.jobTitle.isEmpty
                                      ? context.tr('noJobTitle')
                                      : employee.jobTitle,
                                ),
                                Text(
                                  employee.employmentStatus == 'ACTIVE'
                                      ? context.tr('employmentActive')
                                      : context.tr('employmentInactive'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: employee.employmentStatus == 'ACTIVE'
                                        ? context.appColors.success
                                        : context.appColors.error,
                                  ),
                                ),
                              ],
                            ),
                            trailing: _updatingId == employee.id
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.edit_outlined, size: 20),
                            onTap: _updatingId == employee.id
                                ? null
                                : () => _confirmThen(
                                    () => _editEmployee(employee),
                                  ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}
