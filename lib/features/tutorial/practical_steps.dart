import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../stats/stats_scope.dart';

/// Foto del estado de la cuenta al iniciar el tutorial práctico.
@immutable
class TutorialBaseline {
  const TutorialBaseline({this.templates = 0, this.periods = 0, this.spent = 0});
  final int templates, periods;
  final double spent;
}

/// Lo que cada paso puede consultar para saber si el usuario ya hizo la acción pedida.
class TutorialEnv {
  const TutorialEnv({
    required this.tab,
    required this.templates,
    required this.periods,
    required this.spent,
    required this.hasInitial,
    required this.statsScope,
    required this.base,
    required this.visible,
  });
  final int tab, templates, periods;
  final double spent;
  final bool hasInitial;
  final StatsScope statsScope;
  final TutorialBaseline base;

  /// true si el elemento con ese id está en pantalla y es interactuable ahora mismo.
  final bool Function(String id) visible;
}

class PracticalStep {
  const PracticalStep({
    required this.id,
    required this.title,
    required this.body,
    this.targets = const [],
    this.avoid = const [],
    this.soft = const [],
    this.requires,
    this.missingHint,
    this.missingTargets = const [],
    this.goHomeWhenMissing = false,
    this.isDone,
    this.skipIf,
    this.onEnter,
    this.manual = false,
    this.nextLabel = 'Siguiente',
    this.centered = false,
  });

  final String id, title, body;

  /// Candidatos a resaltar, en orden de prioridad: se marca el primero que esté visible.
  final List<String> targets;

  /// Zonas que la tarjeta NUNCA debe tapar (campos, listas que crecen, formularios completos).
  /// Pueden ser contenedores enteros: se miden en cada fotograma, así que siguen a la lista cuando crece.
  final List<String> avoid;

  /// Zonas que la tarjeta intenta no tapar, pero que cede si no hay sitio (p. ej. datos ya escritos).
  final List<String> soft;

  /// Elemento que debe estar visible para que el paso tenga sentido.
  final String? requires, missingHint;
  final List<String> missingTargets;

  /// Si falta [requires], ofrece un botón para volver a la pantalla principal.
  final bool goHomeWhenMissing;

  /// Avance automático: el usuario ya hizo la acción pedida.
  final bool Function(TutorialEnv e)? isDone;

  /// Salta el paso sin mostrarlo cuando no aplica.
  final bool Function(TutorialEnv e)? skipIf;

  /// Prepara la app al entrar al paso (p. ej. dejar la vista del Resumen en el modo correcto).
  final void Function(Ref ref)? onEnter;

  /// Paso informativo: avanza con el botón [nextLabel].
  final bool manual;
  final String nextLabel;
  final bool centered;
}

const _home = 'Vuelve a la pantalla principal para continuar.';
const _stats = 'Ve a la pestaña Resumen para continuar.';
const _openPeriodForm = 'Toca «Nuevo período» para abrir el formulario.';
const _needPeriod = 'Necesitas al menos un período para ver este detalle.';

final List<PracticalStep> practicalSteps = [
  const PracticalStep(
    id: 'welcome',
    centered: true,
    manual: true,
    nextLabel: 'Comenzar',
    title: '¡Bienvenido a Verdio!',
    body: 'Te acompaño paso a paso sobre la app real. Avanzo cuando haces cada acción y puedes salir u ocultarme cuando quieras.',
  ),

  // ---------------------------------------------------------------- Plantilla
  PracticalStep(
    id: 'tab.templates',
    title: 'Empecemos por una plantilla',
    body: 'Una plantilla guarda tus gastos de siempre (Alimentos, Transporte…) para no repetirlos cada mes. Toca Plantillas.',
    targets: const ['nav.templates'],
    requires: 'nav.templates',
    missingHint: _home,
    goHomeWhenMissing: true,
    isDone: (e) => e.tab == 2,
  ),
  PracticalStep(
    id: 'template.open',
    title: 'Crea una plantilla',
    body: 'Toca «Nueva plantilla» para abrir el editor.',
    targets: const ['templates.add', 'nav.templates'],
    isDone: (e) => e.visible('templateEditor.save'),
  ),
  const PracticalStep(
    id: 'template.name',
    manual: true,
    title: 'Ponle un nombre',
    body: 'Escribe un nombre fácil de reconocer, por ejemplo "Mi mes típico". Cuando termines, toca Siguiente.',
    targets: ['templateEditor.name'],
    requires: 'templateEditor.name',
    missingHint: 'Toca «Nueva plantilla» para abrir el editor.',
    missingTargets: ['templates.add'],
  ),
  const PracticalStep(
    id: 'template.items',
    manual: true,
    title: 'Agrega tus partidas',
    body:
        'Toca "Agregar partida" y completa concepto, monto (opcional) y categoría. Agrega todas las que quieras; si te estorbo, toca Ocultar. Al terminar, toca Siguiente.',
    targets: ['templateEditor.addRow'],
    avoid: ['templateEditor.rows'],
    requires: 'templateEditor.addRow',
    missingHint: 'Toca «Nueva plantilla» para abrir el editor.',
    missingTargets: ['templates.add'],
  ),
  PracticalStep(
    id: 'template.save',
    title: 'Guarda la plantilla',
    body: 'Cuando termines, toca Crear plantilla (se activa cuando tiene nombre y al menos una partida).',
    targets: const ['templateEditor.save'],
    soft: const ['templateEditor.rows', 'templateEditor.name'],
    requires: 'templateEditor.save',
    missingHint: 'Toca «Nueva plantilla» para abrir el editor y guardar tu plantilla.',
    missingTargets: const ['templates.add'],
    isDone: (e) => e.templates > e.base.templates,
  ),

  // ---------------------------------------------------------------- Período
  PracticalStep(
    id: 'tab.periods',
    title: 'Ahora, tu primer período',
    body: 'Un período es un ciclo de tu dinero con las fechas que elijas: un mes, una quincena o cualquier rango. Toca Períodos.',
    targets: const ['nav.periods'],
    requires: 'nav.periods',
    missingHint: _home,
    goHomeWhenMissing: true,
    isDone: (e) => e.tab == 0,
  ),
  PracticalStep(
    id: 'period.sheet',
    title: 'Crea el período',
    body: 'Toca «Nuevo período» para abrir el formulario.',
    targets: const ['periods.add', 'nav.periods'],
    isDone: (e) => e.visible('createPeriod.range'),
  ),
  const PracticalStep(
    id: 'period.range',
    manual: true,
    title: 'Elige las fechas',
    body:
        'Toca una opción rápida (Siguiente, Este mes, Quincena…) o abre "Fechas" para elegir cualquier rango. Verdio sugiere el ciclo que sigue a tu último período y respeta los fines de mes reales. El nombre se completa solo.',
    targets: ['createPeriod.range'],
    avoid: ['createPeriod.form'],
    requires: 'createPeriod.range',
    missingHint: _openPeriodForm,
    missingTargets: ['periods.add'],
  ),
  const PracticalStep(
    id: 'period.budget',
    manual: true,
    title: 'Escribe tu presupuesto',
    body:
        'En "Presupuesto / ingreso del período" escribe el dinero que tendrás en este ciclo. Después lo repartirás entre tus partidas. Al terminar, toca Siguiente.',
    targets: ['createPeriod.budget'],
    avoid: ['createPeriod.form'],
    requires: 'createPeriod.budget',
    missingHint: _openPeriodForm,
    missingTargets: ['periods.add'],
  ),
  PracticalStep(
    id: 'period.template',
    manual: true,
    title: 'Usa tu plantilla',
    body: 'Elige tu plantilla en "Plantilla de gastos": el período nacerá con tus partidas ya listas.',
    targets: const ['createPeriod.template'],
    avoid: const ['createPeriod.form'],
    requires: 'createPeriod.template',
    missingHint: _openPeriodForm,
    missingTargets: ['periods.add'],
    skipIf: (e) => e.templates == 0,
  ),
  PracticalStep(
    id: 'period.save',
    title: 'Crea tu período',
    body: 'Revisa los datos y toca Crear período.',
    targets: const ['createPeriod.save'],
    avoid: const ['createPeriod.form'],
    requires: 'createPeriod.save',
    missingHint: 'Vuelve a abrir el formulario con «Nuevo período».',
    missingTargets: const ['periods.add'],
    isDone: (e) => e.periods > e.base.periods,
  ),
  PracticalStep(
    id: 'period.open',
    title: 'Abre tu período',
    body: 'Toca la tarjeta de tu período para ver cómo se reparte tu presupuesto.',
    targets: const ['periods.card.first', 'nav.periods'],
    isDone: (e) => e.visible('period.hero'),
  ),
  const PracticalStep(
    id: 'period.overview',
    manual: true,
    title: 'Tu panel del período',
    body:
        'Disponible es tu presupuesto menos lo gastado, y la barra se llena a medida que gastas. Abajo, cada partida es una parte de ese presupuesto.',
    targets: ['period.hero'],
    requires: 'period.hero',
    missingHint: 'Abre tu período para continuar.',
    missingTargets: ['periods.card.first', 'nav.periods'],
  ),

  // ---------------------------------------------------------------- Gastos y partidas
  PracticalStep(
    id: 'item.add',
    title: 'Anota un gasto',
    body:
        'Toca una partida (por ejemplo Alimentos), escribe un monto en el campo y pulsa el botón + para sumarlo. Cada suma queda guardada con su fecha. Si no hay partidas, usa el botón Nuevo gasto.',
    targets: const ['bucket.input', 'period.item.first', 'period.fab'],
    avoid: const ['bucket.form'],
    isDone: (e) => e.spent > e.base.spent,
  ),
  const PracticalStep(
    id: 'item.planned',
    manual: true,
    title: 'Define el límite de la partida',
    body:
        'Con el lápiz ✎ pones el monto planificado. Verás cuánto llevas gastado frente a ese límite, y la suma de tus partidas te dice cuánto presupuesto ya repartiste y cuánto queda sin asignar.',
    targets: ['bucket.edit'],
    avoid: ['bucket.form'],
    requires: 'bucket.edit',
    missingHint: 'Toca una partida para abrirla y ver el lápiz ✎ arriba a la derecha.',
    missingTargets: ['period.item.first'],
  ),
  const PracticalStep(
    id: 'period.addItem',
    manual: true,
    title: '¿Surgió algo imprevisto?',
    body:
        'Toca + Partida para añadir una partida nueva a este período, con su categoría, monto y recordatorio. Los gastos sueltos van con el botón Nuevo gasto, en "Otros gastos".',
    targets: ['period.addItem'],
    requires: 'period.addItem',
    missingHint: 'Cierra la ventana deslizándola hacia abajo para continuar.',
  ),
  const PracticalStep(
    id: 'period.history',
    manual: true,
    title: 'Historial del período',
    body: 'Alterna entre Partidas e Historial: el historial lista todos los gastos del período, del más reciente al más antiguo.',
    targets: ['period.toggle'],
    requires: 'period.toggle',
    missingHint: 'Cierra la ventana deslizándola hacia abajo para continuar.',
  ),
  const PracticalStep(
    id: 'period.close',
    manual: true,
    title: 'Cerrar un período (al final)',
    body:
        'Cuando el ciclo termine, toca Cerrar: lo que te sobró puede pasar a la Caja General. Hazlo solo al final, no ahora. Si te equivocas, puedes reabrirlo. Si te pasas del presupuesto, "Reponer" cubre el déficit desde la Caja.',
    targets: ['period.close'],
    requires: 'period.close',
    missingHint: 'Los períodos abiertos muestran el botón Cerrar aquí. Puedes continuar.',
  ),
  const PracticalStep(
    id: 'periods.more',
    manual: true,
    title: 'Más períodos',
    body: 'Vuelve atrás (←). Para crear otros períodos usa siempre «Nuevo período». Las fechas de dos períodos no pueden solaparse.',
    targets: ['periods.add'],
    requires: 'periods.add',
    missingHint: 'Vuelve atrás (←) hasta la lista de períodos.',
    goHomeWhenMissing: true,
  ),

  // ---------------------------------------------------------------- Ajustes
  PracticalStep(
    id: 'settings.open',
    title: 'Ajustes y moneda',
    body: 'Toca tu cuenta para cambiar de moneda, repetir este tutorial o cerrar sesión.',
    targets: const ['settings.icon'],
    requires: 'settings.icon',
    missingHint: 'Ve a la pestaña Períodos para continuar.',
    missingTargets: const ['nav.periods'],
    goHomeWhenMissing: true,
    isDone: (e) => e.visible('settings.account'),
  ),
  const PracticalStep(
    id: 'settings.currency',
    manual: true,
    title: 'Cambiar de moneda',
    body:
        'Al elegir otra moneda decides: convertir todos tus montos con el tipo de cambio, o solo cambiar el símbolo sin tocar los números.',
    targets: ['settings.currency'],
    requires: 'settings.currency',
    missingHint: 'Abre Ajustes (icono de cuenta) para continuar.',
    missingTargets: ['settings.icon'],
  ),

  const PracticalStep(
    id: 'settings.notifications',
    manual: true,
    title: 'Recordatorios por categoría',
    body:
        'Aquí activas los avisos del celular. Servicios y Hogar te recuerdan pagos; Educación y Salud, un aviso preventivo; Alimentación y Transporte vigilan tu ritmo; Compras y Ocio avisan cerca del límite. Otros no avisa, salvo que lo actives en una partida.',
    targets: ['settings.notifications'],
    requires: 'settings.notifications',
    missingHint: 'Abre Ajustes (icono de cuenta) para continuar.',
    missingTargets: ['settings.icon'],
  ),

  // ---------------------------------------------------------------- Caja General
  PracticalStep(
    id: 'tab.fund',
    title: 'La Caja General',
    body: 'Es tu fondo común, aparte de los períodos. Toca Caja.',
    targets: const ['nav.fund'],
    requires: 'nav.fund',
    missingHint: 'Cierra Ajustes para continuar.',
    goHomeWhenMissing: true,
    isDone: (e) => e.tab == 1,
  ),
  PracticalStep(
    id: 'fund.initial',
    title: 'Tu fondo inicial',
    body:
        'Toca Ingresar, escribe el dinero con el que empiezas y pulsa Registrar. El fondo inicial se registra una sola vez; después podrás sumar ingresos extra o ahorros.',
    targets: const ['deposit.amount', 'fund.deposit', 'nav.fund'],
    avoid: const ['deposit.form'],
    isDone: (e) => e.hasInitial,
  ),
  const PracticalStep(
    id: 'fund.flow',
    manual: true,
    title: 'Cómo se mueve la Caja',
    body:
        'Al cerrar un período, lo que te sobra entra aquí. Si otro período se queda corto, lo repones desde la Caja. Estas transferencias no cuentan como gasto.',
    targets: ['fund.hero'],
    requires: 'fund.hero',
    missingHint: 'Ve a la pestaña Caja para continuar.',
    missingTargets: ['nav.fund'],
  ),
  const PracticalStep(
    id: 'fund.filter',
    manual: true,
    title: 'Filtra por período',
    body:
        'Toca este botón para ver los movimientos de uno o varios períodos y compararlos. Lo que ocurre entre ciclos aparece como "Fuera de período" para que todo cuadre.',
    targets: ['fund.filter'],
    requires: 'fund.filter',
    missingHint: 'Ve a la pestaña Caja para continuar.',
    missingTargets: ['nav.fund'],
  ),

  // ---------------------------------------------------------------- Resumen
  PracticalStep(
    id: 'tab.stats',
    title: 'Tu resumen',
    body: 'Aquí ves cómo te va: el año completo o un período al detalle. Toca Resumen.',
    targets: const ['nav.stats'],
    requires: 'nav.stats',
    missingHint: _home,
    goHomeWhenMissing: true,
    isDone: (e) => e.tab == 3,
  ),
  PracticalStep(
    id: 'stats.overview',
    manual: true,
    title: 'Tu año de un vistazo',
    body:
        'La vista Año muestra cuántos días faltan para que termine, lo gastado, lo presupuestado y tu ahorro, un gráfico por mes y el desglose por categoría.',
    targets: const ['stats.kpis'],
    requires: 'stats.kpis',
    missingHint: _stats,
    missingTargets: const ['nav.stats'],
    onEnter: (ref) => ref.read(statsScopeProvider.notifier).state = StatsScope.year,
  ),
  PracticalStep(
    id: 'stats.scope',
    title: 'Pasa a un período',
    body: 'Toca Período para ver un ciclo al detalle.',
    targets: const ['stats.scope'],
    requires: 'stats.scope',
    missingHint: _stats,
    missingTargets: const ['nav.stats'],
    isDone: (e) => e.statsScope == StatsScope.period,
  ),
  PracticalStep(
    id: 'stats.time',
    manual: true,
    title: '¿Cuánto falta?',
    body: 'Aquí ves si el período sigue en curso y cuántos días le quedan, si aún no empieza, o hace cuánto culminó.',
    targets: const ['stats.time'],
    requires: 'stats.time',
    missingHint: _needPeriod,
    missingTargets: const ['stats.scope'],
    onEnter: (ref) => ref.read(statsScopeProvider.notifier).state = StatsScope.period,
  ),
  const PracticalStep(
    id: 'stats.kpis',
    manual: true,
    title: 'Presupuesto, gastado y disponible',
    body: 'Lo que gastaste frente a tu presupuesto, cuánto te queda disponible (o tu ahorro o déficit si ya cerró) y tu promedio diario.',
    targets: ['stats.kpis'],
    requires: 'stats.kpis',
    missingHint: _needPeriod,
    missingTargets: ['stats.scope'],
  ),
  const PracticalStep(
    id: 'stats.pace',
    manual: true,
    title: 'Tu ritmo',
    body:
        'Compara el presupuesto usado con el tiempo transcurrido, proyecta cómo terminarías al ritmo actual y te dice cuánto puedes gastar por día.',
    targets: ['stats.pace'],
    requires: 'stats.pace',
    missingHint: 'Registra un gasto en tu período para ver tu ritmo. Puedes continuar.',
  ),
  const PracticalStep(
    id: 'stats.help',
    manual: true,
    title: '¿Cómo se calcula?',
    body: 'Este botón explica cada cifra y de qué tramo sale la proyección. Úsalo cuando dudes de un número.',
    targets: ['stats.help'],
    requires: 'stats.help',
    missingHint: _needPeriod,
    missingTargets: ['stats.scope'],
  ),
  const PracticalStep(
    id: 'stats.chart',
    manual: true,
    title: 'Evolución y detalle',
    body:
        'Toca «Evolución» para abrir el gráfico por día o acumulado. Más abajo, cada partida frente a su límite, tus categorías y tus mayores gastos; ábrelos cuando los necesites.',
    targets: ['stats.chart'],
    requires: 'stats.chart',
    missingHint: 'Registra un gasto en tu período para ver la evolución. Puedes continuar.',
  ),
  const PracticalStep(
    id: 'stats.nav',
    manual: true,
    title: 'Cambia de período o de fechas',
    body:
        'Con las flechas ‹ › pasas al período anterior o siguiente. Toca el nombre para elegir otro, o un mes, una quincena o fechas libres.',
    targets: ['stats.nav'],
    requires: 'stats.nav',
    missingHint: _stats,
    missingTargets: ['nav.stats'],
  ),
  const PracticalStep(
    id: 'stats.export',
    manual: true,
    title: 'Exporta a PDF',
    body: 'Con este botón generas un PDF del resumen que estás viendo, para guardarlo o compartirlo.',
    targets: ['stats.export'],
    requires: 'stats.export',
    missingHint: _stats,
    missingTargets: ['nav.stats'],
  ),
  const PracticalStep(
    id: 'finish',
    centered: true,
    manual: true,
    nextLabel: 'Finalizar',
    title: '¡Listo!',
    body: 'Ya conoces Verdio. Cierra cada período cuando termine y revisa tu Resumen. Puedes repetir este tutorial desde Ajustes.',
  ),
];