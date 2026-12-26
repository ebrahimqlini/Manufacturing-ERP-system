/// Injectable time source.
///
/// Subscription expiry is derived from dates, never from a button press or a
/// stored mutable flag. Tests inject a fixed clock so boundary behavior is
/// deterministic.
abstract class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();
}

class FixedClock implements Clock {
  FixedClock(DateTime value) : _value = value.toUtc();

  DateTime _value;

  @override
  DateTime now() => _value;

  void set(DateTime value) {
    _value = value.toUtc();
  }

  void advance(Duration duration) {
    _value = _value.add(duration);
  }
}

/// Normalizes an instant to a UTC calendar date. Subscription dates are
/// stored and compared as `YYYY-MM-DD`; the end date is inclusive.
DateTime utcDateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);
