import 'package:flutter/widgets.dart';

/// Navigator raíz de la app. Permite volver a la pantalla principal desde fuera del árbol
/// de rutas (p. ej. desde el overlay del tutorial práctico).
final rootNavigatorKey = GlobalKey<NavigatorState>();