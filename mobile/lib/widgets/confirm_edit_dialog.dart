import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Asks the owner to confirm before any edit pencil opens its form.
///
/// A stray tap on a pencil must never silently start an edit, so every edit
/// action goes through this single dialog instead of opening the form directly.
/// Returns `true` only when the owner explicitly answers "Yes".
Future<bool> confirmEdit(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(context.tr('edit')),
      content: Text(context.tr('confirmEditQuestion')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(context.tr('no')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(context.tr('yes')),
        ),
      ],
    ),
  );
  return result ?? false;
}
