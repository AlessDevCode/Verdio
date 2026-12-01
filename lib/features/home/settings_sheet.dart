import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';
import '../currency/currency.dart';
import '../currency/currency_change_sheet.dart';
import '../notifications/notification_settings_sheet.dart';
import '../notifications/notify_prefs.dart';
import '../tutorial/tutorial_launcher.dart';
import '../tutorial/tutorial_target.dart';

/// [context] debe ser el de la página que abre los ajustes: se reutiliza para relanzar el tutorial
/// y para abrir los ajustes de recordatorios.
void showSettingsSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _SettingsSheet(pageContext: context),
    );

class _SettingsSheet extends ConsumerWidget {
  const _SettingsSheet({required this.pageContext});
  final BuildContext pageContext;

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cerrar sesión?'),
        content: const Text('Tus datos quedan guardados en tu cuenta. Podrás volver a entrar cuando quieras.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar sesión'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final repo = ref.read(authRepositoryProvider);
    Navigator.pop(context);
    await repo.signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final email = ref.watch(supabaseProvider).auth.currentUser?.email ?? '';
    final currencies = ref.watch(currenciesProvider).valueOrNull ?? const <Currency>[];
    final selected = ref.watch(currentCurrencyProvider).code;
    final prefs = ref.watch(notifyPrefsProvider).valueOrNull ?? const NotifyPrefs();

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          TutorialTarget(
            id: 'settings.account',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(backgroundColor: AppColors.mint, child: Icon(Icons.person_rounded, color: AppColors.primary)),
              title: const Text('Mi cuenta', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(email),
              trailing: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size(0, 48)),
                onPressed: () => _logout(context, ref),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Salir'),
              ),
            ),
          ),
          const Divider(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(backgroundColor: AppColors.mint, child: Icon(Icons.school_outlined, color: AppColors.primary)),
            title: const Text('Ver tutorial', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Guía rápida o tutorial práctico paso a paso'),
            onTap: () {
              Navigator.pop(context);
              if (pageContext.mounted) launchTutorial(pageContext);
            },
          ),
          TutorialTarget(
            id: 'settings.notifications',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(
                backgroundColor: AppColors.mint,
                child: Icon(Icons.notifications_active_outlined, color: AppColors.primary),
              ),
              title: const Text('Recordatorios', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(prefs.enabled ? 'Activados · a las ${prefs.hour}:00' : 'Desactivados · avisos según la categoría'),
              onTap: () {
                Navigator.pop(context);
                if (pageContext.mounted) showNotificationSettingsSheet(pageContext);
              },
            ),
          ),
          const TutorialTarget(
            id: 'settings.currency',
            child: Padding(
              padding: EdgeInsets.only(top: 12, bottom: 4),
              child: Text('Moneda', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.forest)),
            ),
          ),
          for (final c in currencies)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: SizedBox(
                width: 36,
                child: Text(c.symbol, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primary)),
              ),
              title: Text('${c.code} · ${c.name}'),
              subtitle: Text(MoneyFormat.of(c).format(1234.5)),
              trailing: c.code == selected ? const Icon(Icons.check_circle_rounded, color: AppColors.emerald) : null,
              // Cambiar de moneda abre el selector: convertir montos o solo cambiar el símbolo.
              onTap: c.code == selected ? null : () => showCurrencyChangeSheet(context, c),
            ),
        ],
      ),
    );
  }
}