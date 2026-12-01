import 'package:flutter/material.dart';

import '../../core/utils/calendar.dart';
import '../periods/models.dart';

/// Comportamiento contextual de una partida según su categoría.
enum CategoryBehavior { payment, scheduled, pace, limit, none }

extension CategoryBehaviorX on CategoryBehavior {
  String get label => switch (this) {
        CategoryBehavior.payment => 'Pagos próximos',
        CategoryBehavior.scheduled => 'Fechas y cuotas',
        CategoryBehavior.pace => 'Ritmo de gasto',
        CategoryBehavior.limit => 'Cerca del límite',
        CategoryBehavior.none => 'Sin aviso automático',
      };

  String get examples => switch (this) {
        CategoryBehavior.payment => 'Servicios, Hogar',
        CategoryBehavior.scheduled => 'Educación, Salud',
        CategoryBehavior.pace => 'Alimentación, Transporte',
        CategoryBehavior.limit => 'Compras, Ocio',
        CategoryBehavior.none => 'Otros',
      };

  String get description => switch (this) {
        CategoryBehavior.payment =>
          'Te recuerda 2 días antes y el día del vencimiento (o del cierre del período) si aún no registras el pago.',
        CategoryBehavior.scheduled =>
          'Un único aviso preventivo 3 días antes de la fecha (o del cierre) si la partida sigue pendiente.',
        CategoryBehavior.pace =>
          'Te avisa si gastas más rápido de lo que avanza el período (máximo una vez cada 4 días) o si superas lo planificado.',
        CategoryBehavior.limit => 'Un aviso discreto al llegar al 80 % de lo planificado y otro al superarlo.',
        CategoryBehavior.none => 'Esta categoría no avisa por defecto. Puedes activar el recordatorio solo en esta partida.',
      };

  IconData get icon => switch (this) {
        CategoryBehavior.payment => Icons.event_available_rounded,
        CategoryBehavior.scheduled => Icons.edit_calendar_rounded,
        CategoryBehavior.pace => Icons.speed_rounded,
        CategoryBehavior.limit => Icons.shield_outlined,
        CategoryBehavior.none => Icons.notifications_off_outlined,
      };
}

String _norm(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñ';
  const to = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final r in s.toLowerCase().trim().runes) {
    final c = String.fromCharCode(r);
    final i = from.indexOf(c);
    b.write(i >= 0 ? to[i] : c);
  }
  return b.toString();
}

/// Las 9 categorías base. Una categoría desconocida no avisa por defecto.
CategoryBehavior behaviorOfName(String? name) {
  if (name == null) return CategoryBehavior.none;
  return switch (_norm(name)) {
    'servicios' || 'hogar' => CategoryBehavior.payment,
    'educacion' || 'salud' => CategoryBehavior.scheduled,
    'alimentacion' || 'transporte' => CategoryBehavior.pace,
    'compras' || 'ocio' => CategoryBehavior.limit,
    _ => CategoryBehavior.none,
  };
}

/// «Otros» activado a mano: con fecha se comporta como pago; sin fecha, como límite.
CategoryBehavior effectiveBehavior(CategoryBehavior base, PeriodItem item) => base != CategoryBehavior.none
    ? base
    : (item.dueDate != null ? CategoryBehavior.payment : CategoryBehavior.limit);

bool isSettled(double planned, double spent) => planned > 0 ? spent >= planned : spent > 0;

// ============================================================ Avisos dentro de la app (discretos)

enum InsightLevel { info, warn, danger }

class ItemInsight {
  const ItemInsight(this.key, this.level, this.text);
  final String key;
  final InsightLevel level;
  final String text;
}

String _dias(int n) => n == 1 ? '1 día' : '$n días';
int _pct(double r) => (r * 100).round();

/// Lectura contextual de una partida. Es la misma lógica que usa el planificador de notificaciones.
List<ItemInsight> itemInsights({
  required PeriodItem item,
  required double spent,
  required Period period,
  required CategoryBehavior behavior,
  DateTime? now,
}) {
  if (period.isClosed || item.reminder == 'off') return const [];
  final forced = item.reminder == 'on';
  if (behavior == CategoryBehavior.none && !forced) return const [];

  final eff = effectiveBehavior(behavior, item);
  final t = dateOnly(now ?? DateTime.now());
  final ts = timeStatus(period.start, period.end, now: t);
  final planned = item.planned;
  final out = <ItemInsight>[];

  switch (eff) {
    case CategoryBehavior.payment:
    case CategoryBehavior.scheduled:
      {
        if (isSettled(planned, spent)) break;
        final hasDate = item.dueDate != null;
        final days = daysBetween(t, dateOnly(item.dueDate ?? period.end));
        final window = eff == CategoryBehavior.payment ? 3 : 5;
        if (days < 0) {
          out.add(ItemInsight('overdue:${item.id}', InsightLevel.danger,
              hasDate ? 'Venció hace ${_dias(-days)}' : 'El período terminó y esta partida sigue pendiente'));
        } else if (days <= window) {
          final text = hasDate
              ? (days == 0 ? 'Vence hoy' : (days == 1 ? 'Vence mañana' : 'Vence en ${_dias(days)}'))
              : (days == 0 ? 'El período termina hoy y sigue pendiente' : 'Faltan ${_dias(days)} para el cierre y sigue pendiente');
          out.add(ItemInsight('due:${item.id}', days <= 1 ? InsightLevel.warn : InsightLevel.info, text));
        }
      }
    case CategoryBehavior.pace:
      {
        if (planned <= 0) break;
        final r = spent / planned;
        if (r >= 1) {
          out.add(ItemInsight('over:${item.id}', InsightLevel.danger, 'Superaste lo planificado (${_pct(r)} %)'));
        } else if (ts.ongoing && ts.elapsedDays >= 3 && r > ts.progress + 0.15) {
          out.add(ItemInsight('pace:${item.id}', InsightLevel.warn,
              'Ritmo alto: ${_pct(r)} % del monto con ${_pct(ts.progress)} % del período'));
        }
      }
    case CategoryBehavior.limit:
      {
        if (planned <= 0) break;
        final r = spent / planned;
        if (r >= 1) {
          out.add(ItemInsight('over:${item.id}', InsightLevel.danger, 'Superaste el límite (${_pct(r)} %)'));
        } else if (r >= 0.8) {
          out.add(ItemInsight('near:${item.id}', InsightLevel.warn, 'Vas al ${_pct(r)} % del límite'));
        }
      }
    case CategoryBehavior.none:
      break;
  }
  return out;
}