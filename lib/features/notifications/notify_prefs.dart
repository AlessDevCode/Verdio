import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../categories/category_behavior.dart';

/// Preferencias de recordatorios (guardadas en profiles.notify_settings).
class NotifyPrefs {
  const NotifyPrefs({this.enabled = false, this.hour = 9, this.off = const {}});

  /// Interruptor general. Arranca apagado: se activa a propósito.
  final bool enabled;

  /// Hora local a la que se programan los avisos (6 a 22).
  final int hour;

  /// Comportamientos desactivados por el usuario (por nombre del enum).
  final Set<String> off;

  bool behaviorOn(CategoryBehavior b) => !off.contains(b.name);

  NotifyPrefs copyWith({bool? enabled, int? hour, Set<String>? off}) =>
      NotifyPrefs(enabled: enabled ?? this.enabled, hour: hour ?? this.hour, off: off ?? this.off);

  Map<String, dynamic> toJson() => {'enabled': enabled, 'hour': hour, 'off': off.toList()};

  factory NotifyPrefs.fromJson(Object? j) {
    if (j is! Map) return const NotifyPrefs();
    final h = (j['hour'] as num?)?.toInt() ?? 9;
    return NotifyPrefs(
      enabled: j['enabled'] == true,
      hour: h.clamp(6, 22).toInt(),
      off: {for (final v in (j['off'] as List?) ?? const []) v.toString()},
    );
  }
}

class NotifyPrefsNotifier extends AsyncNotifier<NotifyPrefs> {
  @override
  Future<NotifyPrefs> build() async {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return const NotifyPrefs();
    final r = await ref.read(supabaseProvider).from('profiles').select('notify_settings').eq('id', uid).maybeSingle();
    return NotifyPrefs.fromJson(r?['notify_settings']);
  }

  Future<void> save(NotifyPrefs p) async {
    final uid = ref.read(userIdProvider);
    if (uid == null) return;
    await ref.read(supabaseProvider).from('profiles').update({'notify_settings': p.toJson()}).eq('id', uid);
    state = AsyncData(p);
  }
}

final notifyPrefsProvider = AsyncNotifierProvider<NotifyPrefsNotifier, NotifyPrefs>(NotifyPrefsNotifier.new);