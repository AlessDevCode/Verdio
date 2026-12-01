import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'practical_tutorial_provider.dart';
import 'tutorial_provider.dart';
import 'tutorial_sheet.dart';

enum TutorialMode { quick, practical }

/// Punto de entrada único del tutorial (primer inicio y Ajustes): el usuario elige el modo u omite.
/// Se marca como visto salga como salga, así nunca vuelve a aparecer solo.
Future<void> launchTutorial(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final mode = await showModalBottomSheet<TutorialMode>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const TutorialModeSheet(),
  );
  await container.read(tutorialProvider.notifier).markSeen();
  if (mode == null || !context.mounted) return;
  switch (mode) {
    case TutorialMode.quick:
      await showTutorial(context); // la guía rápida de 6 tarjetas, sin cambios
    case TutorialMode.practical:
      await container.read(practicalTutorialProvider.notifier).start();
  }
}

class TutorialModeSheet extends StatelessWidget {
  const TutorialModeSheet({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('¿Cómo quieres aprender Verdio?',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
          const SizedBox(height: 4),
          const Text('Puedes salir en cualquier momento.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 16),
          _ModeCard(
            icon: Icons.slideshow_rounded,
            title: 'Guía rápida',
            subtitle: 'Un repaso visual en 6 tarjetas. Ideal si quieres entender la idea en un minuto.',
            onTap: () => Navigator.pop(context, TutorialMode.quick),
          ),
          const SizedBox(height: 12),
          _ModeCard(
            icon: Icons.touch_app_rounded,
            title: 'Tutorial práctico paso a paso',
            subtitle:
                'Te guío sobre la app real: creas tu plantilla, tu primer período y recorres la Caja, el Resumen y los Ajustes. Unos 5 minutos.',
            badge: 'Recomendado',
            onTap: () => Navigator.pop(context, TutorialMode.practical),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Omitir por ahora')),
        ]),
      );
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({required this.icon, required this.title, required this.subtitle, required this.onTap, this.badge});
  final IconData icon;
  final String title, subtitle;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AppCard(
        onTap: onTap,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(backgroundColor: AppColors.mint, child: Icon(icon, color: AppColors.primary)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                if (badge != null) Pill(badge!, color: AppColors.emerald, filled: true),
              ]),
              const SizedBox(height: 4),
              Text(subtitle, style: const TextStyle(color: AppColors.muted, height: 1.3)),
            ]),
          ),
        ]),
      );
}