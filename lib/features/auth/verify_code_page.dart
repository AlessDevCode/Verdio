import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import 'auth_repository.dart';

const kOtpLength = 6; // debe coincidir con «Email OTP Length» en Supabase

enum VerifyPurpose { signup, recovery }

class VerifyCodePage extends ConsumerStatefulWidget {
  const VerifyCodePage({super.key, required this.email, required this.purpose});
  final String email;
  final VerifyPurpose purpose;
  @override
  ConsumerState<VerifyCodePage> createState() => _State();
}

class _State extends ConsumerState<VerifyCodePage> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  Timer? _timer;
  int _cooldown = 60;
  bool _busy = false;
  String? _error;

  bool get _isRecovery => widget.purpose == VerifyPurpose.recovery;

  @override
  void initState() {
    super.initState();
    _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Espera de 60 s entre reenvíos (evita límites de envío de correo).
  void _tick() {
    _timer?.cancel();
    _cooldown = 60;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_cooldown <= 1) {
        t.cancel();
        setState(() => _cooldown = 0);
      } else {
        setState(() => _cooldown--);
      }
    });
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != kOtpLength || _busy) return;
    final repo = ref.read(authRepositoryProvider);
    final recoveryFlag = ref.read(recoveryInProgressProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    // Se marca antes: al llegar la sesión, la app ya sabe que debe pedir la nueva contraseña.
    if (_isRecovery) recoveryFlag.state = true;
    try {
      if (_isRecovery) {
        await repo.verifyRecoveryCode(widget.email, code);
      } else {
        await repo.verifySignupCode(widget.email, code);
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.of(context).popUntil((r) => r.isFirst); // la sesión abre la app o la pantalla de nueva contraseña
    } catch (e) {
      if (_isRecovery) recoveryFlag.state = false;
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _busy = false;
        _error = friendlyError(e);
      });
      _code.selection = TextSelection(baseOffset: 0, extentOffset: _code.text.length);
      _focus.requestFocus();
    }
  }

  Future<void> _resend() async {
    if (_cooldown > 0 || _busy) return;
    final repo = ref.read(authRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_isRecovery) {
        await repo.sendRecoveryCode(widget.email);
      } else {
        await repo.resendSignupCode(widget.email);
      }
      if (!mounted) return;
      _code.clear();
      _tick();
      showSnack(context, 'Te enviamos un código nuevo. Usa el más reciente.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _code.text.length == kOtpLength;
    return Scaffold(
      appBar: AppBar(title: Text(_isRecovery ? 'Recupera tu contraseña' : 'Confirma tu correo')),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
        const Center(
          child: CircleAvatar(radius: 34, backgroundColor: AppColors.mint, child: Icon(Icons.mark_email_unread_outlined, size: 34, color: AppColors.primary)),
        ),
        const SizedBox(height: 16),
        Text('Escribe el código de $kOtpLength dígitos que enviamos a',
            textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
        Text(widget.email, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.forest, fontSize: 16)),
        const SizedBox(height: 20),
        TextField(
          controller: _code,
          focusNode: _focus,
          autofocus: true,
          enabled: !_busy,
          maxLength: kOtpLength,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 10, color: AppColors.forest),
          onChanged: (v) {
            setState(() => _error = null);
            if (v.length == kOtpLength) _verify(); // se confirma solo al completar los dígitos
          },
          decoration: InputDecoration(counterText: '', hintText: '• ' * kOtpLength, errorText: _error, errorMaxLines: 3),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: ready && !_busy ? _verify : null,
          child: _busy
              ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : const Text('Confirmar'),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _cooldown > 0 || _busy ? null : _resend,
          child: Text(_cooldown > 0 ? 'Reenviar código en ${_cooldown}s' : 'Reenviar código'),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Usar otro correo'),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Si no lo ves, revisa la carpeta de spam. El código vence pronto: si no funciona, pide uno nuevo.',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
        ),
      ]),
    );
  }
}