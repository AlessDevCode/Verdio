import 'package:flutter/material.dart' show DateTimeRange;

import '../../core/utils/calendar.dart';
import 'models.dart';

/// Descripción corta del tramo ("30 días · mes completo"): informativa, no es un modo a elegir.
String rangeDescription(DateTimeRange r) {
  final d = inclusiveDays(r);
  final tag = isCalMonth(r) ? 'mes completo' : (isCalFortnight(r) ? 'quincena' : null);
  return tag == null ? '$d días' : '$d días · $tag';
}

/// Primer período existente que se solapa con [r] (extremos incluidos), o null.
Period? firstConflict(DateTimeRange r, List<Period> periods) {
  for (final p in periods) {
    if (!p.start.isAfter(r.end) && !p.end.isBefore(r.start)) return p;
  }
  return null;
}

/// Mueve [r] hacia adelante hasta el primer hueco libre, conservando su forma
/// (un mes sigue siendo un mes natural; un rango libre conserva su duración).
DateTimeRange planFirstFree(DateTimeRange r, List<Period> periods) {
  var cur = r;
  for (var i = 0; i < 36; i++) {
    final c = firstConflict(cur, periods);
    if (c == null) return cur;
    if (isCalMonth(cur) || isCalFortnight(cur)) {
      cur = shiftRange(cur, 1);
    } else {
      final span = inclusiveDays(cur) - 1;
      final start = addDays(c.end, 1);
      cur = DateTimeRange(start: start, end: addDays(start, span));
    }
  }
  return cur;
}

/// Sugerencia del siguiente ciclo según el historial:
/// mes natural -> mes siguiente · quincena natural -> quincena siguiente · rango libre -> misma duración.
/// Si ese tramo ya quedó en el pasado, se ancla al calendario de hoy con la misma forma.
DateTimeRange planNext(List<Period> periods, {DateTime? now}) {
  final today = dateOnly(now ?? DateTime.now());
  if (periods.isEmpty) return calMonth(today);

  final last = periods.reduce((a, b) => b.end.isAfter(a.end) ? b : a);
  final lastRange = DateTimeRange(start: last.start, end: last.end);
  final after = addDays(last.end, 1);
  final len = inclusiveDays(lastRange);

  DateTimeRange next;
  if (isCalMonth(lastRange)) {
    next = calMonth(after);
  } else if (isCalFortnight(lastRange)) {
    next = calFortnight(after);
  } else {
    next = DateTimeRange(start: after, end: addDays(after, len - 1));
  }

  if (next.end.isBefore(today)) {
    next = isCalMonth(lastRange)
        ? calMonth(today)
        : (isCalFortnight(lastRange) ? calFortnight(today) : DateTimeRange(start: today, end: addDays(today, len - 1)));
  }
  return planFirstFree(next, periods);
}

class PlanOption {
  const PlanOption(this.label, this.range);
  final String label;
  final DateTimeRange range;
}

/// Atajos de fechas (solo los que se pueden crear sin solaparse). Siempre se puede elegir cualquier rango.
List<PlanOption> planQuickOptions(List<Period> periods, {DateTime? now}) {
  final t = dateOnly(now ?? DateTime.now());
  final raw = <PlanOption>[
    PlanOption(periods.isEmpty ? 'Este mes' : 'Siguiente', planNext(periods, now: t)),
    PlanOption('Este mes', calMonth(t)),
    PlanOption('Mes siguiente', calMonth(DateTime(t.year, t.month + 1, 1))),
    PlanOption('Quincena actual', calFortnight(t)),
  ];
  final seen = <DateTimeRange>{};
  return [
    for (final o in raw)
      if (firstConflict(o.range, periods) == null && seen.add(o.range)) o,
  ];
}