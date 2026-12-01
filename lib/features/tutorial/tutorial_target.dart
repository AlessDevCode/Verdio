import 'package:flutter/material.dart';

/// Registro de los elementos de la UI que el tutorial puede resaltar.
class TutorialRegistry {
  TutorialRegistry._();
  static final Map<String, List<TutorialTargetState>> _targets = {};

  static void _add(String id, TutorialTargetState s) => (_targets[id] ??= []).add(s);

  static void _remove(String id, TutorialTargetState s) {
    final list = _targets[id];
    if (list == null) return;
    list.remove(s);
    if (list.isEmpty) _targets.remove(id);
  }

  static TutorialTargetState? _find(String id, int tab) {
    final list = _targets[id];
    if (list == null) return null;
    for (final s in List.of(list)) {
      if (s.measure(tab) != null) return s;
    }
    return null;
  }

  /// Rectángulo global del elemento, o null si no es visible ahora mismo
  /// (otra pestaña, otra ruta encima, aún sin layout…).
  static Rect? measure(String id, int tab) => _find(id, tab)?.measure(tab);

  static BuildContext? contextOf(String id, int tab) => _find(id, tab)?.context;
}

/// Marca un widget como destino del tutorial práctico. No altera su aspecto ni su comportamiento.
/// - [tab]: pestaña del HomeShell a la que pertenece (null = no depende de pestañas).
/// - [enabled]: false = no se registra (p. ej. solo el primer elemento de una lista).
class TutorialTarget extends StatefulWidget {
  const TutorialTarget({super.key, required this.id, required this.child, this.tab, this.enabled = true});
  final String id;
  final Widget child;
  final int? tab;
  final bool enabled;

  @override
  State<TutorialTarget> createState() => TutorialTargetState();
}

class TutorialTargetState extends State<TutorialTarget> {
  final _key = GlobalKey();
  ModalRoute<dynamic>? _route;
  String? _registeredId;

  void _register() {
    if (widget.enabled && _registeredId == null) {
      _registeredId = widget.id;
      TutorialRegistry._add(widget.id, this);
    }
  }

  void _unregister() {
    final id = _registeredId;
    if (id != null) TutorialRegistry._remove(id, this);
    _registeredId = null;
  }

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(covariant TutorialTarget old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.enabled != widget.enabled) {
      _unregister();
      _register();
    }
  }

  @override
  void dispose() {
    _unregister();
    super.dispose();
  }

  Rect? measure(int currentTab) {
    if (!mounted) return null;
    if (widget.tab != null && widget.tab != currentTab) return null; // pestaña no activa
    if (_route != null && !_route!.isCurrent) return null; // tapado por otra pantalla o ventana
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(key: _key, child: widget.child);
}