import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../../core/refresh.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/calendar.dart';
import '../../core/utils/errors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/common.dart';
import '../currency/currency.dart';
import '../home/account_button.dart';
import '../periods/models.dart';
import '../periods/period_detail_page.dart';
import '../periods/period_repository.dart';
import '../tutorial/tutorial_target.dart';
import 'metric_help_sheet.dart';
import 'stats_pdf.dart';
import 'stats_repository.dart';
import 'stats_scope.dart';

class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});
  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  bool _exporting = false;

  /// Genera el PDF del tramo que se está viendo y abre el menú de compartir/guardar del sistema.
  Future<void> _export() async {
    final fmt = ref.read(moneyProvider);
    final scope = ref.read(statsScopeProvider);
    setState(() => _exporting = true);
    try {
      final Uint8List bytes;
      final String name;
      if (scope == StatsScope.year) {
        final year = ref.read(statsYearProvider);
        final data = await ref.read(annualProvider(year).future);
        bytes = await buildAnnualPdf(data, year, fmt);
        name = 'verdio_resumen_$year.pdf';
      } else {
        final key = ref.read(statsRangeProvider);
        if (key == null) throw Exception('Aún no hay un período para exportar.');
        final d = await ref.read(statsDetailProvider(key).future);
        final title = d.period?.name ?? rangeTitle(DateTimeRange(start: d.start, end: d.end));
        bytes = await buildDetailPdf(d, fmt, title: title);
        name = 'verdio_resumen_${dbDate(d.start)}_${dbDate(d.end)}.pdf';
      }
      await Printing.sharePdf(bytes: bytes, filename: name);
    } catch (e) {
      if (!mounted) return;
      showSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = ref.watch(statsScopeProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Resumen'),
        actions: [
          TutorialTarget(
            id: 'stats.export',
            tab: 3,
            child: IconButton(
              tooltip: 'Exportar a PDF',
              onPressed: _exporting ? null : _export,
              icon: _exporting
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Icon(Icons.picture_as_pdf_outlined),
            ),
          ),
          const AccountButton(),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => refreshFinance(ref),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
          TutorialTarget(
            id: 'stats.scope',
            tab: 3,
            child: SegmentedButton<StatsScope>(
              showSelectedIcon: false,
              segments: [for (final s in StatsScope.values) ButtonSegment(value: s, label: Text(s.label))],
              selected: {scope},
              onSelectionChanged: (s) {
                HapticFeedback.selectionClick();
                ref.read(statsScopeProvider.notifier).state = s.first;
              },
            ),
          ),
          const SizedBox(height: 8),
          const _RangeNavigator(),
          if (scope == StatsScope.year) const _YearView() else const _DetailView(),
        ]),
      ),
    );
  }
}

/// Muestra los datos aunque se estén refrescando; spinner solo en la primera carga.
class _Loadable<T> extends StatelessWidget {
  const _Loadable({required this.value, required this.builder, required this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T) builder;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (value.hasValue) return builder(value.requireValue);
    if (value.hasError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: AsyncView<T>(value: value, data: builder, onRetry: onRetry),
      );
    }
    return const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()));
  }
}

// ============================================================ Navegador de tramo

class _Nav {
  const _Nav(this.title, this.subtitle, this.prev, this.next, this.onTap);
  final String title;
  final String? subtitle;
  final VoidCallback? prev, next, onTap;
}

class _RangeNavigator extends ConsumerWidget {
  const _RangeNavigator();

  _Nav? _info(BuildContext context, WidgetRef ref) {
    if (ref.watch(statsScopeProvider) == StatsScope.year) {
      final y = ref.watch(statsYearProvider);
      return _Nav('$y', null, () => ref.read(statsYearProvider.notifier).state = y - 1,
          () => ref.read(statsYearProvider.notifier).state = y + 1, null);
    }
    void openPicker() => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => const _RangePickerSheet(),
        );

    final custom = ref.watch(statsCustomRangeProvider);
    if (custom != null) {
      void setRange(DateTimeRange r) => ref.read(statsCustomRangeProvider.notifier).state = r;
      return _Nav(rangeTitle(custom), 'Fechas libres · ${rangeLabel(custom.start, custom.end)}', () => setRange(shiftRange(custom, -1)),
          () => setRange(shiftRange(custom, 1)), openPicker);
    }
    final list = ref.watch(periodsProvider).valueOrNull ?? const <Period>[];
    if (list.isEmpty) return _Nav('Elegir fechas', null, null, null, openPicker);

    final cur = resolveStatsPeriod(list, ref.watch(statsPeriodIdProvider));
    final i = list.indexWhere((p) => p.id == cur.id); // del más reciente al más antiguo
    void select(String id) => ref.read(statsPeriodIdProvider.notifier).state = id;
    return _Nav(
      cur.name,
      rangeLabel(cur.start, cur.end),
      i < list.length - 1 ? () => select(list[i + 1].id) : null,
      i > 0 ? () => select(list[i - 1].id) : null,
      openPicker,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = _info(context, ref);
    if (nav == null) return const SizedBox(height: 8);
    return TutorialTarget(
      id: 'stats.nav',
      tab: 3,
      child: Row(children: [
        IconButton(onPressed: nav.prev, icon: const Icon(Icons.chevron_left_rounded)),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: nav.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(children: [
                Text(nav.title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.forest)),
                Text(nav.subtitle ?? (nav.onTap == null ? '' : 'Toca para elegir'),
                    textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              ]),
            ),
          ),
        ),
        IconButton(onPressed: nav.next, icon: const Icon(Icons.chevron_right_rounded)),
      ]),
    );
  }
}

/// Un solo selector para todo: tus períodos o un tramo por calendario (mes, quincena, fechas libres).
class _RangePickerSheet extends ConsumerWidget {
  const _RangePickerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(periodsProvider).valueOrNull ?? const <Period>[];
    final custom = ref.watch(statsCustomRangeProvider);
    final selectedId = custom == null && list.isNotEmpty ? resolveStatsPeriod(list, ref.watch(statsPeriodIdProvider)).id : null;
    final t = today();

    void setCustom(DateTimeRange r) {
      ref.read(statsCustomRangeProvider.notifier).state = r;
      Navigator.pop(context);
    }

    final shortcuts = <(String, DateTimeRange)>[
      ('Este mes', calMonth(t)),
      ('Mes anterior', calMonth(DateTime(t.year, t.month - 1, 1))),
      ('Quincena actual', calFortnight(t)),
      ('Quincena anterior', shiftRange(calFortnight(t), -1)),
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.78),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), children: [
        const Text('Por calendario', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final s in shortcuts)
            ChoiceChip(label: Text(s.$1), selected: custom == s.$2, showCheckmark: false, onSelected: (_) => setCustom(s.$2)),
          ActionChip(
            avatar: const Icon(Icons.date_range_rounded, size: 18),
            label: const Text('Fechas libres…'),
            onPressed: () async {
              final r = await showDateRangePicker(
                context: context,
                initialDateRange: custom ?? calMonth(t),
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
                helpText: 'Tramo a resumir',
                saveText: 'Aplicar',
              );
              if (!context.mounted || r == null) return;
              setCustom(DateTimeRange(start: dateOnly(r.start), end: dateOnly(r.end)));
            },
          ),
        ]),
        if (list.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Tus períodos', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest)),
          for (final p in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(rangeLabel(p.start, p.end)),
              trailing: p.id == selectedId ? const Icon(Icons.check_circle_rounded, color: AppColors.emerald) : null,
              onTap: () {
                ref.read(statsPeriodIdProvider.notifier).state = p.id;
                ref.read(statsCustomRangeProvider.notifier).state = null;
                Navigator.pop(context);
              },
            ),
        ],
      ]),
    );
  }
}

/// Estado temporal: cuántos días faltan, si empieza pronto o hace cuánto culminó.
class _TimeBanner extends StatelessWidget {
  const _TimeBanner({required this.start, required this.end, this.pill});
  final DateTime start, end;
  final Widget? pill;

  @override
  Widget build(BuildContext context) {
    final ts = timeStatus(start, end);
    final (icon, color) = switch (ts.phase) {
      TimePhase.upcoming => (Icons.schedule_rounded, AppColors.primary),
      TimePhase.ongoing => (Icons.hourglass_bottom_rounded, ts.daysLeft <= 3 ? AppColors.amber : AppColors.emerald),
      TimePhase.finished => (Icons.event_available_rounded, AppColors.muted),
    };
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(children: [
        CircleAvatar(backgroundColor: color.withValues(alpha: 0.14), child: Icon(icon, color: color)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ts.label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text('${rangeLabel(start, end)} · ${ts.totalDays} días', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        ),
        if (pill != null) pill!,
      ]),
    );
  }
}

// ============================================================ Vista anual

class _YearView extends ConsumerWidget {
  const _YearView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(statsYearProvider);
    return _Loadable<AnnualData>(
      value: ref.watch(annualProvider(year)),
      onRetry: () => ref.invalidate(annualProvider),
      builder: (d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TutorialTarget(id: 'stats.time', tab: 3, child: _TimeBanner(start: DateTime(year, 1, 1), end: DateTime(year, 12, 31))),
        const SizedBox(height: 12),
        TutorialTarget(id: 'stats.kpis', tab: 3, child: _Kpis(d)),
        const _HelpButton(year: true),
        const SectionTitle('Gasto mensual'),
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text('Cada barra suma los períodos que inician en ese mes.', style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ),
        d.totalSpent <= 0
            ? _ChartEmpty(title: 'Aún no hay gastos en $year', message: 'Cuando registres gastos en tus períodos, aquí verás el gasto de cada mes.')
            : AppCard(child: SizedBox(height: 200, child: _MonthChart(d))),
        _Fold(
          title: 'Por categoría',
          child: d.categories.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Sin gastos registrados este año.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                )
              : Column(children: [for (final c in d.categories) _CategoryRow(c, d.categories.fold(0.0, (s, x) => s + x.total))]),
        ),
      ]),
    );
  }
}

class _Kpis extends ConsumerWidget {
  const _Kpis(this.d);
  final AnnualData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final peak = d.peakMonth;
    final tiles = <_Tile>[
      ('Total gastado', fmt(d.totalSpent), Icons.payments_rounded, AppColors.forest),
      ('Presupuestado', fmt(d.totalBudget), Icons.account_balance_wallet_rounded, AppColors.primary),
      (
        d.saved >= 0 ? 'Ahorro' : 'Déficit',
        fmt(d.saved.abs()),
        d.saved >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
        d.saved >= 0 ? AppColors.emerald : AppColors.danger
      ),
      ('Promedio mensual', fmt(d.monthlyAverage), Icons.calendar_month_rounded, AppColors.primary),
    ];
    return Column(children: [
      _KpiGrid(tiles),
      if (peak != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AppCard(
            child: Row(children: [
              const Icon(Icons.local_fire_department_rounded, color: AppColors.amber),
              const SizedBox(width: 10),
              Expanded(child: Text('Mes de mayor gasto: ${capitalize(DateFormat('MMMM', 'es').format(DateTime(2000, peak.month)))} (${fmt(peak.spent)})')),
            ]),
          ),
        ),
      if (d.fundSpent > 0)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AppCard(
            child: Row(children: [
              const Icon(Icons.savings_rounded, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text('Además, ${fmt(d.fundSpent)} en gastos directos de la Caja General (no incluidos arriba).')),
            ]),
          ),
        ),
    ]);
  }
}

typedef _Tile = (String, String, IconData, Color);

class _KpiGrid extends StatelessWidget {
  const _KpiGrid(this.tiles);
  final List<_Tile> tiles;

  @override
  Widget build(BuildContext context) => GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.55,
        children: [
          for (final t in tiles)
            AppCard(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Icon(t.$3, color: t.$4),
                FittedBox(fit: BoxFit.scaleDown, child: Text(t.$2, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: t.$4))),
                Text(t.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              ]),
            ),
        ],
      );
}

class _MonthChart extends ConsumerWidget {
  const _MonthChart(this.d);
  final AnnualData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final peak = d.months.fold<double>(0, (m, e) => e.spent > m ? e.spent : m);
    final current = DateTime.now().month;
    return BarChart(BarChartData(
      maxY: peak == 0 ? 1 : peak * 1.15,
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 24,
            getTitlesWidget: (v, meta) => SideTitleWidget(
              axisSide: meta.axisSide,
              child: Text(DateFormat('MMM', 'es').format(DateTime(2000, v.toInt() + 1))[0].toUpperCase(),
                  style: const TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ),
      barTouchData: BarTouchData(
        touchTooltipData: BarTouchTooltipData(
          getTooltipItem: (group, _, rod, __) => BarTooltipItem(
            '${capitalize(DateFormat('MMM', 'es').format(DateTime(2000, group.x + 1)))}\n${fmt(rod.toY)}',
            const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ),
      ),
      barGroups: [
        for (final m in d.months)
          BarChartGroupData(x: m.month - 1, barRods: [
            BarChartRodData(
              toY: m.spent,
              width: 14,
              color: m.month == current ? AppColors.emerald : AppColors.primary.withValues(alpha: 0.55),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
            ),
          ]),
      ],
    ));
  }
}

class _CategoryRow extends ConsumerWidget {
  const _CategoryRow(this.c, this.total);
  final CategoryStat c;
  final double total;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final pct = total == 0 ? 0.0 : c.total / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(children: [
        Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c.color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600))),
          Text('${(pct * 100).toStringAsFixed(0)}%  ·  ${fmt(c.total)}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: pct),
            duration: const Duration(milliseconds: 600),
            builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: AppColors.mint, color: c.color),
          ),
        ),
      ]),
    );
  }
}

// ============================================================ Vista detallada (período o fechas libres)

class _DetailView extends ConsumerWidget {
  const _DetailView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = ref.watch(statsRangeProvider);
    if (key == null) {
      if (ref.watch(periodsProvider).isLoading) {
        return const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()));
      }
      return const Padding(
        padding: EdgeInsets.only(top: 24),
        child: EmptyState(
          icon: Icons.event_busy_rounded,
          title: 'Aún no tienes períodos',
          message: 'Crea un período, o toca "Elegir fechas" para resumir un mes o una quincena.',
        ),
      );
    }
    return _Loadable<StatsDetail>(
      value: ref.watch(statsDetailProvider(key)),
      onRetry: () => ref.invalidate(statsDetailProvider),
      builder: (d) => _DetailBody(d),
    );
  }
}

class _DetailBody extends ConsumerStatefulWidget {
  const _DetailBody(this.d);
  final StatsDetail d;
  @override
  ConsumerState<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends ConsumerState<_DetailBody> {
  bool _cumulative = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final fmt = ref.watch(moneyProvider);
    final catTotal = d.categories.fold<double>(0, (s, c) => s + c.total);
    final empty = d.movements == 0 && d.periods.isEmpty;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TutorialTarget(
        id: 'stats.time',
        tab: 3,
        child: _TimeBanner(
          start: d.start,
          end: d.end,
          pill: d.period == null
              ? null
              : (d.period!.isClosed ? const Pill('Cerrado', color: AppColors.muted) : const Pill('Abierto', color: AppColors.emerald, filled: true)),
        ),
      ),
      const SizedBox(height: 12),
      TutorialTarget(id: 'stats.kpis', tab: 3, child: _DetailKpis(d)),
      _HelpButton(year: false, detail: d),
      if (!d.isPeriod && d.budget <= 0)
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 4, 4, 0),
          child: Text('Ningún período cubre estas fechas: no hay presupuesto con el cual comparar.',
              style: TextStyle(color: AppColors.amber, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      if (!d.isPeriod)
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'El gasto sigue la fecha real de cada movimiento. El presupuesto es proporcional a los días de cada período que caen en este tramo.',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ),
      if (empty)
        const Padding(
          padding: EdgeInsets.only(top: 16),
          child: EmptyState(
            icon: Icons.inbox_outlined,
            title: 'Sin movimientos en este tramo',
            message: 'Cuando registres gastos en estas fechas aparecerán aquí.',
          ),
        )
      else ...[
        if (d.budget > 0 || d.spent > 0) ...[
          const SectionTitle('Ritmo'),
          TutorialTarget(id: 'stats.pace', tab: 3, child: _PaceCard(d)),
        ],
        TutorialTarget(
          id: 'stats.chart',
          tab: 3,
          child: _Fold(
            title: 'Evolución',
            subtitle: d.isWeekly ? 'Por semana o acumulado' : 'Por día o acumulado',
            child: d.spent <= 0
                ? const _ChartEmpty(title: 'Sin gastos en este tramo', message: 'Cuando registres gastos con fechas dentro de este tramo, verás su evolución aquí.')
                : Column(children: [
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: false, label: Text(d.isWeekly ? 'Por semana' : 'Por día')),
                        const ButtonSegment(value: true, label: Text('Acumulado')),
                      ],
                      selected: {_cumulative},
                      onSelectionChanged: (s) => setState(() => _cumulative = s.first),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(height: 200, child: _cumulative ? _CumulativeChart(d) : _BucketChart(d)),
                  ]),
          ),
        ),
        if (d.isPeriod && d.items.isNotEmpty)
          TutorialTarget(
            id: 'stats.items',
            tab: 3,
            child: _Fold(
              title: 'Partidas',
              subtitle: '${d.items.length} frente a su límite',
              initiallyOpen: true,
              child: Column(children: [for (final i in d.items) _ItemRow(i)]),
            ),
          ),
        if (!d.isPeriod && d.periods.isNotEmpty)
          _Fold(
            title: 'Períodos en este tramo',
            subtitle: '${d.periods.length}',
            child: Column(children: [
              for (final dp in d.periods)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: AppCard(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PeriodDetailPage(periodId: dp.period.id))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(dp.period.name, style: const TextStyle(fontWeight: FontWeight.w800))),
                        if (dp.period.isClosed) const Pill('Cerrado', color: AppColors.muted) else const Pill('Abierto'),
                      ]),
                      Text(rangeLabel(dp.period.start, dp.period.end), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: _MiniStat('Gastado aquí', fmt(dp.spentInRange))),
                        Expanded(child: _MiniStat('Presupuesto prop.', fmt(dp.budgetShare))),
                        Expanded(child: _MiniStat('Período completo', fmt(dp.period.spent))),
                      ]),
                    ]),
                  ),
                ),
            ]),
          ),
        if (d.categories.isNotEmpty)
          _Fold(title: 'Por categoría', child: Column(children: [for (final c in d.categories) _CategoryRow(c, catTotal)])),
        if (d.top.isNotEmpty)
          _Fold(
            title: 'Mayores gastos',
            child: Column(children: [
              for (var i = 0; i < d.top.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(children: [
                    SizedBox(width: 56, child: Text(shortDate(d.top[i].date), style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600))),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(d.top[i].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        if (d.top[i].categoryName != null) Text(d.top[i].categoryName!, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                      ]),
                    ),
                    Text(fmt(d.top[i].amount), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest)),
                  ]),
                ),
              ],
            ]),
          ),
      ],
      if (d.fundSpent > 0)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AppCard(
            child: Row(children: [
              const Icon(Icons.savings_rounded, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text('Además, ${fmt(d.fundSpent)} en gastos directos de la Caja General (no incluidos arriba).')),
            ]),
          ),
        ),
    ]);
  }
}

class _DetailKpis extends ConsumerWidget {
  const _DetailKpis(this.d);
  final StatsDetail d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final open = d.period != null && !d.period!.isClosed;
    final saved = d.saved;
    final peak = d.peak;
    final tiles = <_Tile>[
      ('Gastado', fmt(d.spent), Icons.payments_rounded, AppColors.forest),
      (d.isPeriod ? 'Presupuesto del período' : 'Presupuesto proporcional', fmt(d.budget), Icons.account_balance_wallet_rounded, AppColors.primary),
      (
        saved >= 0 ? (open ? 'Disponible del período' : 'Ahorro') : 'Déficit',
        fmt(saved.abs()),
        saved >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
        saved >= 0 ? AppColors.emerald : AppColors.danger
      ),
      ('Promedio diario', fmt(d.dailyAverage), Icons.calendar_month_rounded, AppColors.primary),
    ];
    return Column(children: [
      _KpiGrid(tiles),
      if (peak != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AppCard(
            child: Row(children: [
              const Icon(Icons.local_fire_department_rounded, color: AppColors.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  d.isWeekly
                      ? 'Semana de mayor gasto: del ${shortDate(peak.start)} al ${shortDate(peak.end)} (${fmt(peak.spent)})'
                      : 'Día de mayor gasto: ${longDate(peak.start)} (${fmt(peak.spent)})',
                ),
              ),
            ]),
          ),
        ),
    ]);
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 11)),
        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700))),
      ]);
}

/// Ritmo: presupuesto usado frente al tiempo transcurrido, proyección y cuánto se puede gastar por día.
class _PaceCard extends ConsumerWidget {
  const _PaceCard(this.d);
  final StatsDetail d;

  Widget _bar(double v, Color color) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(value: v.clamp(0.0, 1.0).toDouble(), minHeight: 7, backgroundColor: AppColors.mint, color: color),
      );

  Widget _note(String text, {Color color = AppColors.muted}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final ts = d.time;
    final used = d.budgetProgress, time = ts.progress;
    final over = used > 1;
    final safe = d.safeDaily;
    final early = ts.ongoing && ts.elapsedDays < 3;

    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Presupuesto usado', style: TextStyle(fontWeight: FontWeight.w600))),
          Text('${(used * 100).round()} %', style: TextStyle(fontWeight: FontWeight.w800, color: over ? AppColors.danger : AppColors.forest)),
        ]),
        const SizedBox(height: 6),
        _bar(used, over || used > 0.9 ? AppColors.danger : (used > 0.75 ? AppColors.amber : AppColors.emerald)),
        const SizedBox(height: 12),
        Row(children: [
          const Expanded(child: Text('Tiempo transcurrido', style: TextStyle(fontWeight: FontWeight.w600))),
          Text('${ts.elapsedDays} de ${ts.totalDays} días · ${(time * 100).round()} %',
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest, fontSize: 13)),
        ]),
        const SizedBox(height: 6),
        _bar(time, AppColors.primary),
        if (ts.ongoing && d.budget > 0) ...[
          if (early)
            _note('Aún es pronto para proyectar: llevas ${ts.elapsedDays} ${ts.elapsedDays == 1 ? 'día' : 'días'} de ${ts.totalDays}.')
          else ...[
            _note(
              d.projected > d.budget
                  ? 'Al ritmo actual terminarías en ${fmt(d.projected)}, ${fmt(d.projected - d.budget)} por encima del presupuesto.'
                  : 'Al ritmo actual terminarías en ${fmt(d.projected)}, dentro del presupuesto.',
              color: d.projected > d.budget ? AppColors.danger : AppColors.muted,
            ),
            if (safe != null)
              _note('Para llegar al final puedes gastar hasta ${fmt(safe)} por día (hoy incluido).', color: AppColors.emerald)
            else
              _note('Ya agotaste el presupuesto de este tramo.', color: AppColors.danger),
          ],
        ] else if (ts.phase == TimePhase.finished && d.budget > 0)
          _note(
            d.saved >= 0 ? 'Terminó con un ahorro de ${fmt(d.saved)}.' : 'Terminó con un déficit de ${fmt(-d.saved)}.',
            color: d.saved >= 0 ? AppColors.muted : AppColors.danger,
          ),
        _note('Calculado solo con los gastos de ${rangeLabel(d.start, d.end)}.'),
      ]),
    );
  }
}

class _ItemRow extends ConsumerWidget {
  const _ItemRow(this.i);
  final ItemStat i;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final over = i.planned > 0 && i.spent > i.planned;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(children: [
        Row(children: [
          Expanded(child: Text(i.name, style: const TextStyle(fontWeight: FontWeight.w600))),
          Text(
            i.planned > 0 ? '${fmt(i.spent)} / ${fmt(i.planned)}' : fmt(i.spent),
            style: TextStyle(color: over ? AppColors.danger : AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ]),
        if (i.planned > 0) ...[
          const SizedBox(height: 6),
          MoneyProgressBar(value: i.spent / i.planned, height: 6),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- Gráficos

FlTitlesData _titles(List<String> labels) {
  final step = math.max(1, (labels.length / 7).ceil());
  return FlTitlesData(
    leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 26,
        interval: 1,
        getTitlesWidget: (v, meta) {
          final i = v.toInt();
          if (i < 0 || i >= labels.length || i % step != 0) return const SizedBox.shrink();
          return SideTitleWidget(
            axisSide: meta.axisSide,
            child: Text(labels[i], style: const TextStyle(fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w600)),
          );
        },
      ),
    ),
  );
}

const _tipStyle = TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12);

class _BucketChart extends ConsumerWidget {
  const _BucketChart(this.d);
  final StatsDetail d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final labels = [for (final b in d.buckets) b.label];
    final peak = d.buckets.fold<double>(0, (m, b) => b.spent > m ? b.spent : m);
    final t = today();
    final n = d.buckets.length;
    return BarChart(BarChartData(
      maxY: peak == 0 ? 1 : peak * 1.2,
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      titlesData: _titles(labels),
      barTouchData: BarTouchData(
        touchTooltipData: BarTouchTooltipData(
          getTooltipItem: (group, _, rod, __) => BarTooltipItem('${labels[group.x]}\n${fmt(rod.toY)}', _tipStyle),
        ),
      ),
      barGroups: [
        for (var i = 0; i < n; i++)
          BarChartGroupData(x: i, barRods: [
            BarChartRodData(
              toY: d.buckets[i].spent,
              width: n > 20 ? 6 : (n > 12 ? 9 : 14),
              color: !t.isBefore(d.buckets[i].start) && !t.isAfter(d.buckets[i].end)
                  ? AppColors.emerald
                  : AppColors.primary.withValues(alpha: 0.55),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
            ),
          ]),
      ],
    ));
  }
}

class _CumulativeChart extends ConsumerWidget {
  const _CumulativeChart(this.d);
  final StatsDetail d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final labels = [for (final b in d.buckets) b.label];
    var run = 0.0;
    final spots = <FlSpot>[
      for (var i = 0; i < d.buckets.length; i++) FlSpot(i.toDouble(), run += d.buckets[i].spent),
    ];
    final top = math.max(run, d.budget);
    return LineChart(LineChartData(
      minX: 0,
      maxX: math.max(1, d.buckets.length - 1).toDouble(),
      minY: 0,
      maxY: top == 0 ? 1 : top * 1.15,
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      titlesData: _titles(labels),
      lineTouchData: LineTouchData(
        touchTooltipData: LineTouchTooltipData(
          getTooltipItems: (touched) => [
            for (final s in touched) LineTooltipItem('${labels[s.x.toInt()]}\n${fmt(s.y)}', _tipStyle),
          ],
        ),
      ),
      extraLinesData: ExtraLinesData(horizontalLines: [
        if (d.budget > 0)
          HorizontalLine(
            y: d.budget,
            color: AppColors.amber,
            strokeWidth: 1.5,
            dashArray: [6, 4],
            label: HorizontalLineLabel(
              show: true,
              alignment: Alignment.topRight,
              style: const TextStyle(color: AppColors.amber, fontSize: 11, fontWeight: FontWeight.w700),
              labelResolver: (_) => 'Presupuesto',
            ),
          ),
      ]),
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: false,
          color: AppColors.primary,
          barWidth: 3,
          dotData: FlDotData(show: d.buckets.length <= 16),
          belowBarData: BarAreaData(show: true, color: AppColors.primary.withValues(alpha: 0.12)),
        ),
      ],
    ));
  }
}

/// Sección plegable: lo esencial queda visible y el detalle se abre a demanda (pantallas pequeñas).
class _Fold extends StatelessWidget {
  const _Fold({required this.title, required this.child, this.subtitle, this.initiallyOpen = false});
  final String title;
  final String? subtitle;
  final Widget child;
  final bool initiallyOpen;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: PageStorageKey<String>('stats-fold-$title'),
                initiallyExpanded: initiallyOpen,
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest)),
                subtitle: subtitle == null ? null : Text(subtitle!, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                children: [child],
              ),
            ),
          ),
        ),
      );
}

class _ChartEmpty extends StatelessWidget {
  const _ChartEmpty({required this.title, required this.message});
  final String title, message;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
        child: Column(children: [
          const Icon(Icons.bar_chart_rounded, size: 38, color: AppColors.muted),
          const SizedBox(height: 8),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(message, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
      );
}

class _HelpButton extends StatelessWidget {
  const _HelpButton({required this.year, this.detail});
  final bool year;
  final StatsDetail? detail;

  @override
  Widget build(BuildContext context) => TutorialTarget(
        id: 'stats.help',
        tab: 3,
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: () => showMetricHelp(context, year: year, detail: detail),
            icon: const Icon(Icons.help_outline_rounded, size: 18),
            label: const Text('¿Cómo se calcula?'),
          ),
        ),
      );
}