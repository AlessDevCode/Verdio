import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import '../categories/category_behavior.dart';
import 'notification_service.dart';
import 'notify_prefs.dart';

void showNotificationSettingsSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const NotificationSettingsSheet(),
    );

class NotificationSettingsSheet extends ConsumerWidget {
  const NotificationSettingsSheet({super.key});

  static const _hours = [8, 9, 12, 18, 20];
  static const _behaviors = [
    CategoryBehavior.payment,
    CategoryBehavior.scheduled,
    CategoryBehavior.pace,
    CategoryBehavior.limit,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(notifyPrefsProvider).valueOrNull ?? const NotifyPrefs();
    final service = ref.read(notificationServiceProvider);

    Future<void> save(NotifyPrefs p) async {
      try {
        await ref.read(notifyPrefsProvider.notifier).save(p);
      } catch (e) {
        if (context.mounted) showSnack(context, friendlyError(e), error: true);
      }
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
        Text('Recordatorios', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
        const SizedBox(height: 4),
        const Text(
          'Avisos discretos según la categoría de cada partida. Nunca más de 3 por día y sin importes en la pantalla de bloqueo.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Avisos en el celular', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(service.supported ? 'Se programan con tus datos y se actualizan solos.' : 'Disponible solo en Android e iOS.'),
          value: prefs.enabled,
          onChanged: !service.supported
              ? null
              : (v) => v ? enableNotificationsFlow(context, ref) : save(prefs.copyWith(enabled: false)),
        ),
        if (prefs.enabled) ...[
          FutureBuilder<bool>(
            future: service.permissionGranted(),
            builder: (_, snap) => snap.data == false
                ? const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'El sistema tiene bloqueadas las notificaciones de Verdio. Actívalas desde los ajustes del teléfono.',
                      style: TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          const Text('Hora de los avisos', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.forest)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final h in _hours)
              ChoiceChip(label: Text('$h:00'), selected: prefs.hour == h, showCheckmark: false, onSelected: (_) => save(prefs.copyWith(hour: h))),
          ]),
          const SizedBox(height: 14),
          const Text('Qué quieres que te avise', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.forest)),
          for (final b in _behaviors)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(b.icon, color: AppColors.primary),
              title: Text(b.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${b.examples}\n${b.description}', style: const TextStyle(fontSize: 12)),
              isThreeLine: true,
              value: prefs.behaviorOn(b),
              onChanged: (v) => save(prefs.copyWith(off: {...prefs.off}..remove(b.name)..addAll(v ? const [] : [b.name]))),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'Otros no avisa por defecto: actívalo partida por partida con «Siempre».',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Enviar notificación de prueba'),
            onPressed: () async {
              try {
                await service.showTest();
              } catch (e) {
                if (context.mounted) showSnack(context, friendlyError(e), error: true);
              }
            },
          ),
        ],
      ]),
    );
  }
}