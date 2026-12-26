import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/admin_provider.dart';
import '../../services/clock.dart';
import '../../validation/contact_validation.dart';

class AdminCreateAccountScreen extends StatefulWidget {
  const AdminCreateAccountScreen({super.key});

  @override
  State<AdminCreateAccountScreen> createState() =>
      _AdminCreateAccountScreenState();
}

class _AdminCreateAccountScreenState extends State<AdminCreateAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ownerController = TextEditingController();
  final _emailController = TextEditingController();
  final _factoryController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  DateTime _start = utcDateOnly(DateTime.now());
  DateTime _end = utcDateOnly(DateTime.now()).add(const Duration(days: 30));
  bool _busy = false;

  @override
  void dispose() {
    _ownerController.dispose();
    _emailController.dispose();
    _factoryController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final initial = start ? _start : _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _start = utcDateOnly(picked);
        if (_end.isBefore(_start)) _end = _start;
      } else {
        _end = utcDateOnly(picked);
      }
    });
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    if (_passwordController.text != _confirmController.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('passwordsDoNotMatch'))),
      );
      return;
    }
    if (_end.isBefore(_start)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('subscriptionEnd'))));
      return;
    }
    setState(() => _busy = true);
    final created = await context.read<AdminProvider>().createAccount(
      ownerName: _ownerController.text,
      ownerEmail: _emailController.text,
      factoryName: _factoryController.text,
      initialPassword: _passwordController.text,
      subscriptionStart: _start,
      subscriptionEnd: _end,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!created) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.tr('accountCreated'))));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<AdminProvider>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('createAccount'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('activationPreview'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _ownerController,
                decoration: InputDecoration(
                  labelText: context.tr('ownerName'),
                  prefixIcon: const Icon(Icons.person_outline),
                ),
                validator: (value) {
                  final key = validatePersonNameKey(value);
                  return key == null ? null : context.tr(key);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: context.tr('emailAddress'),
                  prefixIcon: const Icon(Icons.email_outlined),
                ),
                validator: (value) {
                  if (value == null ||
                      !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                          .hasMatch(value.trim())) {
                    return context.tr('emailAddress');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _factoryController,
                decoration: InputDecoration(
                  labelText: context.tr('factoryName'),
                  prefixIcon: const Icon(Icons.factory_outlined),
                ),
                validator: _required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: context.tr('initialPassword'),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off
                          : Icons.visibility,
                    ),
                    onPressed: () => setState(() {
                      _obscurePassword = !_obscurePassword;
                    }),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.length < 8) {
                    return context.tr('initialPassword');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirmController,
                obscureText: _obscureConfirm,
                decoration: InputDecoration(
                  labelText: context.tr('confirmPassword'),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureConfirm ? Icons.visibility_off : Icons.visibility,
                    ),
                    onPressed: () => setState(() {
                      _obscureConfirm = !_obscureConfirm;
                    }),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return context.tr('confirmPassword');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(start: true),
                      icon: const Icon(Icons.event, size: 18),
                      label: Text(
                        '${context.tr('subscriptionStart')}\n'
                        '${formatDateOnly(_start)}',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(start: false),
                      icon: const Icon(Icons.event_available, size: 18),
                      label: Text(
                        '${context.tr('subscriptionEnd')}\n'
                        '${formatDateOnly(_end)}',
                      ),
                    ),
                  ),
                ],
              ),
              if (admin.error != null) ...[
                const SizedBox(height: 12),
                Text(
                  admin.error!,
                  style: TextStyle(color: context.appColors.error),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _busy || admin.isLoading ? null : _create,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.person_add_alt_1),
                label: Text(context.tr('createAccount')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _required(String? value) {
    if (value == null || value.trim().isEmpty) return context.tr('required');
    return null;
  }
}
