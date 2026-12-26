import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Complete application lock shown to online employee and customer sessions
/// when the factory subscription is expired or suspended.
///
/// Only sign-out (when supplied) remains available; the language selector
/// lives in Settings. No business screen, data, or mutation is reachable from
/// here. Data is never deleted by the lock, and a valid renewal restores
/// normal access.
class RoleSubscriptionLockView extends StatelessWidget {
  const RoleSubscriptionLockView({
    super.key,
    required this.messageKey,
    this.onSignOut,
  });

  /// Localized explanation for the current role.
  final String messageKey;

  /// Optional sign-out action for the locked session.
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('appName'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_outline,
                size: 56,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                context.tr('subscriptionLockedTitle'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(context.tr(messageKey), textAlign: TextAlign.center),
              if (onSignOut != null) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: onSignOut,
                  child: Text(context.tr('signOut')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
