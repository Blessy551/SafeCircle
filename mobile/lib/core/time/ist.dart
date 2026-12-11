// Times are stored and sent as UTC. People read them in India Standard Time (UTC+05:30, no DST),
// whatever the device clock is set to.

const istOffset = Duration(hours: 5, minutes: 30);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A UTC DateTime whose fields read as the IST wall clock. Use it for display only.
DateTime toIst(DateTime utc) => utc.toUtc().add(istOffset);

/// The real moment for an IST wall-clock date and time.
DateTime fromIstWallClock(int year, int month, int day, int hour, int minute) =>
    DateTime.utc(year, month, day, hour, minute).subtract(istOffset);

/// "9:42 PM IST".
String formatIstTime(DateTime t) {
  final ist = toIst(t);
  final h = ist.hour % 12 == 0 ? 12 : ist.hour % 12;
  final m = ist.minute.toString().padLeft(2, '0');
  return '$h:$m ${ist.hour < 12 ? 'AM' : 'PM'} IST';
}

/// "9:42 PM IST, 11 Dec".
String formatIstDateTime(DateTime t) {
  final ist = toIst(t);
  return '${formatIstTime(t)}, ${ist.day} ${_months[ist.month - 1]}';
}

/// The time alone when [t] is today in IST, otherwise the time and date.
String formatIst(DateTime t, {DateTime? now}) {
  final a = toIst(t);
  final b = toIst(now ?? DateTime.now());
  final sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
  return sameDay ? formatIstTime(t) : formatIstDateTime(t);
}
