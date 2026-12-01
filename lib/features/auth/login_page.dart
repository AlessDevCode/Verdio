import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import 'auth_repository.dart';
import 'verify_code_page.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});
  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _signUp = false, _busy = false, _obscure = true;

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      showSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCode(String email, VerifyPurpose purpose) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VerifyCodePage(email: email, purpose: purpose)));

  Future<void> _submit() => _run(() async {
        if (!_form.currentState!.validate()) return;
        final email = _email.text.trim().toLowerCase();
        final repo = ref.read(authRepositoryProvider);
        if (_signUp) {
          final outcome = await repo.signUp(email, _pass.text);
          if (!mounted) return;
          switch (outcome) {
            case SignUpOutcome.signedIn:
              break; // la sesión abre la app sola
            case SignUpOutcome.alreadyRegistered:
              setState(() => _signUp = false);
              showSnack(context, 'Ese correo ya tiene una cuenta. Inicia sesión o recupera tu contraseña.', error: true);
            case SignUpOutcome.needsCode:
              await _openCode(email, VerifyPurpose.signup);
          }
        } else {
          try {
            await repo.signIn(email, _pass.text);
          } on AuthException catch (e) {
            final notConfirmed = e.code == 'email_not_confirmed' || e.message.toLowerCase().contains('not confirmed');
            if (!notConfirmed) rethrow;
            // Cuenta creada pero sin confirmar: se envía un código nuevo y se continúa ahí.
            await repo.resendSignupCode(email);
            if (!mounted) return;
            await _openCode(email, VerifyPurpose.signup);
          }
        }
      });

  Future<void> _forgot() => _run(() async {
        final email = _email.text.trim().toLowerCase();
        if (!_emailRe.hasMatch(email)) throw Exception('Escribe tu correo arriba para enviarte el código.');
        await ref.read(authRepositoryProvider).sendRecoveryCode(email);
        if (!mounted) return;
        await _openCode(email, VerifyPurpose.recovery);
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.forest,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0x24FFFFFF), // blanco al 14 %
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Icon(Icons.eco_rounded, color: Colors.white, size: 34),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Verdio', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
                  Text('Tu dinero, en orden y en calma', style: TextStyle(color: Color(0xFFBFE5D1))),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: const BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(24, 28, 24, 24 + MediaQuery.of(context).viewInsets.bottom),
                child: Form(
                  key: _form,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Text(_signUp ? 'Crear cuenta' : 'Bienvenido de nuevo',
                          key: ValueKey(_signUp),
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: 'Correo', prefixIcon: Icon(Icons.mail_outline_rounded)),
                      validator: (v) => (v == null || !_emailRe.hasMatch(v.trim())) ? 'Correo no válido' : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _pass,
                      obscureText: _obscure,
                      autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
                      onFieldSubmitted: (_) => _busy ? null : _submit(),
                      decoration: InputDecoration(
                        labelText: 'Contraseña',
                        helperText: _signUp ? 'Mínimo 8 caracteres' : null,
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? 'Mostrar contraseña' : 'Ocultar contraseña',
                          icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v == null || v.length < 8) ? 'Mínimo 8 caracteres' : null,
                    ),
                    if (!_signUp)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                          onPressed: _busy ? null : _forgot,
                          child: const Text('¿Olvidaste tu contraseña?'),
                        ),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('Te enviaremos un código de 6 dígitos para confirmar tu correo.',
                            style: TextStyle(color: AppColors.muted, fontSize: 13)),
                      ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : Text(_signUp ? 'Crear cuenta' : 'Iniciar sesión'),
                    ),
                    const SizedBox(height: 16),
                    const Row(children: [
                      Expanded(child: Divider()),
                      Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('o', style: TextStyle(color: AppColors.muted))),
                      Expanded(child: Divider()),
                    ]),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run(() => ref.read(authRepositoryProvider).signInWithGoogle()),
                      icon: const Icon(Icons.g_mobiledata_rounded, size: 32),
                      label: const Text('Continuar con Google'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: _busy ? null : () => setState(() => _signUp = !_signUp),
                      child: Text(_signUp ? '¿Ya tienes cuenta? Inicia sesión' : '¿Primera vez? Crea tu cuenta'),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}