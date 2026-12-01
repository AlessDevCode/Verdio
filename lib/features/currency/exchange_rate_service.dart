import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tipo de cambio SUGERIDO (open.er-api.com, sin clave; la fuente exige citarla).
/// Es solo una ayuda: el usuario siempre puede corregirlo antes de convertir.
/// Devuelve null si no hay conexión o la moneda no está disponible.
class ExchangeRateService {
  /// Unidades de [to] por 1 unidad de [from].
  Future<double?> fetch(String from, String to) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse('https://open.er-api.com/v6/latest/$from'));
      final res = await req.close().timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      if (json['result'] != 'success') return null;
      final rate = (json['rates'] as Map<String, dynamic>)[to];
      return rate is num && rate > 0 ? rate.toDouble() : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

final suggestedRateProvider =
    FutureProvider.autoDispose.family<double?, ({String from, String to})>((ref, pair) => ExchangeRateService().fetch(pair.from, pair.to));