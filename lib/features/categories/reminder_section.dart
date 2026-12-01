import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calendar.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/common.dart';
import '../notifications/notification_service.dart';
import '../notifications/notify_prefs.dart';
import '../periods/models.dart';
import 'category_behavior.dart';

/// Aviso discreto dentro de la tarjeta de una partida (sin ventanas ni interrupciones).
class InsightChip extends StatelessWidget {
  const InsightChip(this.insight, {super.key});
  final ItemInsight insight;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (insight.level) {
      InsightLevel.info => (AppColors.primary, Icons.schedule_rounded),
      InsightLevel.warn => (AppColors.amber, Icons.warning_amber_rounded),
      InsightLevel.danger => (AppColors.danger, Icons.error_outline_rounded),
    };
    return Semantics(
      label: insight.text,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(child: Text(insight.text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color))),
        ]),
      ),
    );
  }
}

/// Ajuste de recordatorios de una partida: se muestra al crearla o editarla.
class ReminderSection extends ConsumerWidget {
  const ReminderSection({
    super.key,
    required this.period,
    required this.categoryName,
    required this.reminder,
    required this.dueDate,
    required this.onReminder,
    required this.onDueDate,
  });
  final Period period;
  final String? categoryName, reminder;
  final DateTime? dueDate;
  final ValueChanged<String?> onReminder;
  final ValueChanged<DateTime?> onDueDate;

  Future<void> _pickDate(BuildContext context) async {
    final t = dateOnly(DateTime.now());
    final first = period.start, last = addDays(period.end, 60);
    final initial = dueDate ?? (t.isBefore(first) ? first : (t.isAfter(last) ? last : t));
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      locale: const Locale('es'),
      helpText: 'Fecha de vencimiento',
    );
    if (d != null) onDueDate(dateOnly(d));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = behaviorOfName(categoryName);
    final off = reminder == 'off', forced = reminder == 'on';
    final active = !off && (forced || base != CategoryBehavior.none);
    final showDue = !off && (forced || base == CategoryBehavior.payment || base == CategoryBehavior.scheduled);
    final notifyOn = ref.watch(notifyPrefsProvider).valueOrNull?.enabled ?? false;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.mint.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.notifications_none_rounded, color: AppColors.primary),
          const SizedBox(width: 8),
          const Expanded(child: Text('Recordatorios', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest))),
          Pill(base.label, color: base == CategoryBehavior.none ? AppColors.muted : AppColors.primary),
        ]),
        const SizedBox(height: 6),
        Text(base.description, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'auto', label: Text('Auto')),
            ButtonSegment(value: 'on', label: Text('Siempre')),
            ButtonSegment(value: 'off', label: Text('Nunca')),
          ],
          selected: {reminder ?? 'auto'},
          onSelectionChanged: (s) => onReminder(s.first == 'auto' ? null : s.first),
        ),
        if (showDue) ...[
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _pickDate(context),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Fecha de vencimiento (opcional)',
                suffixIcon: dueDate == null
                    ? const Icon(Icons.event_rounded)
                    : IconButton(tooltip: 'Quitar fecha', icon: const Icon(Icons.close_rounded), onPressed: () => onDueDate(null)),
              ),
              child: Text(dueDate == null ? 'Sin fecha: usa el cierre del período' : longDate(dueDate!)),
            ),
          ),
        ],
        if (active && !notifyOn) ...[
          const SizedBox(height: 8),
          Row(children: [
            const Expanded(
              child: Text('Los avisos del celular están desactivados.', style: TextStyle(color: AppColors.amber, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => enableNotificationsFlow(context, ref),
              child: const Text('Activar'),
            ),
          ]),
        ],
      ]),
    );
  }
}