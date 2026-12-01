import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'stats_repository.dart';

void showMetricHelp(BuildContext context, {required bool year, StatsDetail? detail}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _MetricHelp(year: year, detail: detail),
    );

class _MetricHelp extends StatelessWidget {
  const _MetricHelp({required this.year, this.detail});
  final bool year;
  final StatsDetail? detail;

  @override
  Widget build(BuildContext context) {
    final exact = detail?.isPeriod ?? false;
    final items = year
        ? const [
            ('Total gastado', 'Suma de los gastos de los períodos que empiezan este año. Las transferencias con la Caja no cuentan como gasto.'),
            ('Presupuestado', 'Suma del presupuesto de esos períodos. Cada período cuenta en el mes de su fecha de inicio.'),
            ('Ahorro o déficit', 'Presupuestado menos gastado.'),
            ('Promedio mensual', 'Total gastado dividido entre los meses que tuvieron gasto (no entre 12).'),
          ]
        : [
            ('Gastado', 'Suma de los movimientos con fecha dentro del tramo. Las transferencias con la Caja no cuentan.'),
            (
              'Presupuesto',
              exact
                  ? 'El del período más lo recibido de la Caja. Son las mismas cifras de la lista de períodos.'
                  : 'Es una estimación: se reparte el presupuesto de cada período según los días que caen en este tramo.'
            ),
            ('Disponible, ahorro o déficit', 'Presupuesto menos gastado. Si el período sigue abierto se llama «Disponible del período».'),
            ('Promedio diario', 'Gastado dividido entre los días transcurridos del tramo (hoy incluido).'),
            ('Proyección', 'Promedio diario por los días del tramo. Solo se muestra con 3 días o más transcurridos y depende únicamente de este tramo.'),
            ('Puedes gastar por día', 'Lo que te queda dividido entre los días que faltan (hoy incluido).'),
          ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
        Text('¿Cómo se calcula?', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
        const SizedBox(height: 12),
        for (final (title, text) in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(text, style: const TextStyle(color: AppColors.muted, height: 1.35)),
            ]),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Entendido')),
      ]),
    );
  }
}