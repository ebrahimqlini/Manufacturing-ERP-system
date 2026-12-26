import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// Maps platform-administration exception codes to localized user text.
String adminErrorText(
  BuildContext context, {
  required String? code,
  required String? message,
}) {
  switch (code) {
    case 'issuer_not_configured':
      return context.tr('issuerNotConfigured');
    case 'device_is_factory':
      return context.tr('deviceIsFactory');
    case 'missing_signing_key':
      return context.tr('adminSigningKey');
    case 'issuer_mismatch':
      return context.tr('adminSigningKeyMismatch');
    case 'missing_username':
      return context.tr('adminUsername');
    case 'username_taken':
      return context.tr('adminUsernameTaken');
    case 'username_mismatch':
      return context.tr('adminUsernameMismatch');
    case 'weak_passphrase':
      return context.tr('adminPassphraseTooShort');
    case 'invalid_passphrase':
      return context.tr('adminInvalidPassphrase');
    case 'admin_not_provisioned':
      return context.tr('adminNotProvisioned');
    default:
      return message ?? '';
  }
}
