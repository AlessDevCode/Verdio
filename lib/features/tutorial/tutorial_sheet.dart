import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../currency/currency.dart';
import '../fund/fund_deposit_sheet.dart';
import '../fund/fund_repository.dart';
import '../home/home_navigation.dart';
import '../periods/create_period_sheet.dart';
import 'tutorial_provider.dart';

/// Acciones con las que el usuario puede terminar la guía rápida.
enum TutorialAction { createPeriod, initialFund }

/// Muestra la guía rápida. Se marca como vista salga como salga el usuario
/// (omitir, deslizar hacia abajo o terminar), y luego se ejecuta la acción elegida.
Future<void> showTutorial(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final action = await showModalBottomSheet<TutorialAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const TutorialSheet(),
  );
  await container.read(tutorialProvider.notifier).markSeen();
  if (action == null || !context.mounted) return;
  switch (action) {
    case TutorialAction.createPeriod:
      container.read(homeTabProvider.notifier).state = 0;
      await showCreatePeriodSheet(context);
    case TutorialAction.initialFund:
      container.read(homeTabProvider.notifier).state = 1;
      await showFundDepositSheet(context);
  }
}

class _StepData {
  const _StepData({required this.title, required this.body, required this.art});
  final String title, body;
  final Widget art;
}

class TutorialSheet extends ConsumerStatefulWidget {
  const TutorialSheet({super.key});
  @override
  ConsumerState<TutorialSheet> createState() => _State();
}

class _State extends ConsumerState<TutorialSheet> {
  final _page = PageController();
  int _index = 0;

  static const _steps = <_StepData>[
    _StepData(
      title: 'Bienvenido a Verdio',
      body: 'Te mostramos cómo organizar tu dinero en pocos pasos. Es rápido y puedes omitirlo cuando quieras.',
      art: _WelcomeArt(),
    ),
    _StepData(
      title: '1. Crea un período',
      body:
          'Un período es un ciclo de tu dinero con las fechas que elijas: un mes, una quincena o cualquier rango. Verdio te sugiere el siguiente ciclo según el anterior y respeta los fines de mes reales. Le pones un presupuesto y ves cuánto te queda disponible.',
      art: _PeriodArt(),
    ),
    _StepData(
      title: '2. Reparte en partidas',
      body:
          'Las partidas son tus rubros de gasto: Alimentos, Transporte, Servicios… Toca una para anotar tus gastos y verás una barra con tu límite. Según su categoría, Verdio puede recordarte pagos o avisarte cerca del límite, sin saturarte.',
      art: _ItemsArt(),
    ),
    _StepData(
      title: '3. Ahorra tiempo con plantillas',
      body:
          'Guarda tus partidas habituales en una plantilla y úsala al crear cada período: todo aparece listo, sin repetir el trabajo cada mes.',
      art: _TemplateArt(),
    ),
    _StepData(
      title: '4. Tu Caja General',
      body:
          'Es tu fondo común. Allí registras tu fondo inicial (solo una vez) y recibes lo que sobra al cerrar un período. Si un período se queda corto, lo repones desde la Caja. Puedes filtrar los movimientos por uno o varios períodos. Mover dinero entre la Caja y un período no cuenta como gasto.',
      art: _FundArt(),
    ),
    _StepData(
      title: '5. Revisa tu resumen',
      body:
          'En Resumen ves el año completo o un período concreto: lo gastado frente al presupuesto, tu ahorro o déficit, cuántos días faltan para que termine (o hace cuánto terminó), gráficos, partidas, categorías y mayores gastos. Puedes exportarlo a PDF.',
      art: _StatsArt(),
    ),
    _StepData(
      title: '¡Todo listo!',
      body:
          'Cierra cada período cuando termine y revisa tu evolución en Resumen. Puedes volver a ver esta guía cuando quieras desde Ajustes.',
      art: _ReadyArt(),
    ),
  ];

  bool get _isLast => _index == _steps.length - 1;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _go(int i) {
    HapticFeedback.selectionClick();
    _page.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final showFundCta = ref.watch(fundStatusProvider).valueOrNull?.hasInitial != true;
    final height = math.min(MediaQuery.sizeOf(context).height * 0.85, 640.0);

    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(children: [
          Row(children: [
            Text('${_index + 1} de ${_steps.length}', style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600)),
            const Spacer(),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_isLast ? 'Cerrar' : 'Omitir'),
            ),
          ]),
          Expanded(
            child: PageView(
              controller: _page,
              onPageChanged: (i) => setState(() => _index = i),
              children: [for (final s in _steps) _StepPage(s)],
            ),
          ),
          _Dots(count: _steps.length, index: _index),
          const SizedBox(height: 14),
          if (!_isLast)
            Row(children: [
              if (_index > 0) TextButton(onPressed: () => _go(_index - 1), child: const Text('Atrás')),
              Expanded(
                child: FilledButton(
                  onPressed: () => _go(_index + 1),
                  child: Text(_index == 0 ? 'Comenzar' : 'Siguiente'),
                ),
              ),
            ])
          else
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, TutorialAction.createPeriod),
                icon: const Icon(Icons.event_available_rounded),
                label: const Text('Crear mi primer período'),
              ),
              if (showFundCta) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, TutorialAction.initialFund),
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('Configurar fondo inicial'),
                ),
              ],
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Explorar por mi cuenta')),
            ]),
        ]),
      ),
    );
  }
}

class _StepPage extends StatelessWidget {
  const _StepPage(this.step);
  final _StepData step;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(children: [
          // Las ilustraciones son maquetas con cifras de ejemplo: no se leen con lector de pantalla.
          ExcludeSemantics(child: SizedBox(height: 200, child: Center(child: step.art))),
          const SizedBox(height: 14),
          Text(
            step.title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest),
          ),
          const SizedBox(height: 8),
          Text(step.body, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, height: 1.4, fontSize: 15)),
        ]),
      );
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});
  final int count, index;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 22 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i == index ? AppColors.primary : AppColors.border,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
      ]);
}

// ============================================================ Ilustraciones (maquetas con cifras de ejemplo)

class _WelcomeArt extends StatelessWidget {
  const _WelcomeArt();
  @override
  Widget build(BuildContext context) => const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        CircleAvatar(radius: 44, backgroundColor: AppColors.mint, child: Icon(Icons.eco_rounded, size: 48, color: AppColors.primary)),
        SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.center, children: [
          Pill('Períodos'),
          Pill('Partidas'),
          Pill('Plantillas'),
          Pill('Caja General'),
          Pill('Resumen'),
        ]),
      ]);
}

class _PeriodArt extends ConsumerWidget {
  const _PeriodArt();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Row(children: [
          Expanded(child: Text('Mi primer mes', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          Pill('En curso', color: AppColors.emerald, filled: true),
        ]),
        const SizedBox(height: 2),
        const Text('Del 1 al 30', style: TextStyle(color: AppColors.muted, fontSize: 12)),
        const SizedBox(height: 14),
        const Text('Disponible', style: TextStyle(color: AppColors.muted, fontSize: 12)),
        Text(fmt(850), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.forest)),
        const SizedBox(height: 10),
        const MoneyProgressBar(value: 0.35),
      ]),
    );
  }
}

class _MockItem extends StatelessWidget {
  const _MockItem({required this.icon, required this.color, required this.name, required this.amounts, required this.value});
  final IconData icon;
  final Color color;
  final String name, amounts;
  final double value;

  @override
  Widget build(BuildContext context) => Column(children: [
        Row(children: [
          CircleAvatar(radius: 16, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, size: 18, color: color)),
          const SizedBox(width: 10),
          Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700))),
          Text(amounts, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        ]),
        const SizedBox(height: 6),
        MoneyProgressBar(value: value, height: 6),
      ]);
}

class _ItemsArt extends ConsumerWidget {
  const _ItemsArt();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    return AppCard(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        _MockItem(
          icon: Icons.restaurant_rounded,
          color: const Color(0xFF2E7D32),
          name: 'Alimentos',
          amounts: '${fmt(120)} / ${fmt(300)}',
          value: 0.4,
        ),
        const SizedBox(height: 14),
        _MockItem(
          icon: Icons.directions_bus_rounded,
          color: const Color(0xFF00897B),
          name: 'Transporte',
          amounts: '${fmt(45)} / ${fmt(80)}',
          value: 0.56,
        ),
      ]),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(children: [
          const Icon(Icons.check_rounded, size: 14, color: AppColors.emerald),
          const SizedBox(width: 4),
          Text(text, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

class _TemplateArt extends StatelessWidget {
  const _TemplateArt();
  @override
  Widget build(BuildContext context) => const Row(children: [
        Expanded(
          child: AppCard(
            padding: EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Mi mes típico', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              SizedBox(height: 4),
              _Check('Alimentos'),
              _Check('Transporte'),
              _Check('Servicios'),
            ]),
          ),
        ),
        Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward_rounded, color: AppColors.primary)),
        Expanded(
          child: AppCard(
            padding: EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Pill('Nuevo período'),
              SizedBox(height: 8),
              Text('3 partidas listas', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              Text('sin repetir nada', style: TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          ),
        ),
      ]);
}

class _FundLine extends StatelessWidget {
  const _FundLine(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13))),
        ]),
      );
}

class _FundArt extends ConsumerWidget {
  const _FundArt();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    return AppCard(
      gradient: heroGradient,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Text('Fondo común', style: TextStyle(color: Color(0xFFBFE5D1), fontSize: 12)),
        Text(fmt(500), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const _FundLine(Icons.south_west_rounded, 'Entra lo que sobra al cerrar un período'),
        const _FundLine(Icons.north_east_rounded, 'Sale para reponer un período corto'),
        const SizedBox(height: 10),
        const Text('Mover dinero aquí no es un gasto.', style: TextStyle(color: Color(0xFFBFE5D1), fontSize: 12)),
      ]),
    );
  }
}

class _StatsArt extends ConsumerWidget {
  const _StatsArt();
  static const _bars = [0.35, 0.6, 0.45, 0.8, 0.5, 0.95, 0.4, 0.55];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = ref.watch(moneyProvider);
    return AppCard(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Wrap(spacing: 6, runSpacing: 4, children: [
          Pill('Año'),
          Pill('Período', color: AppColors.emerald, filled: true),
          Pill('Quedan 12 días', color: AppColors.amber),
        ]),
        const SizedBox(height: 14),
        SizedBox(
          height: 64,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final b in _bars)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: FractionallySizedBox(
                    heightFactor: b,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: b == 0.95 ? AppColors.emerald : AppColors.primary.withValues(alpha: 0.55),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          const Expanded(child: Text('Gastado', style: TextStyle(color: AppColors.muted, fontSize: 12))),
          Text(fmt(620), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest)),
        ]),
        Row(children: [
          const Expanded(child: Text('Ahorro', style: TextStyle(color: AppColors.muted, fontSize: 12))),
          Text(fmt(230), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.emerald)),
        ]),
      ]),
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow(this.n, this.text);
  final int n;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: AppColors.mint,
            child: Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.primary)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );
}

class _ReadyArt extends StatelessWidget {
  const _ReadyArt();
  @override
  Widget build(BuildContext context) => const AppCard(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _ChecklistRow(1, 'Crea tu primer período'),
          _ChecklistRow(2, 'Reparte tu presupuesto en partidas'),
          _ChecklistRow(3, 'Registra tu fondo inicial en la Caja'),
        ]),
      );
}