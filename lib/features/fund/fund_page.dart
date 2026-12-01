import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/refresh.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/common.dart';
import '../currency/currency.dart';
import '../expenses/add_expense_sheet.dart';
import '../home/account_button.dart';
import '../tutorial/tutorial_target.dart';
import 'fund_deposit_sheet.dart';
import 'fund_entry_sheet.dart';
import 'fund_grouping.dart';
import 'fund_repository.dart';

class FundPage extends ConsumerWidget {
  const FundPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final balance = ref.watch(fundBalanceProvider);
    final view = ref.watch(fundViewProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Caja General'),
        actions: const [AccountButton()],
      ),
      body: RefreshIndicator(
        onRefresh: () => refreshFinance(ref),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
          TutorialTarget(
            id: 'fund.hero',
            tab: 1,
            child: AppCard(
              gradient: heroGradient,
              padding: const EdgeInsets.all(22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Disponible en la Caja · ${ref.watch(currentCurrencyProvider).code}', style: const TextStyle(color: Color(0xFFBFE5D1))),
                const SizedBox(height: 4),
                Text(balance.valueOrNull == null ? '···' : fmt(balance.value!),
                    style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w800)),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: TutorialTarget(
                      id: 'fund.deposit',
                      tab: 1,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.forest),
                        onPressed: () => showFundDepositSheet(context),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Ingresar'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white70)),
                      onPressed: () => showAddExpenseSheet(context, fromFund: true),
                      icon: const Icon(Icons.shopping_cart_checkout_rounded),
                      label: const Text('Gasto'),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                const Text('Para reponer un período, ábrelo y toca "Reponer".', style: TextStyle(color: Color(0xFFBFE5D1), fontSize: 12)),
              ]),
            ),
          ),
          const SectionTitle('Movimientos'),
          AsyncView<FundView>(
            value: view,
            onRetry: () => ref.invalidate(fundFeedProvider),
            data: (v) => _Movements(v),
          ),
        ]),
      ),
    );
  }
}

void _setFilter(WidgetRef ref, Set<String> s) => ref.read(fundFilterProvider.notifier).state = s;

class _Movements extends ConsumerWidget {
  const _Movements(this.v);
  final FundView v;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = ref.watch(fundBalanceProvider).valueOrNull;
    final byId = {for (final o in v.options) o.id: o};
    // Sin filtro se ocultan los períodos sin movimientos; con filtro se muestran aunque estén vacíos.
    final visible = v.filtered ? v.shown : v.shown.where((g) => g.entries.isNotEmpty).toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TutorialTarget(id: 'fund.filter', tab: 1, child: _FilterBar(v)),
      if (v.filtered)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 8, runSpacing: 4, children: [
            for (final id in v.selection)
              if (byId[id] != null)
                InputChip(
                  label: Text(byId[id]!.isGap ? 'Fuera de período' : byId[id]!.title),
                  onDeleted: () => _setFilter(ref, {...v.selection}..remove(id)),
                ),
          ]),
        ),
      const SizedBox(height: 12),
      if (visible.isEmpty)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Tu Caja está vacía. Registra tu fondo inicial con "Ingresar" o envía aquí el remanente de un período cerrado.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
        )
      else ...[
        if (v.filtered && v.shown.length >= 2) _CompareCard(v.shown),
        if (v.filtered) _SelectionSummary(v.shown) else _Reconciliation(groups: v.all, balance: balance),
        for (var i = 0; i < visible.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _GroupCard(group: visible[i], initiallyExpanded: i == 0),
          ),
      ],
    ]);
  }
}

class _FilterBar extends ConsumerWidget {
  const _FilterBar(this.v);
  final FundView v;

  String get _summary {
    if (!v.filtered) return 'Todos los períodos';
    if (v.selection.length == 1) {
      final o = v.options.where((o) => o.id == v.selection.first).firstOrNull;
      return o == null ? '1 período' : (o.isGap ? 'Fuera de período' : o.title);
    }
    return '${v.selection.length} seleccionados';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.filter_list_rounded),
            label: Text(_summary, maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              showDragHandle: true,
              builder: (_) => _FilterSheet(options: v.options, initial: v.selection),
            ),
          ),
        ),
        if (v.filtered)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: () {
              final c = ProviderScope.containerOf(context);
              final previous = {...v.selection};
              _setFilter(ref, <String>{});
              showSnack(
                context,
                'Filtros limpiados',
                actionLabel: 'Deshacer',
                onAction: () => c.read(fundFilterProvider.notifier).state = previous,
              );
            },
            child: const Text('Limpiar'),
          ),
      ]);
}

/// Elige uno o varios períodos para ver sus movimientos o compararlos.
class _FilterSheet extends ConsumerStatefulWidget {
  const _FilterSheet({required this.options, required this.initial});
  final List<FundFilterOption> options;
  final Set<String> initial;
  @override
  ConsumerState<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<_FilterSheet> {
  late Set<String> _sel = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final periodOpts = widget.options.where((o) => !o.isGap).toList();
    final current = periodOpts.where((o) => o.isCurrent).firstOrNull;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Filtrar por período', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
          const Text('Elige uno o varios para verlos o compararlos.', style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ActionChip(label: const Text('Todos'), onPressed: () => setState(() => _sel = <String>{})),
            ActionChip(
              label: const Text('Período actual'),
              onPressed: current == null ? null : () => setState(() => _sel = {current.id}),
            ),
            ActionChip(
              label: const Text('Últimos 2'),
              onPressed: periodOpts.length < 2 ? null : () => setState(() => _sel = {periodOpts[0].id, periodOpts[1].id}),
            ),
          ]),
          const SizedBox(height: 4),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final o in widget.options)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _sel.contains(o.id),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _sel.add(o.id);
                    } else {
                      _sel.remove(o.id);
                    }
                  }),
                  title: Text(o.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${dmy(o.start)} – ${dmy(o.end)} · ${o.count} mov.'),
                  secondary: o.isGap ? const Pill('Fuera de período', color: AppColors.amber) : (o.isCurrent ? const Pill('Actual', color: AppColors.emerald, filled: true) : null),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              _setFilter(ref, {..._sel});
              Navigator.pop(context);
            },
            child: Text(_sel.isEmpty ? 'Ver todos' : 'Aplicar (${_sel.length})'),
          ),
        ]),
      ),
    );
  }
}

/// Comparación de los períodos seleccionados (ingresos, egresos y neto de cada uno).
class _CompareCard extends ConsumerWidget {
  const _CompareCard(this.groups);
  final List<FundGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final income = groups.fold<double>(0, (s, g) => s + g.income);
    final outflow = groups.fold<double>(0, (s, g) => s + g.outflow);

    Widget cell(String t, {bool bold = false, Color? color, int flex = 2, TextAlign align = TextAlign.right}) => Expanded(
          flex: flex,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: align == TextAlign.right ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(t, style: TextStyle(fontSize: 12.5, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: color ?? AppColors.forest)),
          ),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(children: [
          Row(children: [
            cell('Comparación', bold: true, flex: 3, align: TextAlign.left),
            cell('Ingresos', color: AppColors.muted),
            cell('Egresos', color: AppColors.muted),
            cell('Neto', color: AppColors.muted),
          ]),
          const Divider(height: 14),
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                cell(g.isTransition ? 'Fuera de período' : g.title, flex: 3, align: TextAlign.left),
                cell(fmt(g.income), color: AppColors.emerald),
                cell(fmt(g.outflow)),
                cell('${g.net >= 0 ? '+' : '-'}${fmt(g.net.abs())}', bold: true, color: g.net >= 0 ? AppColors.emerald : AppColors.danger),
              ]),
            ),
          const Divider(height: 14),
          Row(children: [
            cell('Total', bold: true, flex: 3, align: TextAlign.left),
            cell(fmt(income), bold: true, color: AppColors.emerald),
            cell(fmt(outflow), bold: true),
            cell('${income - outflow >= 0 ? '+' : '-'}${fmt((income - outflow).abs())}', bold: true, color: income - outflow >= 0 ? AppColors.emerald : AppColors.danger),
          ]),
        ]),
      ),
    );
  }
}

class _SelectionSummary extends ConsumerWidget {
  const _SelectionSummary(this.groups);
  final List<FundGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final net = groups.fold<double>(0, (s, g) => s + g.net);
    final count = groups.fold<int>(0, (s, g) => s + g.entries.length);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        'Selección: $count movimiento${count == 1 ? '' : 's'} · neto ${net >= 0 ? '+' : '-'}${fmt(net.abs())}',
        style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Comprueba que la suma de los grupos coincide con el saldo real de la Caja.
class _Reconciliation extends ConsumerWidget {
  const _Reconciliation({required this.groups, required this.balance});
  final List<FundGroup> groups;
  final double? balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (balance == null) return const SizedBox.shrink();
    final fmt = ref.watch(moneyProvider);
    final sum = groups.fold<double>(0, (s, g) => s + g.net);
    final ok = (sum * 100).round() == (balance! * 100).round();
    final color = ok ? AppColors.emerald : AppColors.danger;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Icon(ok ? Icons.verified_rounded : Icons.error_outline_rounded, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            ok
                ? 'Cuadre correcto: la suma de los períodos (${fmt(sum)}) coincide con el saldo de la Caja.'
                : 'Diferencia detectada: períodos ${fmt(sum)} vs. saldo ${fmt(balance!)}. Desliza para actualizar.',
            style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }
}

class _GroupCard extends ConsumerWidget {
  const _GroupCard({required this.group, required this.initiallyExpanded});
  final FundGroup group;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final g = group;
    final net = g.net;
    final radius = BorderRadius.circular(22);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: radius,
        border: Border.all(color: g.isTransition ? AppColors.amber.withValues(alpha: 0.6) : AppColors.border),
        boxShadow: const [BoxShadow(color: Color(0x120B3D2E), blurRadius: 14, offset: Offset(0, 5))],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: PageStorageKey<String>('fund-${g.key}'),
            initiallyExpanded: initiallyExpanded,
            tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text('${dmy(g.start)} – ${dmy(g.end)}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                if (g.isTransition) const Pill('Fuera de período', color: AppColors.amber),
              ]),
            ),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(
                '${net >= 0 ? '+' : '-'}${fmt(net.abs())}',
                style: TextStyle(fontWeight: FontWeight.w800, color: net >= 0 ? AppColors.emerald : AppColors.forest),
              ),
              Text('${g.entries.length} mov.', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
            children: [
              if (g.isTransition)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Dinero que se movió entre tus períodos, sin un ciclo activo en esas fechas. Se incluye para que la Caja cuadre al 100 %.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ),
              if (g.entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Sin movimientos en este período.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(children: [
                    Expanded(child: _Total(label: 'Ingresos', value: '+${fmt(g.income)}', color: AppColors.emerald)),
                    Expanded(child: _Total(label: 'Egresos', value: '-${fmt(g.outflow)}', color: AppColors.forest)),
                  ]),
                ),
                for (final e in g.entries) _EntryTile(e),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.value, required this.color});
  final String label, value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        Text(value, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
      ]);
}

class _EntryTile extends ConsumerWidget {
  const _EntryTile(this.e);
  final FundEntry e;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    final (icon, color) = switch (e.kind) {
      FundEntryKind.remainderIn => (Icons.south_west_rounded, AppColors.emerald),
      FundEntryKind.deposit => (Icons.add_circle_outline_rounded, AppColors.emerald),
      FundEntryKind.replenishment => (Icons.north_east_rounded, AppColors.amber),
      FundEntryKind.expense => (Icons.shopping_bag_rounded, AppColors.danger),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        onTap: () => showFundEntrySheet(context, e),
        child: Row(children: [
          CircleAvatar(backgroundColor: color.withValues(alpha: 0.14), child: Icon(icon, color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(longDate(e.date), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                if (e.isInternalTransfer) const Pill('Transferencia interna', color: AppColors.muted),
                if (e.depositKind != null) Pill(e.depositKind!.label, color: AppColors.emerald),
              ]),
            ]),
          ),
          Text(
            '${e.isIncome ? '+' : '-'}${fmt(e.amount)}',
            style: TextStyle(fontWeight: FontWeight.w800, color: e.isIncome ? AppColors.emerald : AppColors.forest),
          ),
        ]),
      ),
    );
  }
}