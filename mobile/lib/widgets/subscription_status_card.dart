import 'package:flutter/material.dart';

import '../config/design_tokens.dart';
import '../config/entitlement_config.dart';
import '../data/account_models.dart';
import '../l10n/app_localizations.dart';
import '../services/subscription_policy.dart';

Color subscriptionStateColor(
  SubscriptionState state,
  AppSemanticColors colors,
) {
  switch (state) {
    case SubscriptionState.active:
      return colors.success;
    case SubscriptionState.expired:
      return colors.error;
    case SubscriptionState.suspended:
      return colors.warning;
    case SubscriptionState.pendingActivation:
    case SubscriptionState.pendingStart:
    case SubscriptionState.noEntitlement:
      return colors.info;
  }
}

Color subscriptionStateContainerColor(
  SubscriptionState state,
  AppSemanticColors colors,
) {
  switch (state) {
    case SubscriptionState.active:
      return colors.successContainer;
    case SubscriptionState.expired:
      return colors.errorContainer;
    case SubscriptionState.suspended:
      return colors.warningContainer;
    case SubscriptionState.pendingActivation:
    case SubscriptionState.pendingStart:
    case SubscriptionState.noEntitlement:
      return colors.infoContainer;
  }
}

/// Status ink readable on the matching [subscriptionStateContainerColor].
Color subscriptionStateInk(
  SubscriptionState state,
  AppSemanticColors colors,
) {
  switch (state) {
    case SubscriptionState.active:
      return colors.onSuccessContainer;
    case SubscriptionState.expired:
      return colors.onErrorContainer;
    case SubscriptionState.suspended:
      return colors.onWarningContainer;
    case SubscriptionState.pendingActivation:
    case SubscriptionState.pendingStart:
    case SubscriptionState.noEntitlement:
      return colors.onInfoContainer;
  }
}

IconData subscriptionStateIcon(SubscriptionState state) {
  switch (state) {
    case SubscriptionState.active:
      return Icons.check_circle_outline;
    case SubscriptionState.expired:
      return Icons.event_busy_outlined;
    case SubscriptionState.suspended:
      return Icons.pause_circle_outline;
    case SubscriptionState.pendingActivation:
    case SubscriptionState.pendingStart:
    case SubscriptionState.noEntitlement:
      return Icons.hourglass_empty;
  }
}

class SubscriptionStatusCard extends StatelessWidget {
  const SubscriptionStatusCard({
    super.key,
    required this.state,
    required this.startDate,
    required this.endDate,
    required this.lastVerifiedAt,
    required this.revision,
    this.daysRemaining,
    this.clockBackwardSuspected = false,
    this.onManage,
  });

  final SubscriptionState state;
  final DateTime startDate;
  final DateTime endDate;
  final DateTime lastVerifiedAt;
  final int revision;
  final int? daysRemaining;
  final bool clockBackwardSuspected;
  final VoidCallback? onManage;

  String _titleKey(BuildContext context) {
    if (state == SubscriptionState.active &&
        daysRemaining != null &&
        daysRemaining! < 0) {
      return 'subscriptionInGrace';
    }
    return subscriptionStateKey(state);
  }

  String _message(BuildContext context) {
    if (state == SubscriptionState.active &&
        daysRemaining != null &&
        daysRemaining! < 0) {
      return context.tr('subscriptionGraceMessage');
    }
    switch (state) {
      case SubscriptionState.active:
        return context.tr('subscriptionActiveMessage');
      case SubscriptionState.expired:
        return context.tr('subscriptionExpiredMessage');
      case SubscriptionState.suspended:
        return context.tr('subscriptionSuspendedMessage');
      case SubscriptionState.pendingActivation:
      case SubscriptionState.pendingStart:
      case SubscriptionState.noEntitlement:
        return context.tr('noEntitlementMessage');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final semantic = context.appColors;
    final inGrace =
        state == SubscriptionState.active &&
        daysRemaining != null &&
        daysRemaining! < 0;
    final graceDaysLeft = inGrace
        ? EntitlementConfig.offlineGraceDays + 1 + daysRemaining!
        : 0;
    final statusColor = subscriptionStateColor(state, semantic);
    final cardColor = inGrace
        ? semantic.warningContainer
        : subscriptionStateContainerColor(state, semantic);
    final ink = inGrace
        ? semantic.onWarningContainer
        : subscriptionStateInk(state, semantic);
    final borderColor = inGrace ? semantic.warning : statusColor;

    return Card(
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: borderColor.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  inGrace
                      ? Icons.hourglass_bottom
                      : subscriptionStateIcon(state),
                  color: ink,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr(_titleKey(context)),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ink,
                      fontSize: 17,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _message(context),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
                height: 1.4,
              ),
            ),
            if (clockBackwardSuspected) ...[
              const SizedBox(height: 8),
              Text(
                context.tr('subscriptionClockSuspected'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: semantic.warning,
                ),
              ),
            ],
            const SizedBox(height: 12),
            _line(
              context,
              context.tr('subscriptionStart'),
              formatDateOnly(startDate),
            ),
            _line(
              context,
              context.tr('subscriptionEnd'),
              formatDateOnly(endDate),
            ),
            if (daysRemaining != null)
              _line(
                context,
                context.tr('daysRemaining'),
                '${daysRemaining! < 0 ? 0 : daysRemaining}',
              ),
            if (inGrace)
              _line(
                context,
                context.tr('graceDaysRemaining'),
                '$graceDaysLeft',
              ),
            _line(context, context.tr('entitlementRevision'), '$revision'),
            const SizedBox(height: 8),
            Text(
              context.tr('factoryDataPreserved'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.onSurfaceVariant,
              ),
            ),
            if (onManage != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onManage,
                icon: const Icon(Icons.sync_alt, size: 18),
                label: Text(context.tr('manageSubscription')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, String label, String value) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: colors.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
