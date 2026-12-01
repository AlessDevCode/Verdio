import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/common.dart';
import '../fund/fund_repository.dart';
import '../periods/period_repository.dart';
import '../templates/template_repository.dart';
import 'currency.dart';
import 'exchange_rate_service.dart';

/// Cambio de moneda: convertir los montos con un tipo de cambio, o solo cambiar el símbolo.
Future<void> showCurrencyChangeSheet(BuildContext context, Currency target) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => CurrencyChangeSheet(target: target),
    );

class CurrencyChangeSheet extends ConsumerStatefulWidget {
  const CurrencyChangeSheet({super.key, required this.target});
  final Currency target;
  @override
  ConsumerState<CurrencyChangeSheet> createState() => _State();
}

class _State extends ConsumerState<CurrencyChangeSheet> {
  final _rate = TextEditingController();
  bool _convert = true, _busy = false, _prefilled = false;
  late final Currency _from = ref.read(currentCurrencyProvider);
  Currency get _to => widget.target;

  @override
  void initState() {
    super.initState();
    // Rellena el tipo de cambio sugerido apenas llega (sin pisar lo que el usuario ya escribió).
    ref.listenManual<AsyncValue<double?>>(
      suggestedRateProvider((from: ref.read(currentCurrencyProvider).code, to: widget.target.code)),
      (_, next) {
        final r = next.valueOrNull;
        if (r != null && !_prefilled && _rate.text.isEmpty) {
          _prefilled = true;
          setState(() => _rate.text = _fmtRate(r));
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  String _fmtRate(double r) => r.toStringAsFixed(r >= 100 ? 2 : (r >= 1 ? 4 : 6));

  String Function(num) _formatter(Currency c) => MoneyFormat.of(c).format;

  /// ¿Hay algo que convertir? Ante la duda (datos sin cargar) se asume que sí.
  bool _hasData() {
    final periods = ref.watch(periodsProvider);
    final feed = ref.watch(fundFeedProvider);
    final templates = ref.watch(templatesProvider);
    if (!periods.hasValue || !feed.hasValue || !templates.hasValue) return true;
    return periods.requireValue.isNotEmpty || feed.requireValue.isNotEmpty || templates.requireValue.isNotEmpty;
  }

  Future<void> _submit(bool hasData) async {
    final convert = hasData && _convert;
    double? rate;
    if (convert) {
      rate = parseAmount(_rate.text);
      if (rate == null || rate < 0.000001 || rate > 1000000) {
        HapticFeedback.heavyImpact();
        showSnack(context, 'Ingresa un tipo de cambio válido', error: true);
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Convertir a ${_to.code}'),
          content: Text(
            'Se multiplicarán por ${_fmtRate(rate!)} todos tus montos guardados: presupuestos, gastos, Caja General y plantillas. '
            'No se puede deshacer exactamente por los redondeos; para volver tendrías que convertir con el tipo de cambio inverso.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Convertir'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      await ref.read(currencyCodeProvider.notifier).change(from: _from.code, to: _to, convert: convert, rate: rate);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      showSnack(context, convert ? 'Montos convertidos a ${_to.code}' : 'Moneda cambiada a ${_to.code}');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      showSnack(context, friendlyError(e), error: true);
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasData = _hasData();
    final convert = hasData && _convert;
    final suggested = ref.watch(suggestedRateProvider((from: _from.code, to: _to.code)));
    final fundBalance = ref.watch(fundBalanceProvider).valueOrNull;
    final rate = parseAmount(_rate.text);
    final rateOk = rate != null && rate >= 0.000001 && rate <= 1000000;
    final fmtFrom = _formatter(_from), fmtTo = _formatter(_to);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Cambiar a ${_to.code}',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
          Text('${_from.name} → ${_to.name}', style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 14),
          if (hasData) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, icon: Icon(Icons.currency_exchange_rounded), label: Text('Convertir montos')),
                ButtonSegment(value: false, icon: Icon(Icons.edit_rounded), label: Text('Solo símbolo')),
              ],
              selected: {_convert},
              onSelectionChanged: (s) => setState(() => _convert = s.first),
            ),
            const SizedBox(height: 10),
            Text(
              convert
                  ? 'Todos tus montos se multiplican por el tipo de cambio: presupuestos, gastos, Caja General y plantillas.'
                  : 'Los números no cambian, solo la moneda con la que se muestran. Úsalo únicamente si tus montos ya estaban en ${_to.code}.',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ] else
            const Text('Aún no tienes montos guardados: solo cambiará la moneda.', style: TextStyle(color: AppColors.muted)),
          if (convert) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _rate,
              autofocus: false,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,6}'))],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Tipo de cambio: 1 ${_from.code} = ? ${_to.code}',
                errorText: _rate.text.isNotEmpty && !rateOk ? 'Tipo de cambio no válido' : null,
              ),
            ),
            const SizedBox(height: 6),
            suggested.when(
              loading: () => const Text('Buscando tipo de cambio sugerido…', style: TextStyle(color: AppColors.muted, fontSize: 12)),
              error: (_, __) => const SizedBox.shrink(),
              data: (r) => r == null
                  ? const Text('No pudimos obtener un tipo de cambio automático. Ingresa el tuyo.',
                      style: TextStyle(color: AppColors.muted, fontSize: 12))
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: ActionChip(
                        avatar: const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: Text('Sugerido: ${_fmtRate(r)}'),
                        onPressed: () => setState(() => _rate.text = _fmtRate(r)),
                      ),
                    ),
            ),
            if (rateOk) ...[
              const SizedBox(height: 10),
              AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Column(children: [
                  _Preview('Ejemplo', fmtFrom(100), fmtTo(100 * rate)),
                  if (fundBalance != null) _Preview('Tu Caja', fmtFrom(fundBalance), fmtTo(fundBalance * rate)),
                ]),
              ),
            ],
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy || (convert && !rateOk) ? null : () => _submit(hasData),
            icon: _busy
                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Icon(convert ? Icons.currency_exchange_rounded : Icons.check_rounded),
            label: Text(convert ? 'Convertir a ${_to.code}' : 'Cambiar a ${_to.code}'),
          ),
        ]),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview(this.label, this.from, this.to);
  final String label, from, to;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          SizedBox(width: 64, child: Text(label, style: const TextStyle(color: AppColors.muted))),
          Expanded(
            child: Text('$from  →  $to', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.forest)),
          ),
        ]),
      );
}