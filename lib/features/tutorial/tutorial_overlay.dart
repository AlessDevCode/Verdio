import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/navigation.dart';
import '../../core/theme/app_theme.dart';
import '../fund/fund_repository.dart';
import '../home/home_navigation.dart';
import '../periods/period_repository.dart';
import '../stats/stats_scope.dart';
import '../templates/template_repository.dart';
import 'practical_steps.dart';
import 'practical_tutorial_provider.dart';
import 'tutorial_target.dart';

/// Tamaños de la tarjeta. Si ninguno cabe sin tapar lo importante, el mensaje pasa a ser una burbuja.
enum _Level { full, compact }

/// auto: el tutorial decide · minimized: el usuario lo ocultó · expanded: el usuario pidió verlo completo.
/// Se reinicia al cambiar de paso (cada paso nuevo se muestra sin estorbar).
enum _Mode { auto, minimized, expanded }

const _titleStyle = TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.forest);
const _bodyStyle = TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35);
const _bubbleW = 92.0, _bubbleH = 44.0, _gap = 6.0, _edge = 8.0;

double _textHeight(String text, TextStyle style, double width, TextScaler scaler, {int? maxLines}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: maxLines,
  )..layout(maxWidth: width);
  final h = tp.height;
  tp.dispose();
  return h;
}

double _overlapArea(Rect a, Rect b) {
  final w = math.min(a.right, b.right) - math.max(a.left, b.left);
  final h = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  return (w > 0 && h > 0) ? w * h : 0;
}

/// Posición candidata de la tarjeta, con cuánto tapa de lo protegido.
class _Slot {
  const _Slot({required this.anchor, required this.fromBottom, required this.hard, required this.soft, required this.dist});
  final double anchor; // borde que se ancla (superior o inferior)
  final bool fromBottom;
  final double hard, soft, dist; // área tapada de zonas obligatorias / preferentes · distancia al objetivo
  bool get clean => hard == 0 && soft == 0;
}

bool _better(_Slot a, _Slot b) {
  if ((a.hard - b.hard).abs() > 1) return a.hard < b.hard;
  if ((a.soft - b.soft).abs() > 1) return a.soft < b.soft;
  return a.dist < b.dist;
}

/// Busca el mejor sitio para una tarjeta de altura [h]: pegada a cada zona protegida (arriba o abajo),
/// al borde superior o al inferior de la pantalla útil. Gana la que menos tapa y, a igualdad, la más cercana al objetivo.
_Slot? _bestSlot({
  required double h,
  required double cardW,
  required double screenW,
  required Rect region,
  required List<Rect> hard,
  required List<Rect> soft,
  required Offset focus,
}) {
  if (h > region.height) return null;
  final all = [...hard, ...soft];
  Rect? union;
  for (final r in all) {
    union = union == null ? r : union.expandToInclude(r);
  }
  final anchors = <(double, bool)>[
    for (final r in [...all, if (union != null) union]) ...[(r.bottom + _gap, false), (r.top - _gap, true)],
    (region.top, false),
    (region.bottom, true),
  ];
  final left = (screenW - cardW) / 2;
  final lo = region.top, hi = region.bottom - h;

  _Slot? best;
  for (final (anchor, fromBottom) in anchors) {
    var top = fromBottom ? anchor - h : anchor;
    var fb = fromBottom, a = anchor;
    final c = top.clamp(lo, hi).toDouble();
    if (c != top) {
      top = c;
      fb = false;
      a = c;
    }
    final rect = Rect.fromLTWH(left, top, cardW, h);
    var hd = 0.0, sf = 0.0;
    for (final r in hard) {
      hd += _overlapArea(rect, r.inflate(4));
    }
    for (final r in soft) {
      sf += _overlapArea(rect, r.inflate(4));
    }
    final slot = _Slot(
      anchor: a,
      fromBottom: fb,
      hard: hd < 1 ? 0 : hd,
      soft: sf < 1 ? 0 : sf,
      dist: (rect.center - focus).distance,
    );
    if (best == null || _better(slot, best)) best = slot;
  }
  return best;
}

/// Sitio de la burbuja: borde derecho, donde menos estorbe.
Offset _bubbleSpot({required Rect region, required double screenW, required List<Rect> hard, required List<Rect> soft}) {
  final x = screenW - _bubbleW - _edge;
  final maxY = math.max(region.top, region.bottom - _bubbleH);
  var bestY = region.top;
  var bh = double.infinity, bs = double.infinity, bd = double.infinity;
  for (var y = region.top; y <= maxY + 0.1; y += 36) {
    final rect = Rect.fromLTWH(x, y, _bubbleW, _bubbleH);
    var hd = 0.0, sf = 0.0;
    for (final r in hard) {
      hd += _overlapArea(rect, r.inflate(4));
    }
    for (final r in soft) {
      sf += _overlapArea(rect, r.inflate(4));
    }
    final d = (y + _bubbleH / 2 - region.center.dy).abs();
    final better = hd < bh - 1 || ((hd - bh).abs() <= 1 && (sf < bs - 1 || ((sf - bs).abs() <= 1 && d < bd)));
    if (better) {
      bh = hd;
      bs = sf;
      bd = d;
      bestY = y;
    }
  }
  return Offset(x, bestY);
}

/// Capa del tutorial práctico. Se monta en `MaterialApp.builder`, por encima del Navigator:
/// se ve sobre cualquier pantalla, ventana o diálogo, y no bloquea los toques fuera de su tarjeta.
class TutorialOverlayHost extends ConsumerStatefulWidget {
  const TutorialOverlayHost({super.key});
  @override
  ConsumerState<TutorialOverlayHost> createState() => _HostState();
}

class _HostState extends ConsumerState<TutorialOverlayHost> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final Set<String> _ensured = {};
  Rect? _target;
  List<Rect> _avoid = const [];
  List<Rect> _soft = const [];
  int _rectStep = -1;
  bool _missing = false;
  bool _hasInitial = false;
  _Mode _mode = _Mode.auto;
  int _modeStep = -1;
  Offset? _drag; // posición elegida por el usuario para la burbuja

  @override
  void initState() {
    super.initState();
    // El ticker solo corre mientras el tutorial práctico está activo.
    ref.listenManual<bool>(
      practicalTutorialProvider.select((s) => s.active),
      (_, active) => active ? _start() : _stop(),
      fireImmediately: true,
    );
  }

  void _start() {
    _target = null;
    _avoid = const [];
    _soft = const [];
    _rectStep = -1;
    _mode = _Mode.auto;
    _modeStep = -1;
    _drag = null;
    _ensured.clear();
    if (!_ticker.isActive) _ticker.start();
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Zona de pantalla utilizable: sin barra de estado, sin teclado y sin barra de navegación del sistema.
  Rect _safeRegion(MediaQueryData mq) => Rect.fromLTRB(
        0,
        mq.padding.top + 8,
        mq.size.width,
        mq.size.height - math.max(mq.viewInsets.bottom, mq.padding.bottom) - 8,
      );

  TutorialEnv _env(PracticalState st) {
    final tab = ref.read(homeTabProvider);
    final periods = ref.read(periodsProvider).valueOrNull;
    final hasInitial =
        ref.read(fundFeedProvider).valueOrNull?.any((e) => e.depositKind == DepositKind.initial) ?? _hasInitial;
    _hasInitial = hasInitial;
    return TutorialEnv(
      tab: tab,
      templates: ref.read(templatesProvider).valueOrNull?.length ?? st.baseline.templates,
      periods: periods?.length ?? st.baseline.periods,
      spent: periods?.fold<double>(0, (s, p) => s + p.spent) ?? st.baseline.spent,
      hasInitial: hasInitial,
      statsScope: ref.read(statsScopeProvider),
      base: st.baseline,
      visible: (id) => TutorialRegistry.measure(id, tab) != null,
    );
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    final st = ref.read(practicalTutorialProvider);
    if (!st.active) return;
    final notifier = ref.read(practicalTutorialProvider.notifier);
    if (st.index >= practicalSteps.length) {
      notifier.exit();
      return;
    }
    final step = practicalSteps[st.index];
    final env = _env(st);

    // El usuario ya hizo lo que pedía el paso (o el paso no aplica): avanza solo.
    if ((step.isDone?.call(env) ?? false) || (step.skipIf?.call(env) ?? false)) {
      notifier.next();
      return;
    }

    final missing = step.requires != null && !env.visible(step.requires!);

    Rect? target;
    String? targetId;
    for (final id in missing ? step.missingTargets : step.targets) {
      final r = TutorialRegistry.measure(id, env.tab);
      if (r != null) {
        target = r;
        targetId = id;
        break;
      }
    }
    final avoid = <Rect>[], avoidIds = <String>[], soft = <Rect>[];
    if (!missing) {
      for (final id in step.avoid) {
        final r = TutorialRegistry.measure(id, env.tab);
        if (r != null) {
          avoid.add(r);
          avoidIds.add(id);
        }
      }
      for (final id in step.soft) {
        final r = TutorialRegistry.measure(id, env.tab);
        if (r != null) soft.add(r);
      }
    }

    // Si algo importante quedó fuera de la zona visible (lista larga, teclado), se desplaza lo mínimo necesario, una vez.
    final region = _safeRegion(MediaQuery.of(context));
    void ensure(String id, Rect r) {
      if (r.height > region.height || (r.top >= region.top - 1 && r.bottom <= region.bottom + 1)) return;
      if (!_ensured.add('${st.index}:$id')) return;
      final ctx = TutorialRegistry.contextOf(id, env.tab);
      if (ctx == null || !ctx.mounted) return;
      try {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignmentPolicy: r.bottom > region.bottom
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      } catch (_) {}
    }

    for (var i = 0; i < avoid.length; i++) {
      ensure(avoidIds[i], avoid[i]);
    }
    if (target != null && targetId != null) ensure(targetId, target);

    if (target != _target ||
        !listEquals(avoid, _avoid) ||
        !listEquals(soft, _soft) ||
        st.index != _rectStep ||
        missing != _missing) {
      setState(() {
        _target = target;
        _avoid = avoid;
        _soft = soft;
        _rectStep = st.index;
        _missing = missing;
      });
    }
  }

  void _goHome() => rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);

  void _setMode(int step, _Mode m) => setState(() {
        _mode = m;
        _modeStep = step;
      });

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(practicalTutorialProvider);
    if (!st.active || st.index >= practicalSteps.length) {
      return const Positioned(left: 0, top: 0, child: SizedBox.shrink());
    }
    final step = practicalSteps[st.index];
    final notifier = ref.read(practicalTutorialProvider.notifier);
    final fresh = _rectStep == st.index;
    final target = fresh ? _target : null;
    final hard = <Rect>[if (target != null) target, if (fresh) ..._avoid];
    final soft = fresh ? _soft : const <Rect>[];
    final missing = _missing && fresh;
    final mq = MediaQuery.of(context);
    final region = _safeRegion(mq);
    final screenW = mq.size.width;
    final mode = _modeStep == st.index ? _mode : _Mode.auto;
    final typing = mq.viewInsets.bottom > 0; // el usuario está escribiendo: el mensaje no debe estorbar

    final bodyText = missing && step.missingHint != null ? step.missingHint! : step.body;
    final showGoHome = missing && step.goHomeWhenMissing;

    // ---- Altura de cada variante de tarjeta (medida con el mismo texto que se dibuja) ----
    final cardW = math.min(screenW - 24, 420.0);
    final innerW = cardW - 32;
    final titleH = _textHeight(step.title, _titleStyle, innerW, mq.textScaler);
    final bodyH = _textHeight(bodyText, _bodyStyle, innerW, mq.textScaler);
    final body2H = _textHeight(bodyText, _bodyStyle, innerW, mq.textScaler, maxLines: 2);
    final hFull = 148 + titleH + bodyH;
    final hCompact = 140 + titleH + body2H;

    final focus = target?.center ?? region.center;
    _Slot? slotFor(double h) =>
        _bestSlot(h: h, cardW: cardW, screenW: screenW, region: region, hard: hard, soft: soft, focus: focus);

    // ---- Decisión: tarjeta completa, compacta o burbuja ----
    var bubble = mode == _Mode.minimized || (mode == _Mode.auto && typing && !step.centered);
    var level = _Level.full;
    _Slot? slot;
    var centered = false;

    if (!bubble) {
      if (hard.isEmpty && soft.isEmpty) {
        centered = step.centered; // sin nada que proteger: centro (bienvenida/fin) o arriba
      } else if (mode == _Mode.expanded) {
        slot = slotFor(math.min(hFull, region.height)); // el usuario pidió verlo: se coloca donde menos tape
      } else {
        _Slot? tier2;
        var tier2Level = _Level.compact;
        for (final lv in _Level.values) {
          final s = slotFor(lv == _Level.full ? hFull : hCompact);
          if (s == null) continue;
          if (s.clean) {
            level = lv;
            slot = s;
            break;
          }
          if (s.hard == 0 && tier2 == null) {
            tier2 = s;
            tier2Level = lv;
          }
        }
        if (slot == null && tier2 != null) {
          slot = tier2; // tapa solo zonas "preferentes", nunca las obligatorias
          level = tier2Level;
        }
        if (slot == null) bubble = true; // no hay sitio sin tapar lo importante
      }
    }

    final Widget message;
    if (bubble) {
      final auto = _bubbleSpot(region: region, screenW: screenW, hard: hard, soft: soft);
      final raw = _drag ?? auto;
      final pos = Offset(
        raw.dx.clamp(_edge, math.max(_edge, screenW - _bubbleW - _edge)).toDouble(),
        raw.dy.clamp(region.top, math.max(region.top, region.bottom - _bubbleH)).toDouble(),
      );
      message = Positioned(
        left: pos.dx,
        top: pos.dy,
        width: _bubbleW,
        height: _bubbleH,
        child: _Bubble(
          label: '${st.index + 1}/${practicalSteps.length}',
          onTap: () => _setMode(st.index, _Mode.expanded),
          onDrag: (d) => setState(() => _drag = (_drag ?? pos) + d),
        ),
      );
    } else {
      message = CustomSingleChildLayout(
        delegate: _CardLayout(
          width: cardW,
          safeTop: region.top,
          safeBottom: region.bottom,
          anchor: slot?.anchor,
          fromBottom: slot?.fromBottom ?? false,
          center: centered,
        ),
        child: _StepCard(
          level: level,
          index: st.index,
          total: practicalSteps.length,
          title: step.title,
          body: bodyText,
          manual: step.manual,
          nextLabel: step.nextLabel,
          showGoHome: showGoHome,
          onNext: notifier.next,
          onExit: notifier.exit,
          onGoHome: _goHome,
          onHide: () => _setMode(st.index, _Mode.minimized),
          onExpand: () => _setMode(st.index, _Mode.expanded),
        ),
      );
    }

    return Positioned.fill(
      child: Stack(children: [
        if (target != null)
          Positioned.fromRect(
            rect: target.inflate(6),
            child: IgnorePointer(
              child: TweenAnimationBuilder<double>(
                key: ValueKey('ring-${st.index}'),
                tween: Tween(begin: 0.9, end: 1),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutBack,
                builder: (_, s, child) => Transform.scale(scale: s, child: child),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.emerald, width: 3),
                    boxShadow: [BoxShadow(color: AppColors.emerald.withValues(alpha: 0.45), blurRadius: 14, spreadRadius: 2)],
                  ),
                ),
              ),
            ),
          ),
        message,
      ]),
    );
  }
}

/// Coloca la tarjeta anclando el borde que mira hacia la zona protegida con la altura REAL del hijo,
/// de modo que una estimación imprecisa nunca la empuje encima de lo que debe quedar libre.
class _CardLayout extends SingleChildLayoutDelegate {
  const _CardLayout({
    required this.width,
    required this.safeTop,
    required this.safeBottom,
    this.anchor,
    this.fromBottom = false,
    this.center = false,
  });
  final double width, safeTop, safeBottom;
  final double? anchor;
  final bool fromBottom, center;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: math.max(0, safeBottom - safeTop));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final double y;
    if (center) {
      y = (size.height - child.height) / 2;
    } else if (anchor == null) {
      y = safeTop;
    } else {
      y = fromBottom ? anchor! - child.height : anchor!;
    }
    final maxY = math.max(safeTop, safeBottom - child.height);
    return Offset((size.width - child.width) / 2, y.clamp(safeTop, maxY).toDouble());
  }

  @override
  bool shouldRelayout(_CardLayout o) =>
      o.width != width ||
      o.anchor != anchor ||
      o.fromBottom != fromBottom ||
      o.center != center ||
      o.safeTop != safeTop ||
      o.safeBottom != safeBottom;
}

/// Mensaje plegado: se puede arrastrar a otro lugar y al tocarlo vuelve a abrirse.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.label, required this.onTap, required this.onDrag});
  final String label;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDrag;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Mostrar el tutorial, paso $label',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onPanUpdate: (d) => onDrag(d.delta),
          child: Material(
            color: AppColors.primary,
            elevation: 8,
            shadowColor: const Color(0x660B3D2E),
            borderRadius: BorderRadius.circular(24),
            child: Center(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.school_rounded, size: 18, color: Colors.white),
                const SizedBox(width: 6),
                Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
              ]),
            ),
          ),
        ),
      );
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.level,
    required this.index,
    required this.total,
    required this.title,
    required this.body,
    required this.manual,
    required this.nextLabel,
    required this.showGoHome,
    required this.onNext,
    required this.onExit,
    required this.onGoHome,
    required this.onHide,
    required this.onExpand,
  });
  final _Level level;
  final bool manual, showGoHome;
  final int index, total;
  final String title, body, nextLabel;
  final VoidCallback onNext, onExit, onGoHome, onHide, onExpand;

  @override
  Widget build(BuildContext context) {
    final compact = level == _Level.compact;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: Colors.white,
        elevation: 14,
        shadowColor: const Color(0x660B3D2E),
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          // Con letra muy grande o pantallas bajas la tarjeta se desplaza en vez de desbordarse.
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('Paso ${index + 1} de $total', style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton.icon(
                  onPressed: onHide,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  icon: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: const Text('Ocultar'),
                ),
                TextButton(onPressed: onExit, style: TextButton.styleFrom(visualDensity: VisualDensity.compact), child: const Text('Salir')),
              ]),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: (index + 1) / total, minHeight: 4, backgroundColor: AppColors.mint, color: AppColors.emerald),
              ),
              SizedBox(height: compact ? 8 : 12),
              Text(title, style: _titleStyle),
              const SizedBox(height: 4),
              if (compact)
                InkWell(
                  onTap: onExpand,
                  child: Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: _bodyStyle),
                )
              else
                Text(body, style: _bodyStyle),
              SizedBox(height: compact ? 6 : 8),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (showGoHome)
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: onGoHome,
                    child: const Text('Ir al inicio'),
                  ),
                const SizedBox(width: 8),
                if (manual)
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: onNext,
                    child: Text(nextLabel),
                  )
                else
                  TextButton(onPressed: onNext, child: const Text('Saltar paso')),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}