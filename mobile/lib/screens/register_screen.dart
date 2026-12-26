import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../validation/contact_validation.dart';
import 'customer/customer_home_screen.dart';
import 'login_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _DeliveryLocationFields {
  final name = TextEditingController();
  final governorate = TextEditingController();
  final district = TextEditingController();
  final streetBuilding = TextEditingController();
  final deliveryPhone = TextEditingController();
  final notes = TextEditingController();

  void dispose() {
    name.dispose();
    governorate.dispose();
    district.dispose();
    streetBuilding.dispose();
    deliveryPhone.dispose();
    notes.dispose();
  }

  Map<String, dynamic> toJson() => {
    'name': name.text.trim(),
    'governorate': governorate.text.trim(),
    'street_building': streetBuilding.text.trim(),
    if (district.text.trim().isNotEmpty) 'district': district.text.trim(),
    if (deliveryPhone.text.trim().isNotEmpty)
      'delivery_phone': deliveryPhone.text.trim(),
    if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
  };
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _customerNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _whatsappController = TextEditingController();
  final _emailController = TextEditingController();
  final List<_DeliveryLocationFields> _locations = [_DeliveryLocationFields()];
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _customerNameController.dispose();
    _phoneController.dispose();
    _whatsappController.dispose();
    _emailController.dispose();
    for (final location in _locations) {
      location.dispose();
    }
    super.dispose();
  }

  String? _validateRequired(String? value, String message) {
    if (value == null || value.trim().isEmpty) return message;
    return null;
  }

  String? _validatePhone(String? value, {required bool required}) {
    final key = validatePhoneKey(value, required: required);
    return key == null ? null : context.tr(key);
  }

  String? _validateCustomerName(String? value) {
    if (value == null || value.trim().isEmpty) {
      return context.tr('customerNameArRequired');
    }
    final key = validatePersonNameKey(value);
    return key == null ? null : context.tr(key);
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return null;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return context.tr('emailInvalid');
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return context.tr('passwordRequired');
    if (value.length < 8) return context.tr('passwordTooShort');
    return null;
  }

  String? _validateConfirm(String? value) {
    if (value == null || value.isEmpty) return context.tr('passwordRequired');
    if (value != _passwordController.text) {
      return context.tr('passwordsDoNotMatch');
    }
    return null;
  }

  String? _validateAddressRequired(String? value) =>
      _validateRequired(value, context.tr('requiredField'));

  void _addLocation() {
    setState(() => _locations.add(_DeliveryLocationFields()));
  }

  void _removeLocation(int index) {
    final removed = _locations.removeAt(index);
    removed.dispose();
    setState(() {});
  }

  Future<void> _handleRegister() async {
    if (_locations.isEmpty || !_formKey.currentState!.validate()) return;

    setState(() {
      _submitting = true;
      _error = null;
    });

    final fields = <String, dynamic>{
      'username': _usernameController.text.trim(),
      'password': _passwordController.text,
      'customer_name_ar': _customerNameController.text.trim(),
      'phone': _phoneController.text.trim(),
      if (_whatsappController.text.trim().isNotEmpty &&
          _whatsappController.text.trim() != _phoneController.text.trim())
        'whatsapp': _whatsappController.text.trim(),
      if (_emailController.text.trim().isNotEmpty)
        'email': _emailController.text.trim(),
      'delivery_locations': _locations
          .map((location) => location.toJson())
          .toList(),
    };

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final success = await auth.register(fields);

    if (!mounted) return;
    setState(() => _submitting = false);

    if (success && auth.currentUser != null) {
      if (auth.currentUser!.role == UserRole.customer) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const CustomerHomeScreen()),
        );
      } else {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    } else {
      setState(() => _error = auth.errorMessage);
    }
  }

  Widget _textField({
    required TextEditingController controller,
    required String label,
    required String? Function(String?) validator,
    TextInputType? keyboardType,
    int? maxLength,
    int maxLines = 1,
    TextInputAction textInputAction = TextInputAction.next,
    IconData? icon,
    bool obscureText = false,
  }) {
    return TextFormField(
      controller: controller,
      enabled: !_submitting,
      keyboardType: keyboardType,
      maxLength: maxLength,
      maxLines: maxLines,
      obscureText: obscureText,
      textInputAction: textInputAction,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: icon == null ? null : Icon(icon),
        counterText: maxLength == null ? null : '',
      ),
      validator: validator,
    );
  }

  Widget _buildLocationForm(int index) {
    final location = _locations[index];
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('deliveryLocation'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (_locations.length > 1)
                  IconButton(
                    tooltip: context.tr('removeAddress'),
                    onPressed: _submitting
                        ? null
                        : () => _removeLocation(index),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            _textField(
              controller: location.name,
              label: context.tr('locationName'),
              validator: _validateAddressRequired,
              maxLength: 180,
            ),
            const SizedBox(height: 12),
            _textField(
              controller: location.governorate,
              label: context.tr('governorate'),
              validator: _validateAddressRequired,
              maxLength: 100,
            ),
            const SizedBox(height: 12),
            _textField(
              controller: location.district,
              label: context.tr('district'),
              validator: (_) => null,
              maxLength: 100,
            ),
            const SizedBox(height: 12),
            _textField(
              controller: location.streetBuilding,
              label: context.tr('streetBuilding'),
              validator: _validateAddressRequired,
              maxLength: 255,
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            _textField(
              controller: location.deliveryPhone,
              label: context.tr('deliveryPhone'),
              validator: (value) => _validatePhone(value, required: false),
              keyboardType: TextInputType.phone,
              maxLength: 40,
            ),
            const SizedBox(height: 12),
            _textField(
              controller: location.notes,
              label: context.tr('deliveryNotes'),
              validator: (_) => null,
              maxLength: 500,
              maxLines: 2,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('register')), actions: []),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr('registerSubtitle'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        border: Border.all(
                          color: colors.error.withValues(alpha: 0.45),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${context.tr('registerFailed')}: $_error',
                        style: TextStyle(
                          color: colors.onErrorContainer,
                          fontSize: 13,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  _textField(
                    controller: _usernameController,
                    label: context.tr('username'),
                    validator: (value) => _validateRequired(
                      value,
                      context.tr('usernameRequired'),
                    ),
                    icon: Icons.person_outline,
                  ),
                  const SizedBox(height: 16),
                  _textField(
                    controller: _passwordController,
                    label: context.tr('password'),
                    validator: _validatePassword,
                    icon: Icons.lock_outline,
                    obscureText: true,
                  ),
                  const SizedBox(height: 16),
                  _textField(
                    controller: _confirmPasswordController,
                    label: context.tr('confirmPassword'),
                    validator: _validateConfirm,
                    icon: Icons.lock_outline,
                    obscureText: true,
                  ),
                  const SizedBox(height: 16),
                  _textField(
                    controller: _customerNameController,
                    label: context.tr('customerNameAr'),
                    validator: _validateCustomerName,
                    maxLength: 180,
                    icon: Icons.storefront_outlined,
                  ),
                  const SizedBox(height: 16),
                  _textField(
                    controller: _phoneController,
                    label: context.tr('phone'),
                    validator: (value) => _validatePhone(value, required: true),
                    keyboardType: TextInputType.phone,
                    maxLength: 40,
                    icon: Icons.phone_outlined,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 12),
                    child: Text(
                      context.tr('whatsappDefaultHelp'),
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  _textField(
                    controller: _whatsappController,
                    label: context.tr('whatsappSeparate'),
                    validator: (value) =>
                        _validatePhone(value, required: false),
                    keyboardType: TextInputType.phone,
                    maxLength: 40,
                    icon: Icons.chat_outlined,
                  ),
                  const SizedBox(height: 8),
                  _textField(
                    controller: _emailController,
                    label: context.tr('emailOptional'),
                    validator: _validateEmail,
                    keyboardType: TextInputType.emailAddress,
                    maxLength: 254,
                    icon: Icons.email_outlined,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('deliveryLocations'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _submitting ? null : _addLocation,
                        icon: const Icon(Icons.add),
                        label: Text(context.tr('addAddress')),
                      ),
                    ],
                  ),
                  for (var index = 0; index < _locations.length; index++)
                    _buildLocationForm(index),
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: _submitting ? null : _handleRegister,
                    child: _submitting
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colors.onPrimary,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(context.tr('registering')),
                            ],
                          )
                        : Text(context.tr('register')),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _submitting
                        ? null
                        : () {
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                builder: (_) => const LoginScreen(),
                              ),
                            );
                          },
                    child: Text(context.tr('loginInstead')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
