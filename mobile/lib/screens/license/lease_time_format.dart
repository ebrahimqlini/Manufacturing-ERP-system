import 'package:flutter/material.dart';

/// Formats a UTC instant in the device's local timezone using the app's
/// Material localizations. It never appends a "UTC" label.
String formatLocalDateTime(
  DateTime instant,
  MaterialLocalizations localizations, {
  bool use24Hour = false,
}) {
  final local = instant.toLocal();
  final date = localizations.formatMediumDate(local);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: use24Hour,
  );
  return '$date $time';
}

/// Parses a server calendar date (`YYYY-MM-DD`) without timezone shifting.
///
/// Subscription dates are calendar dates, not instants: converting them
/// through UTC to local time could move them to the previous day in negative
/// offsets, so the components are used as-is.
DateTime? parseCalendarDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value.trim());
  if (match == null) return null;
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}

String formatCalendarDate(
  String value,
  MaterialLocalizations localizations,
) {
  final date = parseCalendarDate(value);
  return date == null ? value : localizations.formatMediumDate(date);
}

/// Remaining time against a trusted decision instant plus monotonic elapsed
/// ticks. The device wall clock is never consulted here.
Duration countdownUntil(
  DateTime expiry,
  DateTime trustedNow,
  Duration elapsed,
) =>
    expiry.difference(trustedNow.add(elapsed));

/// Clamped, fixed-width countdown text. It never displays a negative value.
String formatCountdown(Duration value) {
  final remaining = value.isNegative ? Duration.zero : value;
  final days = remaining.inDays;
  final hours = remaining.inHours % 24;
  final minutes = remaining.inMinutes % 60;
  final seconds = remaining.inSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(hours)}:${two(minutes)}:${two(seconds)}';
  return days > 0 ? '${days}d $clock' : clock;
}
