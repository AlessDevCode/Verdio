import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import 'auth_repository.dart';

/// Último paso de la recuperación: el código ya validó la identidad, falta elegir la nueva contraseña.
class NewPasswordPage extends ConsumerStatefulWidget {
  const NewPasswordPage({super.key});
  @override
  ConsumerState<NewPasswordPage> createState() => _State();
}

class _State extends ConsumerState<NewPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  bool _busy = false, _obscure = true;

  @override
  void dispose() {
    _p1.dispose();
    _p2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final messenger = ScaffoldMessenger.of(context);
    final flag = ref.read(recoveryInProgressProvider.notifier);
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).updatePassword(_p1.text);
      HapticFeedback.mediumImpact();
      flag.state = false; // la app pasa sola a la pantalla principal
      showSnackOn(messenger, 'Contraseña actualizada');
    } catch (e) {
      if (!mounted) return;
      showSnack(context, friendlyError(e), error: true);
      setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final repo = ref.read(authRepositoryProvider);
    final flag = ref.read(recoveryInProgressProvider.notifier);
    flag.state = false;
    await repo.signOut();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Nueva contraseña'), automaticallyImplyLeading: false),
        body: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
          const Text('Tu identidad ya está verificada. Elige una contraseña nueva para tu cuenta.', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 16),
          Form(
            key: _form,
            child: Column(children: [
              TextFormField(
                controller: _p1,
                obscureText: _obscure,
                autofocus: true,
                autofillHints: const [AutofillHints.newPassword],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Nueva contraseña',
                  helperText: 'Mínimo 8 caracteres',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Mostrar contraseña' : 'Ocultar contraseña',
                    icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) => (v == null || v.length < 8) ? 'Mínimo 8 caracteres' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _p2,
                obscureText: _obscure,
                onFieldSubmitted: (_) => _busy ? null : _save(),
                decoration: const InputDecoration(labelText: 'Repite la contraseña', prefixIcon: Icon(Icons.lock_reset_rounded)),
                validator: (v) => v != _p1.text ? 'Las contraseñas no coinciden' : null,
              ),
            ]),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : const Text('Guardar contraseña'),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: _busy ? null : _cancel,
            child: const Text('Cancelar y salir'),
          ),
        ]),
      );
}