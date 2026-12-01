import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';

/// Pestaña activa del HomeShell: 0 Períodos · 1 Caja · 2 Plantillas · 3 Resumen.
/// Vive en un provider para que otras partes (p. ej. el tutorial) puedan navegar entre pestañas.
/// Se reinicia al cambiar de usuario.
final homeTabProvider = StateProvider<int>((ref) {
  ref.watch(userIdProvider);
  return 0;
});