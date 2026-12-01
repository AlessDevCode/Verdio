import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../periods/models.dart';
import '../periods/period_repository.dart';

/// Año completo, o el detalle de un tramo (un período, o fechas libres: mes, quincena…).
enum StatsScope { year, period }

extension StatsScopeX on StatsScope {
  String get label => switch (this) {
        StatsScope.year => 'Año',
        StatsScope.period => 'Período',
      };
}

/// Tramo consultado. Con [periodId] las cifras son las exactas del período; sin él, se calculan por fechas.
typedef StatsRangeKey = ({DateTime start, DateTime end, String? periodId});

/// Período mostrado por defecto: el elegido, el actual, o el último que ya empezó.
Period resolveStatsPeriod(List<Period> list, String? id) {
  for (final p in list) {
    if (p.id == id) return p;
  }
  for (final p in list) {
    if (p.isCurrent) return p;
  }
  final t = today();
  for (final p in list) {
    if (!p.start.isAfter(t)) return p; // la lista llega del más reciente al más antiguo
  }
  return list.first;
}

final statsScopeProvider = StateProvider<StatsScope>((_) => StatsScope.year);
final statsPeriodIdProvider = StateProvider<String?>((_) => null);

/// Fechas libres. Si no es null, tienen prioridad sobre el período elegido.
final statsCustomRangeProvider = StateProvider<DateTimeRange?>((_) => null);

/// Tramo activo para la vista detallada (null en "Año" o si aún no hay nada que mostrar).
final statsRangeProvider = Provider<StatsRangeKey?>((ref) {
  if (ref.watch(statsScopeProvider) == StatsScope.year) return null;
  final custom = ref.watch(statsCustomRangeProvider);
  if (custom != null) return (start: custom.start, end: custom.end, periodId: null);
  final list = ref.watch(periodsProvider).valueOrNull;
  if (list == null || list.isEmpty) return null;
  final p = resolveStatsPeriod(list, ref.watch(statsPeriodIdProvider));
  return (start: p.start, end: p.end, periodId: p.id);
});