import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/utils/calendar.dart';
import '../periods/models.dart';
import '../periods/period_repository.dart';
import 'fund_repository.dart';

/// dd/MM/yyyy
String dmy(DateTime d) => DateFormat('dd/MM/yyyy').format(d);

const transitionTitle = 'Gastos de transición / Fuera de período';

/// Identificador del filtro "Fuera de período" (junto a los ids de los períodos).
const fundGapsToken = '__gaps__';

class FundGroup {
  const FundGroup({
    required this.key,
    required this.title,
    required this.start,
    required this.end,
    required this.entries,
    this.periodId,
    this.isTransition = false,
  });

  final String key;
  final String title;
  final DateTime start, end;
  final List<FundEntry> entries;
  final String? periodId;
  final bool isTransition;

  double get income => entries.where((e) => e.isIncome).fold<double>(0, (s, e) => s + e.amount);
  double get outflow => entries.where((e) => !e.isIncome).fold<double>(0, (s, e) => s + e.amount);
  double get net => income - outflow;
}

class FundFilterOption {
  const FundFilterOption({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.count,
    this.isGap = false,
    this.isCurrent = false,
  });
  final String id, title;
  final DateTime start, end;
  final int count;
  final bool isGap, isCurrent;
}

class FundView {
  const FundView({required this.all, required this.shown, required this.options, required this.selection});

  /// Todos los grupos (uno por período, más los huecos entre períodos que tengan movimientos).
  final List<FundGroup> all;

  /// Grupos que pasan el filtro.
  final List<FundGroup> shown;
  final List<FundFilterOption> options;

  /// Selección vigente (ya depurada de períodos que ya no existen).
  final Set<String> selection;
  bool get filtered => selection.isNotEmpty;
}

/// Reparte TODOS los movimientos en grupos disjuntos: la suma de los netos es exactamente el saldo de la Caja.
/// Remanentes y reposiciones pertenecen a "su" período; ingresos y gastos directos, al período de su fecha.
/// Lo que cae entre períodos va a "Fuera de período", con el rango exacto de cada hueco.
List<FundGroup> buildFundGroups(List<FundEntry> entries, List<Period> periods) {
  final sorted = [...periods]..sort((a, b) => a.start.compareTo(b.start));
  final byId = {for (final p in sorted) p.id: p};
  final inPeriod = <String, List<FundEntry>>{};
  final gaps = <int, List<FundEntry>>{};

  for (final e in entries) {
    final d = dateOnly(e.date);
    Period? target = e.periodId == null ? null : byId[e.periodId];
    if (target == null) {
      for (final p in sorted) {
        if (!d.isBefore(p.start) && !d.isAfter(p.end)) {
          target = p;
          break;
        }
      }
    }
    if (target != null) {
      (inPeriod[target.id] ??= []).add(e);
    } else {
      // Hueco i = entre sorted[i-1] y sorted[i] (0 = antes del primero, n = después del último).
      final idx = sorted.where((p) => p.end.isBefore(d)).length;
      (gaps[idx] ??= []).add(e);
    }
  }

  final groups = <FundGroup>[
    for (final p in sorted)
      FundGroup(key: 'p-${p.id}', title: p.name, start: p.start, end: p.end, entries: inPeriod[p.id] ?? const [], periodId: p.id),
  ];

  for (final gap in gaps.entries) {
    final idx = gap.key;
    final dates = gap.value.map((e) => dateOnly(e.date)).toList()..sort();
    final start = idx == 0 ? dates.first : addDays(sorted[idx - 1].end, 1);
    final end = idx == sorted.length ? dates.last : addDays(sorted[idx].start, -1);
    groups.add(FundGroup(key: 'gap-$idx', title: transitionTitle, start: start, end: end, entries: gap.value, isTransition: true));
  }

  groups.sort((a, b) => b.start.compareTo(a.start));
  return groups;
}

/// Ids de los períodos elegidos (y/o [fundGapsToken]). Vacío = sin filtro.
final fundFilterProvider = StateProvider<Set<String>>((_) => <String>{});

/// Historial de la Caja con el filtro aplicado. Se recalcula solo cuando cambia
/// el historial, los períodos o la selección.
final fundViewProvider = Provider<AsyncValue<FundView>>((ref) {
  final feed = ref.watch(fundFeedProvider);
  final periods = ref.watch(periodsProvider);
  final selected = ref.watch(fundFilterProvider);

  if (feed.hasError) return AsyncError(feed.error!, feed.stackTrace ?? StackTrace.current);
  if (periods.hasError) return AsyncError(periods.error!, periods.stackTrace ?? StackTrace.current);
  if (!feed.hasValue || !periods.hasValue) return const AsyncLoading();

  final byId = {for (final p in periods.requireValue) p.id: p};
  final all = buildFundGroups(feed.requireValue, periods.requireValue);

  final options = <FundFilterOption>[
    for (final g in all)
      if (!g.isTransition)
        FundFilterOption(
          id: g.periodId!,
          title: g.title,
          start: g.start,
          end: g.end,
          count: g.entries.length,
          isCurrent: byId[g.periodId]?.isCurrent ?? false,
        ),
  ];
  final gapGroups = all.where((g) => g.isTransition).toList();
  if (gapGroups.isNotEmpty) {
    final starts = gapGroups.map((g) => g.start).toList()..sort();
    final ends = gapGroups.map((g) => g.end).toList()..sort();
    options.add(FundFilterOption(
      id: fundGapsToken,
      title: transitionTitle,
      start: starts.first,
      end: ends.last,
      count: gapGroups.fold(0, (s, g) => s + g.entries.length),
      isGap: true,
    ));
  }

  final valid = selected.intersection({for (final o in options) o.id});
  final shown = valid.isEmpty
      ? all
      : all.where((g) => g.isTransition ? valid.contains(fundGapsToken) : valid.contains(g.periodId)).toList();

  return AsyncData(FundView(all: all, shown: shown, options: options, selection: valid));
});