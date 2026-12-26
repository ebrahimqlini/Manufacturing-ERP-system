import 'package:flutter/widgets.dart';

import '../services/backup_key_service.dart';
import '../services/drive_backup_service.dart';
import '../services/drive_restore_service.dart';
import '../services/local_authorization.dart';
import '../services/local_backup_service.dart';
import '../services/local_identity_service.dart';
import '../services/backup_transfer_service.dart';
import 'app_localizations.dart';

String permissionLabel(BuildContext context, String code) =>
    context.tr('permission_$code');

String orderStatusLabel(BuildContext context, String status) {
  switch (status) {
    case 'DRAFT':
      return context.tr('orderStatusDraft');
    case 'RELEASED':
      return context.tr('orderStatusReleased');
    case 'IN_PROGRESS':
      return context.tr('orderStatusInProgress');
    case 'COMPLETED':
      return context.tr('orderStatusCompleted');
    case 'CANCELLED':
      return context.tr('orderStatusCancelled');
    default:
      return status;
  }
}

String operationStatusLabel(BuildContext context, String status) {
  switch (status) {
    case 'PENDING':
      return context.tr('operationPending');
    case 'IN_PROGRESS':
      return context.tr('operationInProgress');
    case 'COMPLETED':
      return context.tr('operationCompleted');
    case 'SKIPPED':
      return context.tr('operationSkipped');
    default:
      return status;
  }
}

String localizedError(BuildContext context, Object error) {
  if (error is LocalAuthorizationException) {
    return context.tr(error.messageKey);
  }
  if (error is LocalIdentityException) {
    return context.tr(error.messageKey);
  }
  if (error is LocalBackupException) {
    return context.tr(error.messageKey);
  }
  if (error is BackupTransferException) {
    // Codes map 1:1 to a localized key; unexpected codes fall back to a
    // generic transfer failure instead of leaking technical details.
    switch (error.code) {
      case SafBackupTransferAdapter.unavailableCode:
        return context.tr('transferUnavailable');
      case 'transferBusy':
        return context.tr('transferBusy');
      case 'transferImportFailed':
        return context.tr('transferImportFailed');
      case 'transferExportFailed':
        return context.tr('transferExportFailed');
      default:
        return context.tr('transferFailed');
    }
  }
  if (error is DriveException) {
    return context.tr(error.messageKey);
  }
  if (error is DriveRestoreException) {
    return context.tr(error.messageKey);
  }
  if (error is BackupPasswordException) {
    return context.tr(error.messageKey);
  }
  return error.toString();
}
