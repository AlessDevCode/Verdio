import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';
import '../../core/utils/calendar.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/icons.dart';
import '../periods/models.dart';
import 'stats_scope.dart';

// ============================================================ Resumen anual

class MonthStat {
  const MonthStat(this.month, this.spent, this.budget);
  final int month;
  final double spent, budget;
}

class CategoryStat {
  const CategoryStat(this.name, this.color, this.total);
  final String name;
  final Color color;
  final double total;
}

class AnnualData {
  const AnnualData(this.months, this.categories, this.fundSpent);
  final List<MonthStat> months;
  final List<CategoryStat> categories;

  /// Gastos directos de la Caja General (no pertenecen a ningún período).
  final double fundSpent;

  double get totalSpent => months.fold(0, (s, m) => s + m.spent);
  double get totalBudget => months.fold(0, (s, m) => s + m.budget);
  double get saved => totalBudget - totalSpent;
  double get monthlyAverage {
    final active = months.where((m) => m.spent > 0).length;
    return active == 0 ? 0 : totalSpent / active;
  }

  MonthStat? get peakMonth {
    final active = months.where((m) => m.spent > 0);
    return active.isEmpty ? null : active.reduce((a, b) => a.spent >= b.spent ? a : b);
  }
}

// ============================================================ Resumen detallado

class BucketStat {
  const BucketStat(this.label, this.start, this.end, this.spent);
  final String label;
  final DateTime start, end;
  final double spent;
}

class DetailPeriod {
  const DetailPeriod(this.period, this.spentInRange, this.budgetShare);
  final Period period;
  final double spentInRange, budgetShare;
}

class ItemStat {
  const ItemStat(this.name, this.planned, this.spent, {this.isLoose = false});
  final String name;
  final double planned, spent;
  final bool isLoose;
}

class TopExpense {
  const TopExpense(this.title, this.date, this.amount, this.categoryName);
  final String title;
  final DateTime date;
  final double amount;
  final String? categoryName;
}

class StatsDetail {
  const StatsDetail({
    required this.start,
    required this.end,
    required this.budget,
    required this.spent,
    required this.fundSpent,
    required this.movements,
    required this.buckets,
    required this.categories,
    required this.periods,
    required this.items,
    required this.top,
    this.period,
  });

  final DateTime start, end;
  final double budget, spent, fundSpent;
  final int movements;
  final List<BucketStat> buckets;
  final List<CategoryStat> categories;
  final List<DetailPeriod> periods;
  final List<ItemStat> items;
  final List<TopExpense> top;

  /// Solo cuando el tramo es exactamente un período.
  final Period? period;

  bool get isPeriod => period != null;
  TimeStatus get time => timeStatus(start, end);
  int get totalDays => daysBetween(start, end) + 1;

  double get saved => budget - spent;
  double get dailyAverage => time.elapsedDays == 0 ? 0 : spent / time.elapsedDays;
  double get budgetProgress => budget <= 0 ? (spent > 0 ? 1 : 0) : spent / budget;
  double get projected => dailyAverage * totalDays;

  /// Lo que se puede gastar por día (contando hoy) para llegar al final sin pasarse. Solo si el tramo sigue en curso.
  double? get safeDaily => time.ongoing && saved > 0 ? saved / (time.daysLeft + 1) : null;

  bool get isWeekly => totalDays > 31;

  BucketStat? get peak {
    final active = buckets.where((b) => b.spent > 0);
    return active.isEmpty ? null : active.reduce((a, b) => a.spent >= b.spent ? a : b);
  }
}

double _r2(double v) => (v * 100).round() / 100;

class StatsRepository {
  StatsRepository(this._c);
  final SupabaseClient _c;

  static const _page = 1000;

  List<Map<String, dynamic>> _rows(Object? data) => (data as List).cast<Map<String, dynamic>>();

  /// Resumen anual calculado con los MISMOS datos que la lista de períodos
  /// (`period_summary`, filtrada por `user_id`). Cada período cuenta en el año y mes de su fecha de inicio.
  Future<AnnualData> annual(int year) async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) throw Exception('Sesión no válida. Vuelve a iniciar sesión.');
    final from = '$year-01-01';
    final to = '$year-12-31';

    final base = await Future.wait<Object?>([
      _c.from('period_summary').select('id, start_date, budget, spent').eq('user_id', uid).gte('start_date', from).lte('start_date', to),
      _c.from('expenses').select('amount').eq('user_id', uid).eq('source', 'fund').gte('spent_on', from).lte('spent_on', to),
      _c.from('categories').select('id, name, color').eq('user_id', uid),
    ]);
    final periodRows = _rows(base[0]);
    final fundRows = _rows(base[1]);
    final catRows = _rows(base[2]);

    final spent = List<double>.filled(12, 0);
    final budget = List<double>.filled(12, 0);
    final periodIds = <String>[];
    for (final r in periodRows) {
      final m = DateTime.parse(r['start_date'] as String).month - 1;
      spent[m] += num0(r['spent']);
      budget[m] += num0(r['budget']);
      periodIds.add(r['id'] as String);
    }
    final months = [for (var i = 0; i < 12; i++) MonthStat(i + 1, spent[i], budget[i])];

    final byCategory = <String?, double>{};
    if (periodIds.isNotEmpty) {
      final rows = _rows(await _c
          .from('expenses')
          .select('amount, category_id')
          .eq('user_id', uid)
          .eq('source', 'period')
          .inFilter('period_id', periodIds));
      for (final r in rows) {
        final amount = num0(r['amount']);
        byCategory.update(r['category_id'] as String?, (v) => v + amount, ifAbsent: () => amount);
      }
    }
    final catMeta = {for (final c in catRows) c['id'] as String: c};
    final categories = [
      for (final entry in byCategory.entries)
        if (entry.value > 0)
          CategoryStat(
            catMeta[entry.key]?['name'] as String? ?? 'Sin categoría',
            colorFromHex(catMeta[entry.key]?['color'] as String?),
            entry.value,
          ),
    ]..sort((a, b) => b.total.compareTo(a.total));

    final fundSpent = fundRows.fold<double>(0, (s, r) => s + num0(r['amount']));
    return AnnualData(months, categories, fundSpent);
  }

  /// Detalle de un tramo: un período exacto (con [StatsRangeKey.periodId]) o fechas libres.
  Future<StatsDetail> detail(StatsRangeKey key) async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) throw Exception('Sesión no válida. Vuelve a iniciar sesión.');
    final isPeriod = key.periodId != null;
    final from = dbDate(key.start), to = dbDate(key.end);

    // Períodos que se cruzan con el tramo.
    final periodRows = _rows(await _c
        .from('period_summary')
        .select()
        .eq('user_id', uid)
        .lte('start_date', to)
        .gte('end_date', from)
        .order('start_date'));
    var periods = periodRows.map(Period.fromMap).toList();
    if (isPeriod) periods = periods.where((p) => p.id == key.periodId).toList();
    final period = isPeriod && periods.isNotEmpty ? periods.first : null;

    // Gastos del tramo (paginado: no depende del límite de filas de la API).
    final rows = <Map<String, dynamic>>[];
    for (var offset = 0;; offset += _page) {
      final page = await _c
          .from('expenses')
          .select('amount, description, spent_on, category_id, source, period_id, planned_item_id')
          .eq('user_id', uid)
          .gte('spent_on', from)
          .lte('spent_on', to)
          .order('spent_on')
          .order('id')
          .range(offset, offset + _page - 1);
      rows.addAll(page);
      if (page.length < _page) break;
    }

    final meta = await Future.wait<Object?>([
      _c.from('categories').select('id, name, color').eq('user_id', uid),
      if (isPeriod) _c.from('period_items').select('id, name, planned_amount').eq('period_id', key.periodId!).order('created_at'),
    ]);
    final catMeta = {for (final c in _rows(meta[0])) c['id'] as String: c};
    final itemRows = isPeriod ? _rows(meta[1]) : const <Map<String, dynamic>>[];
    final itemName = {for (final i in itemRows) i['id'] as String: i['name'] as String};

    final periodExp = rows.where((r) => r['source'] == 'period' && (!isPeriod || r['period_id'] == key.periodId)).toList();
    final fundSpent = rows.where((r) => r['source'] == 'fund').fold<double>(0, (s, r) => s + num0(r['amount']));

    // Gasto por día, por categoría y mayores gastos.
    final byDay = <String, double>{};
    final byCategory = <String?, double>{};
    var sum = 0.0;
    var movements = 0;
    for (final r in periodExp) {
      final a = num0(r['amount']);
      sum += a;
      if (a <= 0) continue;
      movements++;
      byDay.update(r['spent_on'] as String, (v) => v + a, ifAbsent: () => a);
      byCategory.update(r['category_id'] as String?, (v) => v + a, ifAbsent: () => a);
    }

    final categories = [
      for (final e in byCategory.entries)
        CategoryStat(
          catMeta[e.key]?['name'] as String? ?? 'Sin categoría',
          colorFromHex(catMeta[e.key]?['color'] as String?),
          e.value,
        ),
    ]..sort((a, b) => b.total.compareTo(a.total));

    final top = ([...periodExp.where((r) => num0(r['amount']) > 0)]..sort((a, b) => num0(b['amount']).compareTo(num0(a['amount']))))
        .take(5)
        .map((r) {
      final desc = (r['description'] as String?) ?? '';
      final cat = catMeta[r['category_id']]?['name'] as String?;
      return TopExpense(
        desc.isNotEmpty ? desc : (itemName[r['planned_item_id']] ?? cat ?? 'Gasto'),
        DateTime.parse(r['spent_on'] as String),
        num0(r['amount']),
        cat,
      );
    }).toList();

    // Partidas (solo en un período exacto): planificado vs gastado.
    final items = <ItemStat>[];
    if (isPeriod) {
      final spentByItem = <String, double>{};
      var loose = 0.0;
      for (final r in periodExp) {
        final id = r['planned_item_id'] as String?;
        final a = num0(r['amount']);
        if (id == null) {
          loose += a;
        } else {
          spentByItem.update(id, (v) => v + a, ifAbsent: () => a);
        }
      }
      for (final i in itemRows) {
        items.add(ItemStat(i['name'] as String, num0(i['planned_amount']), spentByItem[i['id']] ?? 0));
      }
      if (loose > 0) items.add(ItemStat('Otros gastos', 0, loose, isLoose: true));
    }

    // Presupuesto: exacto en un período; proporcional a los días del tramo en fechas libres.
    final detailPeriods = <DetailPeriod>[];
    var budget = 0.0;
    for (final p in periods) {
      final overlapStart = p.start.isAfter(key.start) ? p.start : key.start;
      final overlapEnd = p.end.isBefore(key.end) ? p.end : key.end;
      final overlap = math.max(0, daysBetween(overlapStart, overlapEnd) + 1);
      final total = daysBetween(p.start, p.end) + 1;
      final share = isPeriod ? p.available : p.available * overlap / total;
      budget += share;
      final inRange = periodExp.where((r) => r['period_id'] == p.id).fold<double>(0, (s, r) => s + num0(r['amount']));
      detailPeriods.add(DetailPeriod(p, inRange, _r2(share)));
    }

    // Barras: por día (hasta 31 días) o por semana.
    final totalDays = daysBetween(key.start, key.end) + 1;
    final size = totalDays > 31 ? 7 : 1;
    final buckets = <BucketStat>[];
    for (var offset = 0; offset < totalDays; offset += size) {
      final n = math.min(size, totalDays - offset);
      final s = DateTime(key.start.year, key.start.month, key.start.day + offset);
      final e = DateTime(key.start.year, key.start.month, key.start.day + offset + n - 1);
      var v = 0.0;
      for (var d = 0; d < n; d++) {
        v += byDay[dbDate(DateTime(s.year, s.month, s.day + d))] ?? 0;
      }
      buckets.add(BucketStat(size == 1 ? '${s.day}' : DateFormat('d/M').format(s), s, e, v));
    }

    return StatsDetail(
      start: key.start,
      end: key.end,
      budget: _r2(budget),
      spent: period?.spent ?? sum,
      fundSpent: fundSpent,
      movements: movements,
      buckets: buckets,
      categories: categories,
      periods: detailPeriods,
      items: items,
      top: top,
      period: period,
    );
  }
}

final statsRepositoryProvider = Provider((ref) => StatsRepository(ref.watch(supabaseProvider)));
final statsYearProvider = StateProvider<int>((_) => DateTime.now().year);

final annualProvider = FutureProvider.family<AnnualData, int>((ref, year) {
  ref.watch(userIdProvider);
  return ref.watch(statsRepositoryProvider).annual(year);
});

final statsDetailProvider = FutureProvider.autoDispose.family<StatsDetail, StatsRangeKey>((ref, key) {
  ref.watch(userIdProvider);
  return ref.watch(statsRepositoryProvider).detail(key);
});