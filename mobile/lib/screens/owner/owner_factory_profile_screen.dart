import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../services/owner_service.dart';
import '../../validation/contact_validation.dart';

/// Owner screen: the single factory business profile.
///
/// Commercial data only (owner identity, factory location, phones). WhatsApp
/// is optional and only stored when it differs from the phone number — the
/// backend normalizes duplicates automatically.
class OwnerFactoryProfileScreen extends StatefulWidget {
  const OwnerFactoryProfileScreen({super.key});

  @override
  State<OwnerFactoryProfileScreen> createState() =>
      _OwnerFactoryProfileScreenState();
}

class _OwnerFactoryProfileScreenState extends State<OwnerFactoryProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ownerNameController = TextEditingController();
  final _factoryNameController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _whatsappController = TextEditingController();

  bool _isLoading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _ownerNameController.dispose();
    _factoryNameController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _whatsappController.dispose();
    super.dispose();
  }

  OwnerService get _service =>
      Provider.of<OwnerService>(context, listen: false);

  Future<void> _loadProfile() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final profile = await _service.getFactoryProfile();
      if (!mounted) return;
      setState(() {
        _ownerNameController.text = profile.ownerFullName;
        _factoryNameController.text = profile.factoryName;
        _addressController.text = profile.factoryAddress;
        _phoneController.text = profile.phone;
        // Identical numbers are never duplicated; empty means "same as phone".
        _whatsappController.text = profile.whatsapp;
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

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      // Sending an empty WhatsApp means "same as phone"; the backend keeps it
      // empty unless it genuinely differs from the phone number.
      await _service.saveFactoryProfile(
        ownerFullName: _ownerNameController.text.trim(),
        factoryName: _factoryNameController.text.trim(),
        factoryAddress: _addressController.text.trim(),
        phone: _phoneController.text.trim(),
        whatsapp: _whatsappController.text.trim(),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      final semantic = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('savedSuccessfully'),
            style: TextStyle(color: semantic.onSuccessContainer),
          ),
          backgroundColor: semantic.successContainer,
        ),
      );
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('factoryProfile'))),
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
                    onPressed: _loadProfile,
                    child: Text(context.tr('refresh')),
                  ),
                ],
              ),
            )
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextFormField(
                    controller: _ownerNameController,
                    decoration: InputDecoration(
                      labelText: context.tr('ownerFullName'),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final key = validatePersonNameKey(value);
                      return key == null ? null : context.tr(key);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _factoryNameController,
                    decoration: InputDecoration(
                      labelText: context.tr('factoryName'),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? context.tr('fieldRequired')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _addressController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: context.tr('factoryAddress'),
                      helperText: context.tr('factoryAddressHelp'),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? context.tr('fieldRequired')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: context.tr('factoryPhone'),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final key = validatePhoneKey(value);
                      return key == null ? null : context.tr(key);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _whatsappController,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: context.tr('whatsappOptional'),
                      helperText: context.tr('whatsappOptionalHelp'),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final key = validatePhoneKey(value, required: false);
                      return key == null ? null : context.tr(key);
                    },
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(context.tr('save')),
                  ),
                ],
              ),
            ),
    );
  }
}
