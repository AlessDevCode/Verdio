import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:verdio/core/navigation.dart';
import 'package:verdio/core/providers.dart';
import 'package:verdio/core/theme/app_theme.dart';
import 'package:verdio/features/auth/auth_repository.dart';
import 'package:verdio/features/auth/login_page.dart';
import 'package:verdio/features/auth/new_password_page.dart';
import 'package:verdio/features/home/home_shell.dart';
import 'package:verdio/features/tutorial/tutorial_overlay.dart';

/// Widget raíz de la aplicación.
class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Verdio',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        navigatorKey: rootNavigatorKey,
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // La capa del tutorial práctico va por encima del Navigator: cubre pantallas, ventanas y diálogos.
        builder: (context, child) => Stack(
          fit: StackFit.expand,
          children: [child ?? const SizedBox.shrink(), const TutorialOverlayHost()],
        ),
        home: const _AuthGate(),
      );
}

/// Muestra el acceso, la nueva contraseña (recuperación) o la app según el estado de la sesión.
class _AuthGate extends ConsumerWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Si se cierra la sesión, se limpia cualquier recuperación a medias.
    ref.listen(sessionProvider, (_, next) {
      if (next.valueOrNull == null) ref.read(recoveryInProgressProvider.notifier).state = false;
    });
    final session = ref.watch(sessionProvider);
    final recovering = ref.watch(recoveryInProgressProvider);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: session.when(
        data: (s) => s == null
            ? const LoginPage(key: ValueKey('login'))
            : (recovering ? const NewPasswordPage(key: ValueKey('new-password')) : const HomeShell(key: ValueKey('home'))),
        loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, __) => const LoginPage(key: ValueKey('login-error')),
      ),
    );
  }
}