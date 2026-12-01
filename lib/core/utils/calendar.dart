import 'package:flutter/material.dart' show DateTimeRange;
import 'package:intl/intl.dart';

import 'formatters.dart';

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Días entre dos fechas (a -> b), inmune a cambios de horario.
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int inclusiveDays(DateTimeRange r) => daysBetween(r.start, r.end) + 1;

DateTime _lastDay(int y, int m) => DateTime(y, m + 1, 0); // respeta 28/29/30/31

/// Mes natural que contiene [a].
DateTimeRange calMonth(DateTime a) =>
    DateTimeRange(start: DateTime(a.year, a.month, 1), end: _lastDay(a.year, a.month));

/// Quincena natural: 1–15 o 16–fin de mes real.
DateTimeRange calFortnight(DateTime a) => a.day <= 15
    ? DateTimeRange(start: DateTime(a.year, a.month, 1), end: DateTime(a.year, a.month, 15))
    : DateTimeRange(start: DateTime(a.year, a.month, 16), end: _lastDay(a.year, a.month));

bool isCalMonth(DateTimeRange r) => r.start.day == 1 && r.end == _lastDay(r.start.year, r.start.month);

bool isCalFortnight(DateTimeRange r) =>
    (r.start.day == 1 && r.end == DateTime(r.start.year, r.start.month, 15)) ||
    (r.start.day == 16 && r.end == _lastDay(r.start.year, r.start.month));

/// Desplaza un tramo: mes -> mes, quincena -> quincena, otro -> misma cantidad de días.
DateTimeRange shiftRange(DateTimeRange r, int dir) {
  if (isCalMonth(r)) return calMonth(DateTime(r.start.year, r.start.month + dir, 1));
  if (isCalFortnight(r)) {
    final first = r.start.day == 1;
    if (dir > 0) {
      return first ? calFortnight(DateTime(r.start.year, r.start.month, 16)) : calFortnight(DateTime(r.start.year, r.start.month + 1, 1));
    }
    return first ? calFortnight(DateTime(r.start.year, r.start.month - 1, 16)) : calFortnight(DateTime(r.start.year, r.start.month, 1));
  }
  final n = inclusiveDays(r) * dir;
  return DateTimeRange(start: addDays(r.start, n), end: addDays(r.end, n));
}

String monthTitle(DateTime d) => capitalize(DateFormat('MMMM y', 'es').format(d));
String fortnightTitle(DateTime start) => '${start.day == 1 ? '1ª' : '2ª'} quincena · ${monthTitle(start)}';

/// Título legible de un tramo (mes, quincena o rango libre).
String rangeTitle(DateTimeRange r) {
  if (isCalMonth(r)) return monthTitle(r.start);
  if (isCalFortnight(r)) return fortnightTitle(r.start);
  return rangeLabel(r.start, r.end);
}

// ============================================================ Estado temporal

enum TimePhase { upcoming, ongoing, finished }

class TimeStatus {
  const TimeStatus({
    required this.phase,
    required this.label,
    required this.elapsedDays,
    required this.totalDays,
    required this.daysLeft,
  });
  final TimePhase phase;
  final String label;
  final int elapsedDays, totalDays, daysLeft;
  double get progress => totalDays == 0 ? 0 : elapsedDays / totalDays;
  bool get ongoing => phase == TimePhase.ongoing;
}

String _span(int n) => n >= 60 ? '${n ~/ 30} meses' : (n == 1 ? '1 día' : '$n días');

/// Dónde está "hoy" respecto a un tramo: no empezó, en curso (días que faltan) o ya culminó (hace cuánto).
TimeStatus timeStatus(DateTime start, DateTime end, {DateTime? now}) {
  final t = dateOnly(now ?? DateTime.now());
  final total = daysBetween(start, end) + 1;
  if (t.isBefore(start)) {
    final n = daysBetween(t, start);
    return TimeStatus(
      phase: TimePhase.upcoming,
      label: n == 1 ? 'Empieza mañana' : 'Empieza en ${_span(n)}',
      elapsedDays: 0,
      totalDays: total,
      daysLeft: total,
    );
  }
  if (t.isAfter(end)) {
    final n = daysBetween(end, t);
    return TimeStatus(
      phase: TimePhase.finished,
      label: n == 1 ? 'Culminó ayer' : 'Culminó hace ${_span(n)}',
      elapsedDays: total,
      totalDays: total,
      daysLeft: 0,
    );
  }
  final left = daysBetween(t, end);
  return TimeStatus(
    phase: TimePhase.ongoing,
    label: left == 0 ? 'Termina hoy' : (left == 1 ? 'Queda 1 día' : 'Quedan ${_span(left)}'),
    elapsedDays: daysBetween(start, t) + 1,
    totalDays: total,
    daysLeft: left,
  );
}