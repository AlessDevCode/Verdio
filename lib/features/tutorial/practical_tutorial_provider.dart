import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/navigation.dart';
import '../../core/providers.dart';
import '../home/home_navigation.dart';
import '../periods/models.dart';
import '../periods/period_repository.dart';
import '../templates/template_repository.dart';
import 'practical_steps.dart';

class PracticalState {
  const PracticalState({this.active = false, this.index = 0, this.baseline = const TutorialBaseline()});
  final bool active;
  final int index;
  final TutorialBaseline baseline;

  PracticalState copyWith({int? index}) =>
      PracticalState(active: active, index: index ?? this.index, baseline: baseline);
}

/// Estado del tutorial práctico. Vive solo en memoria mientras la app está abierta:
/// el "ya visto" persistente es `tutorialProvider` (profiles.tutorial_completed_at).
/// Se reinicia al cambiar de usuario.
class PracticalTutorialNotifier extends Notifier<PracticalState> {
  @override
  PracticalState build() {
    ref.watch(userIdProvider);
    return const PracticalState();
  }

  Future<void> start() async {
    rootNavigatorKey.currentState?.popUntil((r) => r.isFirst); // arranca siempre desde la pantalla principal
    ref.read(homeTabProvider.notifier).state = 0;
    final base = await _captureBaseline();
    state = PracticalState(active: true, index: 0, baseline: base);
    _enter(0);
  }

  void next() {
    if (!state.active) return;
    final i = state.index + 1;
    if (i >= practicalSteps.length) {
      exit();
    } else {
      state = state.copyWith(index: i);
      _enter(i);
    }
  }

  void exit() => state = const PracticalState();

  /// Deja la app lista para el paso (p. ej. el modo del Resumen).
  void _enter(int i) {
    if (i >= 0 && i < practicalSteps.length) practicalSteps[i].onEnter?.call(ref);
  }

  Future<TutorialBaseline> _captureBaseline() async {
    List<ExpenseTemplate>? templates;
    List<Period>? periods;
    try {
      templates = await ref.read(templatesProvider.future).timeout(const Duration(seconds: 5));
    } catch (_) {}
    try {
      periods = await ref.read(periodsProvider.future).timeout(const Duration(seconds: 5));
    } catch (_) {}
    return TutorialBaseline(
      templates: templates?.length ?? 0,
      periods: periods?.length ?? 0,
      spent: periods?.fold<double>(0, (s, p) => s + p.spent) ?? 0,
    );
  }
}

final practicalTutorialProvider = NotifierProvider<PracticalTutorialNotifier, PracticalState>(PracticalTutorialNotifier.new);