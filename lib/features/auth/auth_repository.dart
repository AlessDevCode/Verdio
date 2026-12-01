import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/env.dart';
import '../../core/providers.dart';

enum SignUpOutcome { signedIn, needsCode, alreadyRegistered }

class AuthRepository {
  AuthRepository(this._c);
  final SupabaseClient _c;

  Future<void> signIn(String email, String password) => _c.auth.signInWithPassword(email: email, password: password);

  /// Solo correo y contraseña. Con «Confirm email» activo, Supabase envía un código de 6 dígitos.
  Future<SignUpOutcome> signUp(String email, String password) async {
    final r = await _c.auth.signUp(email: email, password: password);
    if (r.session != null) return SignUpOutcome.signedIn;
    // Un correo ya confirmado no devuelve error (por privacidad), pero llega sin identidades y sin enviar código.
    if (r.user != null && (r.user!.identities?.isEmpty ?? false)) return SignUpOutcome.alreadyRegistered;
    return SignUpOutcome.needsCode;
  }

  Future<void> verifySignupCode(String email, String code) =>
      _c.auth.verifyOTP(email: email, token: code, type: OtpType.signup);

  Future<void> resendSignupCode(String email) => _c.auth.resend(type: OtpType.signup, email: email);

  /// Recuperación por código (sin enlaces ni configuración de deep links).
  Future<void> sendRecoveryCode(String email) => _c.auth.resetPasswordForEmail(email);

  Future<void> verifyRecoveryCode(String email, String code) =>
      _c.auth.verifyOTP(email: email, token: code, type: OtpType.recovery);

  Future<void> updatePassword(String password) => _c.auth.updateUser(UserAttributes(password: password));

  /// Google nativo -> idToken -> Supabase (sin redirecciones web).
  Future<void> signInWithGoogle() async {
    final google = GoogleSignIn(
      clientId: Env.googleIosClientId.isEmpty ? null : Env.googleIosClientId,
      serverClientId: Env.googleWebClientId.isEmpty ? null : Env.googleWebClientId,
    );
    final account = await google.signIn();
    if (account == null) return; // el usuario canceló
    final tokens = await account.authentication;
    final idToken = tokens.idToken;
    if (idToken == null) throw Exception('Google no devolvió un idToken. Revisa GOOGLE_WEB_CLIENT_ID.');
    await _c.auth.signInWithIdToken(provider: OAuthProvider.google, idToken: idToken, accessToken: tokens.accessToken);
  }

  Future<void> signOut() async {
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await _c.auth.signOut();
  }
}

final authRepositoryProvider = Provider((ref) => AuthRepository(ref.watch(supabaseProvider)));

/// true mientras el usuario valida el código de recuperación y elige su nueva contraseña:
/// evita que la app lo lleve a la pantalla principal antes de terminar.
final recoveryInProgressProvider = StateProvider<bool>((_) => false);