import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/expenses/expense_repository.dart';
import '../features/fund/fund_repository.dart';
import '../features/periods/period_repository.dart';
import '../features/stats/stats_repository.dart';
import '../features/templates/template_repository.dart';

/// Todo lo derivado de movimientos financieros. Las familias se invalidan completas.
final _financeProviders = <ProviderOrFamily>[
  periodsProvider,
  periodProvider,
  periodItemsProvider,
  periodExpensesProvider,
  fundBalanceProvider,
  fundFeedProvider,
  annualProvider,
  statsDetailProvider,
  templatesProvider,
];

/// Invalida Períodos, Caja, Plantillas y Resumen (anual y detallado) en un solo paso.
void invalidateFinance(WidgetRef ref) {
  for (final p in _financeProviders) {
    ref.invalidate(p);
  }
}

/// Igual que [invalidateFinance], pero con un [ProviderContainer] capturado antes de un `await`.
void invalidateFinanceIn(ProviderContainer container) {
  for (final p in _financeProviders) {
    container.invalidate(p);
  }
}

/// Variante para código de providers/notifiers (que reciben un `Ref`).
void invalidateFinanceFrom(Ref ref) {
  for (final p in _financeProviders) {
    ref.invalidate(p);
  }
}

/// Para pull-to-refresh: invalida y espera a que lo principal esté recargado.
Future<void> refreshFinance(WidgetRef ref) async {
  invalidateFinance(ref);
  await Future.wait([
    ref.read(periodsProvider.future),
    ref.read(fundBalanceProvider.future),
    ref.read(fundFeedProvider.future),
  ]);
}