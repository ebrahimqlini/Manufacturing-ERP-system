import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../models/customer_models.dart';
import '../../services/api_client.dart';
import '../../services/customer_service.dart';
import '../../validation/contact_validation.dart';
import '../../widgets/confirm_edit_dialog.dart';

/// Customer screen: manage this account's own commercial delivery destinations
/// (branches/warehouses). Each destination is a structured business address;
/// historical orders keep their own destination snapshots.
class CustomerDeliveryLocationsScreen extends StatefulWidget {
  const CustomerDeliveryLocationsScreen({super.key});

  @override
  State<CustomerDeliveryLocationsScreen> createState() =>
      _CustomerDeliveryLocationsScreenState();
}

class _CustomerDeliveryLocationsScreenState
    extends State<CustomerDeliveryLocationsScreen> {
  List<CustomerDeliveryLocation>? _locations;
  String? _error;
  bool _isLoading = true;
  bool _saving = false;
  int? _busyId;

  @override
  void initState() {
    super.initState();
    _fetchLocations();
  }

  CustomerService get _service =>
      Provider.of<CustomerService>(context, listen: false);

  /// Confirms the pencil tap before opening the address form.
  Future<void> _confirmThen(VoidCallback edit) async {
    if (!await confirmEdit(context)) return;
    if (!mounted) return;
    edit();
  }

  Future<void> _fetchLocations() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final rows = await _service.getDeliveryLocations();
      if (!mounted) return;
      setState(() {
        _locations = rows;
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

  Future<void> _openLocationForm([CustomerDeliveryLocation? existing]) async {
    final isEdit = existing != null;
    final nameController = TextEditingController(text: existing?.name ?? '');
    final governorateController = TextEditingController(
      text: existing?.governorate ?? '',
    );
    final districtController = TextEditingController(
      text: existing?.district ?? '',
    );
    final streetController = TextEditingController(
      text: existing?.streetBuilding ?? '',
    );
    final phoneController = TextEditingController(
      text: existing?.deliveryPhone ?? '',
    );
    final notesController = TextEditingController(text: existing?.notes ?? '');
    final formKey = GlobalKey<FormState>();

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
        child: Form(
          key: formKey,
          child: ListView(
            shrinkWrap: true,
            children: [
              TextFormField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: context.tr('locationName'),
                  helperText: context.tr('locationNameHelp'),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) => (value == null || value.trim().isEmpty)
                    ? context.tr('fieldRequired')
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: governorateController,
                decoration: InputDecoration(
                  labelText: context.tr('governorate'),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) => (value == null || value.trim().isEmpty)
                    ? context.tr('fieldRequired')
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: districtController,
                decoration: InputDecoration(
                  labelText: context.tr('district'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: streetController,
                decoration: InputDecoration(
                  labelText: context.tr('streetBuilding'),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) => (value == null || value.trim().isEmpty)
                    ? context.tr('fieldRequired')
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: context.tr('deliveryPhone'),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) {
                  final key = validatePhoneKey(value, required: false);
                  return key == null ? null : context.tr(key);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: notesController,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: context.tr('deliveryNotes'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.of(sheetContext).pop(true);
                  }
                },
                child: Text(context.tr(isEdit ? 'save' : 'add')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != true) return;

    setState(() => _saving = true);
    try {
      if (isEdit) {
        await _service.updateDeliveryLocation(
          CustomerDeliveryLocation(
            id: existing.id,
            name: nameController.text.trim(),
            governorate: governorateController.text.trim(),
            district: districtController.text.trim(),
            streetBuilding: streetController.text.trim(),
            deliveryPhone: phoneController.text.trim(),
            notes: notesController.text.trim(),
            active: existing.active,
          ),
        );
      } else {
        await _service.createDeliveryLocation(
          nameController.text.trim(),
          governorate: governorateController.text.trim(),
          district: districtController.text.trim(),
          streetBuilding: streetController.text.trim(),
          deliveryPhone: phoneController.text.trim(),
          notes: notesController.text.trim(),
        );
      }
      if (!mounted) return;
      setState(() => _saving = false);
      await _fetchLocations();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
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
      setState(() => _saving = false);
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
  }

  Future<void> _toggleActive(CustomerDeliveryLocation location) async {
    setState(() => _busyId = location.id);
    try {
      await _service.updateDeliveryLocationStatus(
        location,
        active: !location.active,
      );
      if (!mounted) return;
      setState(() => _busyId = null);
      await _fetchLocations();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busyId = null);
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
      setState(() => _busyId = null);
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
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('deliveryLocations'))),
      floatingActionButton: _saving
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openLocationForm(),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(context.tr('addDeliveryLocation')),
            ),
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
                    onPressed: _fetchLocations,
                    child: Text(context.tr('refresh')),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _fetchLocations,
              child: (_locations ?? []).isEmpty
                  ? ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            context.tr('noDeliveryLocations'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 80),
                      itemCount: _locations!.length,
                      itemBuilder: (context, index) {
                        final location = _locations![index];
                        return _LocationCard(
                          location: location,
                          busy: _busyId == location.id,
                          onToggle: () => _toggleActive(location),
                          onEdit: _saving
                              ? null
                              : () => _confirmThen(
                                  () => _openLocationForm(location),
                                ),
                        );
                      },
                    ),
            ),
    );
  }
}

class _LocationCard extends StatelessWidget {
  final CustomerDeliveryLocation location;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback? onEdit;

  const _LocationCard({
    required this.location,
    required this.busy,
    required this.onToggle,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(
          location.active
              ? Icons.location_on_outlined
              : Icons.location_off_outlined,
          color: location.active
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        title: Text(
          location.name,
          style: location.active
              ? null
              : const TextStyle(decoration: TextDecoration.lineThrough),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                location.governorate,
                if (location.district.isNotEmpty) location.district,
              ].join(' — '),
            ),
            Text(location.streetBuilding),
            if (location.deliveryPhone.isNotEmpty)
              Text(
                '${context.tr('deliveryPhone')}: ${location.deliveryPhone}',
                style: const TextStyle(fontSize: 12),
              ),
            if (location.notes.isNotEmpty)
              Text(
                location.notes,
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                ),
              ),
            if (!location.active)
              Text(
                context.tr('locationInactive'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
          ],
        ),
        trailing: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onEdit != null)
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: context.tr('editDeliveryLocation'),
                      onPressed: onEdit,
                    ),
                  IconButton(
                    icon: Icon(
                      location.active
                          ? Icons.toggle_on_outlined
                          : Icons.toggle_off_outlined,
                      size: 28,
                    ),
                    tooltip: location.active
                        ? context.tr('deactivate')
                        : context.tr('activate'),
                    onPressed: onToggle,
                  ),
                ],
              ),
      ),
    );
  }
}
