/// Shared rules for personal names and phone numbers.
///
/// Validators return a localization key (not a translated string) so the same
/// rule can be used by UI forms and by the offline repositories. Callers
/// translate the key with `context.tr(key)`.
library;

/// A complete Egyptian mobile number has exactly 11 digits, e.g. 01012345678.
const int requiredPhoneDigits = 11;

/// Converts Arabic-Indic and Extended Arabic-Indic digits to ASCII digits.
String normalizePhoneDigits(String value) => value
    .replaceAllMapped(
      RegExp(r'[\u0660-\u0669]'),
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0x0660 + 0x30),
    )
    .replaceAllMapped(
      RegExp(r'[\u06F0-\u06F9]'),
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0x06F0 + 0x30),
    );

/// Requires at least two words, each with at least two characters.
///
/// Used for customer, supplier, owner and employee full names. It deliberately
/// rejects a single word such as "مقهى" or a pair of initials such as "ا ب".
String? validatePersonNameKey(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'requiredField';
  final words = text.split(RegExp(r'\s+'));
  if (words.length < 2 || words.any((word) => word.length < 2)) {
    return 'nameTwoWordsRequired';
  }
  return null;
}

/// Requires exactly 11 digits — a complete Egyptian mobile number such as
/// `01012345678`. Spaces, dashes, brackets and a leading `+` are ignored when
/// counting; letters and any other digit count (5, 9, 10, 12...) are rejected.
///
/// Empty values are allowed only for optional fields (`required: false`).
String? validatePhoneKey(String? value, {bool required = true}) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return required ? 'phoneRequired' : null;
  final normalized = normalizePhoneDigits(text);
  if (RegExp(r'[^\d\s+()\-.]').hasMatch(normalized)) {
    return 'phoneIncomplete';
  }
  final digits = normalized.replaceAll(RegExp(r'\D'), '');
  if (digits.length != requiredPhoneDigits) return 'phoneIncomplete';
  return null;
}

/// Shows a repository validation key as a localized message, leaving any
/// unrelated error text untouched.
String translateContactError(Object error, String Function(String key) tr) {
  final message = error.toString();
  const keys = <String>{
    'requiredField',
    'nameTwoWordsRequired',
    'phoneRequired',
    'phoneIncomplete',
  };
  for (final key in keys) {
    if (message == key || message.endsWith(': $key')) return tr(key);
  }
  return message;
}
