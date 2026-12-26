import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/screens/license/lease_time_format.dart';

Future<MaterialLocalizations> _localizations(
  WidgetTester tester,
  Locale locale,
) async {
  late MaterialLocalizations result;
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Builder(builder: (context) {
      result = MaterialLocalizations.of(context);
      return const SizedBox();
    }),
  ));
  return result;
}

void main() {
  testWidgets('formats in local time without a UTC label', (tester) async {
    final material = await _localizations(tester, const Locale('en'));
    final instant = DateTime.utc(2026, 12, 16, 1, 3);
    final local = instant.toLocal();

    final text = formatLocalDateTime(instant, material);

    expect(
      text,
      '${material.formatMediumDate(local)} '
      '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}',
    );
    expect(text.toUpperCase(), isNot(contains('UTC')));
  });

  testWidgets('Arabic and English render differently', (tester) async {
    final english = await _localizations(tester, const Locale('en'));
    final arabic = await _localizations(tester, const Locale('ar'));
    final instant = DateTime.utc(2026, 12, 16, 1, 3);

    expect(
      formatLocalDateTime(instant, arabic),
      isNot(equals(formatLocalDateTime(instant, english))),
    );
  });

  testWidgets('honors the 24-hour preference', (tester) async {
    final material = await _localizations(tester, const Locale('en'));
    final instant = DateTime.utc(2026, 12, 16, 13, 3);

    final twelve = formatLocalDateTime(instant, material);
    final twentyFour =
        formatLocalDateTime(instant, material, use24Hour: true);

    expect(twelve, contains('PM'));
    expect(twentyFour, isNot(contains('PM')));
  });

  test('calendar dates keep their day without timezone shifting', () {
    expect(parseCalendarDate('2026-12-17'), DateTime(2026, 12, 17));
    expect(parseCalendarDate('not-a-date'), isNull);
  });

  testWidgets('calendar date formatting uses the parsed date',
      (tester) async {
    final material = await _localizations(tester, const Locale('en'));
    expect(
      formatCalendarDate('2026-12-17', material),
      material.formatMediumDate(DateTime(2026, 12, 17)),
    );
  });

  test('countdown uses the trusted instant plus elapsed ticks', () {
    final expiry = DateTime.utc(2026, 1, 5);
    final trusted = DateTime.utc(2026, 1, 3);

    expect(
      countdownUntil(expiry, trusted, Duration.zero),
      const Duration(days: 2),
    );
    expect(
      countdownUntil(expiry, trusted, const Duration(hours: 1)),
      const Duration(hours: 47),
    );
  });

  test('countdown formatting is clamped and fixed width', () {
    expect(formatCountdown(const Duration(seconds: -5)), '00:00:00');
    expect(
      formatCountdown(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '01:02:03',
    );
    expect(
      formatCountdown(
        const Duration(days: 2, hours: 3, minutes: 4, seconds: 5),
      ),
      '2d 03:04:05',
    );
  });

  test('the exact expiry boundary is expired', () {
    final expiry = DateTime.utc(2026, 1, 5);
    expect(
      countdownUntil(expiry, expiry, Duration.zero),
      Duration.zero,
    );
    expect(
      formatCountdown(
        countdownUntil(expiry, expiry, const Duration(seconds: 1)),
      ),
      '00:00:00',
    );
  });
}
