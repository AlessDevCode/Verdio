import '../../core/utils/calendar.dart';
import '../../core/utils/formatters.dart';
import '../categories/category_behavior.dart';
import '../periods/models.dart';
import 'notify_prefs.dart';

class PlanItem {
  const PlanItem({required this.period, required this.item, required this.spent, required this.categoryName});
  final Period period;
  final PeriodItem item;
  final double spent;
  final String? categoryName;
}

class PlannedNotification {
  const PlannedNotification({
    required this.id,
    required this.key,
    required this.when,
    required this.title,
    required this.body,
    required this.label,
  });
  final int id;
  final String key, title, body, label;
  final DateTime when;
}

class PlanResult {
  const PlanResult(this.planned, this.history);
  final List<PlannedNotification> planned;

  /// Claves ya programadas y cuándo: sirve para no repetir avisos (enfriamiento).
  final Map<String, DateTime> history;
}

const _maxPending = 40; // iOS admite 64 avisos pendientes

/// Identificador estable: la misma clave siempre reemplaza al mismo aviso.
int notificationIdFor(String key) {
  var h = 0x811C9DC5;
  for (final u in key.codeUnits) {
    h ^= u;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h & 0x7FFFFFFF;
}

String _dias(int n) => n == 1 ? '1 día' : '$n días';
int _pct(double r) => (r * 100).round();

/// Calcula qué avisos programar. Es una función pura (sin Flutter ni red), fácil de probar.
/// Los avisos se recalculan completos en cada sincronización: no se acumulan avisos viejos.
PlanResult buildNotificationPlan({
  required List<PlanItem> items,
  required NotifyPrefs prefs,
  required Map<String, DateTime> history,
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  final today = dateOnly(t);
  final hist = Map<String, DateTime>.of(history)..removeWhere((_, v) => t.difference(v).inDays > 120);

  DateTime at(DateTime d) => DateTime(d.year, d.month, d.day, prefs.hour);
  bool isFuture(DateTime d) => d.isAfter(t.add(const Duration(minutes: 2)));
  DateTime nextSlot() {
    final s = at(today);
    return isFuture(s) ? s : at(addDays(today, 1));
  }

  /// Hora para un aviso dependiente del estado. Conserva la ya programada y respeta el enfriamiento.
  DateTime? slotFor(String key, Duration cooldown, DateTime deadline) {
    final last = hist[key];
    if (last != null && isFuture(last)) return last;
    if (last != null && t.difference(last) < cooldown) return null;
    final s = nextSlot();
    if (dateOnly(s).isAfter(deadline)) return null;
    hist[key] = s;
    return s;
  }

  final out = <PlannedNotification>[];
  void add(String key, DateTime when, String title, String body, String label) => out.add(
      PlannedNotification(id: notificationIdFor(key), key: key, when: when, title: title, body: body, label: label));

  for (final pi in items) {
    final item = pi.item;
    final p = pi.period;
    if (item.reminder == 'off' || p.isClosed) continue;

    final base = behaviorOfName(pi.categoryName);
    final forced = item.reminder == 'on';
    if (base == CategoryBehavior.none && !forced) continue;
    if (!forced && !prefs.behaviorOn(base)) continue;

    final eff = effectiveBehavior(base, item);
    final planned = item.planned, spent = pi.spent;
    final start = dateOnly(p.start), end = dateOnly(p.end);
    final ongoing = !today.isBefore(start) && !today.isAfter(end);

    switch (eff) {
      case CategoryBehavior.payment:
      case CategoryBehavior.scheduled:
        {
          if (isSettled(planned, spent)) break;
          final hasDate = item.dueDate != null;
          final due = dateOnly(item.dueDate ?? p.end);
          if (due.isBefore(today)) break; // ya venció: lo indica la tarjeta, sin avisos tardíos
          final offsets = eff == CategoryBehavior.payment ? const [2, 0] : const [3];
          final times = [for (final o in offsets) at(addDays(due, -o))];
          final futureTimes = times.where(isFuture).toList();

          String body(int daysLeft) {
            final pending = spent == 0 ? 'Aún no registras este pago.' : 'Falta completar el monto.';
            if (hasDate) {
              final when = daysLeft == 0 ? 'Vence hoy.' : (daysLeft == 1 ? 'Vence mañana.' : 'Vence en ${_dias(daysLeft)}.');
              return '$when $pending';
            }
            return daysLeft == 0
                ? 'El período «${p.name}» termina hoy y esta partida sigue pendiente.'
                : 'El período «${p.name}» termina en ${_dias(daysLeft)} y esta partida sigue pendiente.';
          }

          final title = eff == CategoryBehavior.payment ? 'Pago próximo: ${item.name}' : 'Recuerda: ${item.name}';
          for (var i = 0; i < offsets.length; i++) {
            if (isFuture(times[i])) add('due${offsets[i]}:${item.id}:${dbDate(due)}', times[i], title, body(offsets[i]), item.name);
          }
          // Si el primer aviso ya pasó pero el vencimiento aún no, un único aviso al siguiente horario.
          if (!isFuture(times.first) && due.isAfter(today)) {
            final slot = nextSlot();
            if (!dateOnly(slot).isAfter(due) && (futureTimes.isEmpty || slot.isBefore(futureTimes.first))) {
              add('catch:${item.id}:${dbDate(due)}', slot, title, body(daysBetween(dateOnly(slot), due)), item.name);
            }
          }
        }
      case CategoryBehavior.pace:
      case CategoryBehavior.limit:
        {
          if (planned <= 0) break;
          final r = spent / planned;
          final deadline = end.isAfter(today) ? end : addDays(today, 1);
          final ts = timeStatus(p.start, p.end, now: t);

          if (r >= 1) {
            final slot = slotFor('limit100:${item.id}', const Duration(days: 400), deadline);
            if (slot != null) {
              add('limit100:${item.id}', slot, '${item.name}: superaste lo planificado',
                  'Llevas ${_pct(r)} % de lo planificado en «${p.name}».', item.name);
            }
          } else if (eff == CategoryBehavior.limit && r >= 0.8) {
            final slot = slotFor('limit80:${item.id}', const Duration(days: 400), deadline);
            if (slot != null) {
              add('limit80:${item.id}', slot, '${item.name}: cerca del límite',
                  'Llevas ${_pct(r)} % de lo planificado en «${p.name}».', item.name);
            }
          } else if (eff == CategoryBehavior.pace && ongoing && ts.elapsedDays >= 3 && r > ts.progress + 0.15) {
            final slot = slotFor('pace:${item.id}', const Duration(days: 4), end);
            if (slot != null) {
              add('pace:${item.id}', slot, '${item.name}: ritmo de gasto alto',
                  'Llevas ${_pct(r)} % del monto con ${_pct(ts.progress)} % del período transcurrido.', item.name);
            }
          }
        }
      case CategoryBehavior.none:
        break;
    }
  }

  // Máximo 3 avisos por día: si hay más, se agrupan en uno solo.
  final byDay = <String, List<PlannedNotification>>{};
  for (final n in out) {
    (byDay[dbDate(n.when)] ??= []).add(n);
  }
  final merged = <PlannedNotification>[];
  for (final e in byDay.entries) {
    final list = e.value..sort((a, b) => a.when.compareTo(b.when));
    if (list.length <= 3) {
      merged.addAll(list);
      continue;
    }
    final names = list.map((n) => n.label).toSet().toList();
    final rest = names.length - 3;
    final shown = names.take(3).join(', ');
    merged.add(PlannedNotification(
      id: notificationIdFor('digest:${e.key}'),
      key: 'digest:${e.key}',
      when: list.first.when,
      title: 'Verdio: ${list.length} recordatorios',
      body: rest > 0 ? '$shown y $rest más.' : '$shown.',
      label: 'resumen',
    ));
  }
  merged.sort((a, b) => a.when.compareTo(b.when));
  return PlanResult(merged.take(_maxPending).toList(), hist);
}