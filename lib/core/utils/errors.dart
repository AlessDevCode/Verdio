import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Mensajes claros para los errores de acceso (en español y sin términos técnicos).
String authMessage(AuthException e) {
  final code = (e.code ?? '').toLowerCase();
  final msg = e.message.toLowerCase();
  if (e is AuthRetryableFetchException) return 'Sin conexión. Revisa tu internet e inténtalo de nuevo.';
  if (code == 'otp_expired' || msg.contains('expired or is invalid') || msg.contains('token has expired')) {
    return 'El código no coincide o ya venció. Revisa los dígitos o pide uno nuevo.';
  }
  if (code == 'invalid_credentials' || msg.contains('invalid login credentials')) return 'Correo o contraseña incorrectos.';
  if (code == 'email_not_confirmed' || msg.contains('not confirmed')) return 'Aún no confirmas tu correo.';
  if (code.contains('rate_limit') || msg.contains('rate limit') || e.statusCode == '429') {
    return 'Demasiados intentos. Espera un minuto y vuelve a intentarlo.';
  }
  if (code == 'weak_password' || msg.contains('weak password')) return 'La contraseña es muy débil. Usa al menos 8 caracteres.';
  if (code == 'same_password' || msg.contains('different from the old')) return 'La nueva contraseña debe ser distinta a la actual.';
  if (code == 'user_already_exists' || msg.contains('already registered')) return 'Ese correo ya tiene una cuenta.';
  return e.message;
}

String friendlyError(Object e) {
  if (e is PostgrestException) {
    if (e.code == '23P01') return 'Las fechas se solapan con otro período existente.';
    if (e.code == '23505') return 'Ese registro ya existe.';
    return e.message;
  }
  if (e is AuthException) return authMessage(e);
  return e.toString().replaceFirst('Exception: ', '');
}

/// Versión que usa un messenger ya capturado: sirve para mostrar un mensaje (p. ej. el resultado de
/// «Deshacer») aunque la pantalla que lo originó ya se haya cerrado.
void showSnackOn(
  ScaffoldMessengerState messenger,
  String message, {
  bool error = false,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? const Color(0xFFC0392B) : const Color(0xFF0B3D2E),
      duration: Duration(seconds: onAction == null ? 4 : 7),
      action: onAction == null
          ? null
          : SnackBarAction(label: actionLabel ?? 'Deshacer', textColor: Colors.white, onPressed: onAction),
    ));
}

void showSnack(
  BuildContext context,
  String message, {
  bool error = false,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  if (!context.mounted) return;
  showSnackOn(ScaffoldMessenger.of(context), message, error: error, actionLabel: actionLabel, onAction: onAction);
}