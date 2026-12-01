import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';

/// Estado del tutorial inicial: `true` = ya visto u omitido, `false` = usuario nuevo.
/// Se persiste en `profiles.tutorial_completed_at`.
/// Ante cualquier duda (sin sesión, sin perfil, error de red) devuelve `true`: nunca se muestra por error.
class TutorialNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return true;
    final row = await ref
        .read(supabaseProvider)
        .from('profiles')
        .select('tutorial_completed_at')
        .eq('id', uid)
        .maybeSingle();
    return row == null || row['tutorial_completed_at'] != null;
  }

  /// Marca el tutorial como completado u omitido. Es idempotente.
  /// Es optimista: si falla el guardado, el tutorial podría reaparecer en el próximo inicio.
  Future<void> markSeen() async {
    if (state.valueOrNull != false) return; // ya visto, o aún sin cargar
    final uid = ref.read(userIdProvider);
    if (uid == null) return;
    state = const AsyncData(true);
    try {
      await ref
          .read(supabaseProvider)
          .from('profiles')
          .update({'tutorial_completed_at': DateTime.now().toUtc().toIso8601String()}).eq('id', uid);
    } catch (e) {
      debugPrint('No se pudo guardar el estado del tutorial: $e');
    }
  }
}

final tutorialProvider = AsyncNotifierProvider<TutorialNotifier, bool>(TutorialNotifier.new);