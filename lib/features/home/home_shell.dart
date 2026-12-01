import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../fund/fund_page.dart';
import '../notifications/notification_service.dart';
import '../periods/periods_page.dart';
import '../stats/stats_page.dart';
import '../templates/templates_page.dart';
import '../tutorial/tutorial_launcher.dart';
import '../tutorial/tutorial_provider.dart';
import '../tutorial/tutorial_target.dart';
import 'home_navigation.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});
  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  static const _pages = <Widget>[PeriodsPage(), FundPage(), TemplatesPage(), StatsPage()];
  bool _tutorialShown = false; // una sola vez por sesión de esta pantalla

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Primer inicio de una cuenta nueva: el usuario elige guía rápida, tutorial práctico u omitir.
    ref.listenManual<AsyncValue<bool>>(
      tutorialProvider,
      (_, next) {
        if (_tutorialShown || next.valueOrNull != false) return;
        _tutorialShown = true;
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (mounted) unawaited(launchTutorial(context));
        });
      },
      fireImmediately: true,
    );

    // Recordatorios: al crear el coordinador queda escuchando los cambios de datos y de preferencias.
    ref.read(notificationCoordinatorProvider).schedule(delay: const Duration(seconds: 3));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al volver a la app se recalculan los avisos con el estado más reciente.
    if (state == AppLifecycleState.resumed) ref.read(notificationCoordinatorProvider).schedule();
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(homeTabProvider);
    return Scaffold(
      body: IndexedStack(index: index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) {
          HapticFeedback.selectionClick();
          ref.read(homeTabProvider.notifier).state = i;
        },
        destinations: const [
          TutorialTarget(
            id: 'nav.periods',
            child: NavigationDestination(icon: Icon(Icons.event_note_outlined), selectedIcon: Icon(Icons.event_note_rounded), label: 'Períodos'),
          ),
          TutorialTarget(
            id: 'nav.fund',
            child: NavigationDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings_rounded), label: 'Caja'),
          ),
          TutorialTarget(
            id: 'nav.templates',
            child: NavigationDestination(icon: Icon(Icons.copy_all_outlined), selectedIcon: Icon(Icons.copy_all_rounded), label: 'Plantillas'),
          ),
          TutorialTarget(
            id: 'nav.stats',
            child: NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights_rounded), label: 'Resumen'),
          ),
        ],
      ),
    );
  }
}