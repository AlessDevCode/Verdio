import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../core/providers.dart';
import '../../core/utils/errors.dart';
import '../expenses/expense_repository.dart';
import '../periods/models.dart';
import '../periods/period_repository.dart';
import 'notification_planner.dart';
import 'notify_prefs.dart';

/// Envoltorio del plugin de notificaciones locales (solo Android e iOS).
class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'verdio_reminders',
      'Recordatorios de partidas',
      channelDescription: 'Avisos discretos según la categoría de cada partida',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
    iOS: DarwinNotificationDetails(),
  );

  bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      // El permiso se pide a propósito, en el momento de valor: no al iniciar.
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    );
    await _plugin.initialize(settings);
    _ready = true;
  }

  Future<bool> permissionGranted() async {
    if (!supported) return false;
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return (await android.areNotificationsEnabled()) ?? false;
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) return (await ios.checkPermissions())?.isEnabled ?? false;
    return false;
  }

  Future<bool> requestPermission() async {
    if (!supported) return false;
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return (await android.requestNotificationsPermission()) ?? false;
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) return (await ios.requestPermissions(alert: true, badge: false, sound: true)) ?? false;
    return false;
  }

  /// Se programa el instante absoluto: la hora local se pasa a UTC y no depende de la zona del dispositivo.
  tz.TZDateTime _asUtc(DateTime local) {
    final u = local.toUtc();
    return tz.TZDateTime.utc(u.year, u.month, u.day, u.hour, u.minute);
  }

  /// Reemplaza todos los avisos pendientes por el plan indicado.
  Future<void> sync(List<PlannedNotification> planned) async {
    if (!supported) return;
    await _init();
    await _plugin.cancelAll();
    for (final n in planned) {
      await _plugin.zonedSchedule(
        n.id,
        n.title,
        n.body,
        _asUtc(n.when),
        _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle, // sin permiso de alarmas exactas
      );
    }
  }

  Future<void> cancelAll() async {
    if (!supported) return;
    await _init();
    await _plugin.cancelAll();
  }

  Future<void> showTest() async {
    await _init();
    await _plugin.show(1, 'Verdio', 'Así se verán tus recordatorios.', _details);
  }
}

final notificationServiceProvider = Provider((_) => NotificationService());

class _HistoryStore {
  String _key(String uid) => 'verdio.notify.$uid';

  Future<Map<String, DateTime>> load(String uid) async {
    final raw = (await SharedPreferences.getInstance()).getString(_key(uid));
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {for (final e in m.entries) e.key: DateTime.parse(e.value as String)};
    } catch (_) {
      return {};
    }
  }

  Future<void> save(String uid, Map<String, DateTime> h) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key(uid), jsonEncode({for (final e in h.entries) e.key: e.value.toIso8601String()}));
  }
}

/// Mantiene sincronizados los avisos con los datos. Los cambios se agrupan (2 s) para no recalcular de más.
class NotificationCoordinator {
  NotificationCoordinator(this._ref);
  final Ref _ref;
  final _store = _HistoryStore();
  Timer? _debounce;
  bool _running = false, _again = false;

  void schedule({Duration delay = const Duration(seconds: 2)}) {
    _debounce?.cancel();
    _debounce = Timer(delay, run);
  }

  Future<void> run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      await _runOnce();
    } catch (e) {
      debugPrint('No se pudieron sincronizar los recordatorios: $e');
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        schedule(delay: Duration.zero);
      }
    }
  }

  Future<void> _runOnce() async {
    final service = _ref.read(notificationServiceProvider);
    if (!service.supported) return;
    final uid = _ref.read(userIdProvider);
    if (uid == null) {
      await service.cancelAll();
      return;
    }
    final prefs = await _ref.read(notifyPrefsProvider.future);
    if (!prefs.enabled || !await service.permissionGranted()) {
      await service.cancelAll();
      return;
    }
    final periods = (await _ref.read(periodsProvider.future)).where((p) => !p.isClosed).toList();
    if (periods.isEmpty) {
      await service.cancelAll();
      return;
    }
    final byId = {for (final p in periods) p.id: p};
    final rows = await _ref.read(supabaseProvider).from('period_item_summary').select().inFilter('period_id', byId.keys.toList());
    final cats = {for (final c in await _ref.read(categoriesProvider.future)) c.id: c.name};

    final items = <PlanItem>[];
    for (final r in rows) {
      final period = byId[r['period_id'] as String];
      if (period == null) continue;
      final item = PeriodItem.fromMap(r);
      items.add(PlanItem(period: period, item: item, spent: num0(r['spent']), categoryName: cats[item.categoryId]));
    }

    final result = buildNotificationPlan(items: items, prefs: prefs, history: await _store.load(uid));
    await service.sync(result.planned);
    await _store.save(uid, result.history);
  }

  void dispose() => _debounce?.cancel();
}

final notificationCoordinatorProvider = Provider<NotificationCoordinator>((ref) {
  final c = NotificationCoordinator(ref);
  // Cada operación financiera invalida los períodos: eso dispara el recálculo.
  ref.listen<AsyncValue<List<Period>>>(periodsProvider, (_, n) {
    if (n.hasValue) c.schedule();
  });
  ref.listen<AsyncValue<NotifyPrefs>>(notifyPrefsProvider, (_, n) {
    if (n.hasValue) c.schedule(delay: const Duration(milliseconds: 300));
  });
  ref.listen<String?>(userIdProvider, (_, __) => c.schedule(delay: const Duration(milliseconds: 300)));
  ref.onDispose(c.dispose);
  return c;
});

/// Pide el permiso del sistema y enciende los recordatorios. Se usa desde Ajustes y desde las partidas.
Future<bool> enableNotificationsFlow(BuildContext context, WidgetRef ref) async {
  final service = ref.read(notificationServiceProvider);
  if (!service.supported) {
    showSnack(context, 'Los recordatorios del celular solo están disponibles en Android e iOS.', error: true);
    return false;
  }
  try {
    final granted = await service.requestPermission();
    if (!context.mounted) return false;
    if (!granted) {
      showSnack(context, 'Permiso denegado. Actívalo en los ajustes del sistema para recibir avisos.', error: true);
      return false;
    }
    final prefs = await ref.read(notifyPrefsProvider.future);
    await ref.read(notifyPrefsProvider.notifier).save(prefs.copyWith(enabled: true));
    if (context.mounted) showSnack(context, 'Recordatorios activados');
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, friendlyError(e), error: true);
    return false;
  }
}