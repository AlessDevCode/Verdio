import 'package:intl/intl.dart';

final _db = DateFormat('yyyy-MM-dd');

String dbDate(DateTime d) => _db.format(d);
String shortDate(DateTime d) => DateFormat('d MMM', 'es').format(d);
String longDate(DateTime d) => DateFormat('d MMM y', 'es').format(d);
String rangeLabel(DateTime a, DateTime b) => '${shortDate(a)} – ${longDate(b)}';
String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
DateTime today() => DateTime.now().copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0);

/// Interpreta lo que escribe el usuario:
/// «12,50» y «12.50» son 12,5 · «5,184.45» y «5.184,45» son 5184,45 · «1,234,567» es 1234567.
/// Un único separador se toma como decimal.
double? parseAmount(String s) {
  var t = s.replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty) return null;
  final lastDot = t.lastIndexOf('.'), lastComma = t.lastIndexOf(',');
  if (lastDot >= 0 && lastComma >= 0) {
    t = lastDot > lastComma ? t.replaceAll(',', '') : t.replaceAll('.', '').replaceAll(',', '.');
  } else if (lastDot >= 0 || lastComma >= 0) {
    final sep = lastDot >= 0 ? '.' : ',';
    t = sep.allMatches(t).length > 1 ? t.replaceAll(sep, '') : t.replaceAll(',', '.');
  }
  return double.tryParse(t);
}