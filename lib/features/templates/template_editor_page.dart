import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/errors.dart';
import '../../core/utils/formatters.dart';
import '../currency/currency.dart';
import '../expenses/expense_repository.dart';
import '../tutorial/tutorial_target.dart';
import 'template_repository.dart';

class _Row {
  _Row({String name = '', double planned = 0, this.categoryId})
      : name = TextEditingController(text: name),
        planned = TextEditingController(text: planned == 0 ? '' : planned.toString());
  final TextEditingController name, planned;
  final FocusNode focus = FocusNode();
  String? categoryId;

  void dispose() {
    name.dispose();
    planned.dispose();
    focus.dispose();
  }
}

class TemplateEditorPage extends ConsumerStatefulWidget {
  const TemplateEditorPage({super.key, this.template});
  final ExpenseTemplate? template;
  @override
  ConsumerState<TemplateEditorPage> createState() => _State();
}

class _State extends ConsumerState<TemplateEditorPage> {
  late final TextEditingController _name = TextEditingController(text: widget.template?.name ?? '');
  late final List<_Row> _rows = [
    for (final i in widget.template?.items ?? <TemplateItem>[])
      _Row(name: i.name, planned: i.planned, categoryId: i.categoryId),
  ];
  final _scroll = ScrollController();
  late String _initial;
  bool _busy = false;

  bool get _isEdit => widget.template != null;

  @override
  void initState() {
    super.initState();
    _initial = _signature(); // foto del estado inicial para saber si hay cambios sin guardar
  }

  @override
  void dispose() {
    _name.dispose();
    _scroll.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  String _signature() =>
      '${_name.text.trim()}|${[for (final r in _rows) '${r.name.text.trim()}~${r.planned.text.trim()}~${r.categoryId ?? ''}'].join('|')}';

  bool get _dirty => _signature() != _initial;

  /// Motivos por los que todavía no se puede guardar (se muestran sobre el botón).
  List<String> _problems() {
    final out = <String>[];
    if (_name.text.trim().isEmpty) out.add('Ponle un nombre a la plantilla.');
    if (!_rows.any((r) => r.name.text.trim().isNotEmpty)) out.add('Agrega al menos una partida con concepto.');
    if (_rows.any((r) => r.name.text.trim().isEmpty && r.planned.text.trim().isNotEmpty)) {
      out.add('Hay partidas con monto pero sin concepto.');
    }
    return out;
  }

  Future<bool> _confirmDiscard() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Descartar los cambios?'),
          content: const Text('Tienes cambios sin guardar en esta plantilla. Si sales ahora, se perderán.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Seguir editando')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      ) ==
      true;

  void _addRow() {
    HapticFeedback.selectionClick();
    final row = _Row();
    setState(() => _rows.add(row));
    // La lista crece hacia abajo: se baja hasta la nueva partida y se enfoca para escribir.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
      }
      row.focus.requestFocus();
    });
  }

  void _removeRow(int i) {
    final removed = _rows[i];
    setState(() => _rows.removeAt(i));
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose()); // tras salir del árbol
  }

  Future<void> _save() async {
    final items = <TemplateItem>[];
    for (final r in _rows) {
      if (r.name.text.trim().isEmpty) continue;
      items.add(TemplateItem(name: r.name.text.trim(), categoryId: r.categoryId, planned: parseAmount(r.planned.text) ?? 0));
    }
    setState(() => _busy = true);
    try {
      await ref.read(templateRepositoryProvider).save(id: widget.template?.id, name: _name.text.trim(), items: items);
      if (!mounted) return;
      ref.invalidate(templatesProvider);
      HapticFeedback.mediumImpact();
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      showSnack(context, friendlyError(e), error: true);
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(categoriesProvider).valueOrNull ?? const <Category>[];
    final symbol = ref.watch(currentCurrencyProvider).symbol;
    final hint = ref.watch(moneyHintProvider);
    final problems = _problems();

    return PopScope(
      // Con cambios sin guardar, volver atrás pide confirmación.
      canPop: !_dirty || _busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await _confirmDiscard();
        if (discard && mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_isEdit ? 'Editar plantilla' : 'Nueva plantilla')),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (problems.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(problems.first,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.amber, fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              TutorialTarget(
                id: 'templateEditor.save',
                child: FilledButton(
                  onPressed: _busy || problems.isNotEmpty ? null : _save,
                  child: _busy
                      ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : Text(_isEdit ? 'Guardar cambios' : 'Crear plantilla'),
                ),
              ),
            ]),
          ),
        ),
        body: ListView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            TutorialTarget(
              id: 'templateEditor.name',
              child: TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Nombre de la plantilla'),
              ),
            ),
            const SizedBox(height: 20),
            Text('Partidas', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: AppColors.forest)),
            const SizedBox(height: 10),
            // Contenedor de todas las partidas: el tutorial lo mide para no taparlas aunque la lista crezca.
            TutorialTarget(
              id: 'templateEditor.rows',
              child: Column(children: [
                for (var i = 0; i < _rows.length; i++)
                  Padding(
                    key: ObjectKey(_rows[i]),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(children: [
                        Row(children: [
                          Expanded(
                            child: TextField(
                              controller: _rows[i].name,
                              focusNode: _rows[i].focus,
                              textCapitalization: TextCapitalization.sentences,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: 'Concepto',
                                errorText: _rows[i].name.text.trim().isEmpty && _rows[i].planned.text.trim().isNotEmpty ? 'Falta el concepto' : null,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Quitar partida',
                            icon: const Icon(Icons.close_rounded, color: AppColors.muted),
                            onPressed: () => _removeRow(i),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(
                            child: TextField(
                              controller: _rows[i].planned,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(labelText: 'Monto (opcional)', hintText: hint, prefixText: '$symbol '),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<String?>(
                              // initialValue solo se lee al crear el campo: la key lo reconstruye cuando cargan las categorías.
                              key: ValueKey('cat-${identityHashCode(_rows[i])}-${cats.length}'),
                              isExpanded: true,
                              initialValue: cats.any((c) => c.id == _rows[i].categoryId) ? _rows[i].categoryId : null,
                              decoration: const InputDecoration(labelText: 'Categoría'),
                              items: [
                                const DropdownMenuItem(value: null, child: Text('—')),
                                for (final c in cats) DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => setState(() => _rows[i].categoryId = v),
                            ),
                          ),
                        ]),
                      ]),
                    ),
                  ),
              ]),
            ),
            TutorialTarget(
              id: 'templateEditor.addRow',
              child: OutlinedButton.icon(
                onPressed: _addRow,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Agregar partida'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}