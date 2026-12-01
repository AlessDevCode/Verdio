import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../fund/fund_repository.dart';
import '../periods/period_repository.dart';
import '../templates/template_repository.dart';

class Currency {
  const Currency({
    required this.code,
    required this.name,
    required this.symbol,
    required this.decimals,
    required this.locale,
    this.decimalSep = '.',
    this.groupSep = ',',
    this.symbolAfter = false,
  });
  final String code, name, symbol, locale, decimalSep, groupSep;
  final int decimals;
  final bool symbolAfter;

  factory Currency.fromJson(Map<String, dynamic> j) => Currency(
        code: j['code'] as String,
        name: j['name'] as String,
        symbol: j['symbol'] as String,
        decimals: (j['decimals'] as num?)?.toInt() ?? 2,
        locale: (j['locale'] as String?) ?? 'en_US',
        decimalSep: (j['decimalSep'] as String?) ?? '.',
        groupSep: (j['groupSep'] as String?) ?? ',',
        symbolAfter: j['symbolAfter'] == true,
      );

  static const fallback = Currency(code: 'USD', name: 'US Dollar', symbol: r'$', decimals: 2, locale: 'en_US');
}

/// Formato de montos propio: no depende de los datos de idioma del dispositivo, así que el símbolo,
/// los separadores y la posición son siempre los de la moneda configurada (p. ej. «S/ 5,184.45»).
class MoneyFormat {
  const MoneyFormat({
    required this.symbol,
    required this.decimals,
    this.decimalSep = '.',
    this.groupSep = ',',
    this.symbolAfter = false,
  });

  factory MoneyFormat.of(Currency c) => MoneyFormat(
        symbol: c.symbol,
        decimals: c.decimals,
        decimalSep: c.decimalSep,
        groupSep: c.groupSep,
        symbolAfter: c.symbolAfter,
      );

  final String symbol, decimalSep, groupSep;
  final int decimals;
  final bool symbolAfter;

  static const _nbsp = '\u00A0'; // espacio que no se parte entre líneas
  static final _group = RegExp(r'\B(?=(\d{3})+(?!\d))');
  static final _hasLetter = RegExp(r'[A-Za-z]');

  String format(num value) {
    if (!value.isFinite) return '—';
    final d = decimals.clamp(0, 4);
    final scale = math.pow(10, d).toInt();
    final units = (value.abs() * scale).round();
    final whole = (units ~/ scale).toString().replaceAllMapped(_group, (_) => groupSep);
    final frac = d == 0 ? '' : '$decimalSep${(units % scale).toString().padLeft(d, '0')}';
    final number = '$whole$frac';
    final sign = value < 0 && units > 0 ? '-' : '';
    if (symbolAfter) return '$sign$number$_nbsp$symbol';
    return '$sign$symbol${_hasLetter.hasMatch(symbol) ? _nbsp : ''}$number';
  }
}

/// Carga assets/currencies.json (una sola vez).
final currenciesProvider = FutureProvider<List<Currency>>((ref) async {
  final raw = await rootBundle.loadString('assets/currencies.json');
  return (jsonDecode(raw) as List).map((e) => Currency.fromJson(e as Map<String, dynamic>)).toList();
});

/// Moneda elegida por el usuario (profiles.currency_code).
/// Solo cambia a través de [change], que lo hace de forma atómica en el servidor.
class CurrencyCodeNotifier extends AsyncNotifier<String> {
  @override
  Future<String> build() async {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return 'USD';
    final r = await ref.read(supabaseProvider).from('profiles').select('currency_code').eq('id', uid).maybeSingle();
    return (r?['currency_code'] as String?) ?? 'USD';
  }

  /// [convert] = true: reescala todos los montos guardados con [rate] (unidades de [to] por 1 de [from]).
  /// [convert] = false: solo cambia la moneda con la que se muestran.
  /// Los datos se recargan ANTES de publicar la nueva moneda, para no mezclar números viejos con el símbolo nuevo.
  Future<void> change({required String from, required Currency to, required bool convert, double? rate}) async {
    await ref.read(supabaseProvider).rpc('change_currency', params: {
      'p_from': from,
      'p_to': to.code,
      'p_convert': convert,
      'p_rate': convert ? rate : null,
      'p_decimals': to.decimals.clamp(0, 2),
    });

    invalidateFinanceFrom(ref);
    try {
      await Future.wait([
        ref.read(periodsProvider.future),
        ref.read(fundFeedProvider.future),
        ref.read(fundBalanceProvider.future),
        ref.read(templatesProvider.future),
      ]);
    } catch (_) {
      // Si falla la recarga, la próxima apertura de cada pantalla vuelve a consultar.
    }
    state = AsyncData(to.code);
  }
}

final currencyCodeProvider = AsyncNotifierProvider<CurrencyCodeNotifier, String>(CurrencyCodeNotifier.new);

final currentCurrencyProvider = Provider<Currency>((ref) {
  final list = ref.watch(currenciesProvider).valueOrNull ?? const <Currency>[];
  final code = ref.watch(currencyCodeProvider).valueOrNull ?? 'USD';
  return list.firstWhere((c) => c.code == code, orElse: () => Currency.fallback);
});

/// Formateador global: `ref.watch(moneyProvider)(1234.5)` => «S/ 1,234.50».
final moneyProvider = Provider<String Function(num)>((ref) => MoneyFormat.of(ref.watch(currentCurrencyProvider)).format);

/// Ejemplo de monto en cero para los campos de texto: «0.00» o «0» según la moneda.
final moneyHintProvider = Provider<String>((ref) {
  final c = ref.watch(currentCurrencyProvider);
  return c.decimals == 0 ? '0' : '0${c.decimalSep}${'0' * c.decimals}';
});