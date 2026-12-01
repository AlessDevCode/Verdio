import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/utils/calendar.dart';
import '../../core/utils/formatters.dart';
import 'stats_repository.dart';

final _forest = PdfColor.fromInt(0xFF0B3D2E);
final _primary = PdfColor.fromInt(0xFF0F7A52);
final _emerald = PdfColor.fromInt(0xFF16A06A);
final _mint = PdfColor.fromInt(0xFFE3F4EA);
final _muted = PdfColor.fromInt(0xFF5F7A6E);
final _danger = PdfColor.fromInt(0xFFC0392B);

/// La fuente estándar del PDF solo cubre Latin-1: se normalizan los símbolos tipográficos
/// y se omiten los que no existen (emojis, etc.) para que el texto nunca salga corrupto.
String _t(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    switch (r) {
      case 0x00A0:
      case 0x202F:
      case 0x2009:
        b.write(' ');
      case 0x2013:
      case 0x2014:
        b.write('-');
      case 0x2018:
      case 0x2019:
        b.write("'");
      case 0x201C:
      case 0x201D:
        b.write('"');
      case 0x2022:
        b.write('\u00B7');
      case 0x2026:
        b.write('...');
      case 0x20AC:
        b.write('EUR');
      default:
        if ((r >= 0x20 && r <= 0x7E) || (r >= 0xA1 && r <= 0xFF)) b.writeCharCode(r);
    }
  }
  return b.toString();
}

pw.Widget _text(String s, {double size = 10, bool bold = false, PdfColor? color, pw.TextAlign? align}) => pw.Text(
      _t(s),
      textAlign: align,
      style: pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal, color: color ?? PdfColors.black),
    );

pw.Widget _section(String s) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
      child: _text(s, size: 13, bold: true, color: _forest),
    );

pw.Widget _header(String title, String subtitle) => pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(14),
      decoration: pw.BoxDecoration(color: _forest, borderRadius: pw.BorderRadius.circular(10)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        _text('Verdio', size: 9, color: PdfColors.grey300),
        pw.SizedBox(height: 4),
        _text(title, size: 20, bold: true, color: PdfColors.white),
        pw.SizedBox(height: 3),
        _text(subtitle, size: 10, color: PdfColors.grey200),
      ]),
    );

pw.Widget _kpiRow(List<(String, String, PdfColor)> items) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(children: [
        for (var i = 0; i < items.length; i++)
          pw.Expanded(
            child: pw.Container(
              margin: pw.EdgeInsets.only(right: i == items.length - 1 ? 0 : 6),
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(color: _mint, borderRadius: pw.BorderRadius.circular(6)),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                _text(items[i].$1, size: 8, color: _muted),
                pw.SizedBox(height: 2),
                _text(items[i].$2, size: 13, bold: true, color: items[i].$3),
              ]),
            ),
          ),
      ]),
    );

pw.Widget _cell(String s, {bool bold = false, bool right = false, PdfColor? color}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      child: _text(s, size: 9.5, bold: bold, color: color, align: right ? pw.TextAlign.right : pw.TextAlign.left),
    );

pw.Widget _table(List<String> headers, List<List<String>> rows, {required List<double> flex, Set<int> right = const {}}) => pw.Table(
      columnWidths: {for (var i = 0; i < headers.length; i++) i: pw.FlexColumnWidth(flex[i])},
      border: pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: _mint),
          children: [for (var i = 0; i < headers.length; i++) _cell(headers[i], bold: true, right: right.contains(i))],
        ),
        for (final r in rows)
          pw.TableRow(children: [for (var i = 0; i < headers.length; i++) _cell(r[i], right: right.contains(i))]),
      ],
    );

pw.Widget _bars(List<String> labels, List<double> values) {
  const h = 90.0;
  final peak = values.fold<double>(0, (m, v) => v > m ? v : m);
  final step = math.max(1, (labels.length / 12).ceil());
  return pw.Column(children: [
    pw.SizedBox(
      height: h,
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        for (final v in values)
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 1),
              child: pw.Container(
                height: peak <= 0 || v <= 0 ? 0.0 : math.max(1.0, h * v / peak),
                color: _primary,
              ),
            ),
          ),
      ]),
    ),
    pw.Container(height: 0.6, color: PdfColors.grey500),
    pw.SizedBox(height: 3),
    pw.Row(children: [
      for (var i = 0; i < labels.length; i++)
        pw.Expanded(child: _text(i % step == 0 ? labels[i] : '', size: 7, color: _muted, align: pw.TextAlign.center)),
    ]),
  ]);
}

Future<Uint8List> _build(String title, List<pw.Widget> body) {
  final now = DateFormat("d 'de' MMMM y, HH:mm", 'es').format(DateTime.now());
  final doc = pw.Document(title: _t(title), author: 'Verdio', creator: 'Verdio');
  doc.addPage(pw.MultiPage(
    pageTheme: pw.PageTheme(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 40)),
    footer: (ctx) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        _text('Verdio · generado el $now', size: 8, color: _muted),
        _text('Página ${ctx.pageNumber} de ${ctx.pagesCount}', size: 8, color: _muted),
      ]),
    ),
    build: (ctx) => body,
  ));
  return doc.save();
}

String _month(int m) => capitalize(DateFormat('MMMM', 'es').format(DateTime(2000, m)));

// ============================================================ Resumen de un tramo

Future<Uint8List> buildDetailPdf(StatsDetail d, String Function(num) fmt, {required String title}) {
  final ts = d.time;
  final saved = d.saved;
  final open = d.period != null && !d.period!.isClosed;
  final catTotal = d.categories.fold<double>(0, (s, c) => s + c.total);
  final state = d.period == null ? '' : (d.period!.isClosed ? '  ·  Período cerrado' : '  ·  Período abierto');
  final safe = d.safeDaily;

  final body = <pw.Widget>[
    _header(title, '${rangeLabel(d.start, d.end)}  ·  ${d.totalDays} días'),
    pw.SizedBox(height: 8),
    _text(
      '${ts.label}  ·  ${ts.elapsedDays} de ${ts.totalDays} días transcurridos (${(ts.progress * 100).round()} %)$state',
      size: 10.5,
      bold: true,
      color: ts.phase == TimePhase.finished ? _muted : _primary,
    ),
    _kpiRow([
      ('Gastado', fmt(d.spent), _forest),
      (d.isPeriod ? 'Presupuesto del período' : 'Presupuesto proporcional', fmt(d.budget), _primary),
      (saved >= 0 ? (open ? 'Disponible' : 'Ahorro') : 'Déficit', fmt(saved.abs()), saved >= 0 ? _emerald : _danger),
    ]),
    _kpiRow([
      ('Promedio diario', fmt(d.dailyAverage), _forest),
      ('Movimientos', '${d.movements}', _forest),
      safe != null
          ? ('Puedes gastar por día', fmt(safe), _emerald)
          : (ts.ongoing ? ('Proyección al cierre', fmt(d.projected), _forest) : ('Días del tramo', '${d.totalDays}', _forest)),
    ]),
  ];

  if (d.budget > 0 || d.spent > 0) {
    body.add(_section('Ritmo'));
    body.add(_text('Presupuesto usado: ${(d.budgetProgress * 100).round()} %   ·   Tiempo transcurrido: ${(ts.progress * 100).round()} %'));
    if (ts.ongoing && d.budget > 0) {
      body.add(pw.SizedBox(height: 3));
      body.add(_text(
        d.projected > d.budget
            ? 'Al ritmo actual terminarías en ${fmt(d.projected)}, ${fmt(d.projected - d.budget)} por encima del presupuesto.'
            : 'Al ritmo actual terminarías en ${fmt(d.projected)}, dentro del presupuesto.',
        color: d.projected > d.budget ? _danger : _muted,
      ));
    } else if (ts.phase == TimePhase.finished && d.budget > 0) {
      body.add(pw.SizedBox(height: 3));
      body.add(_text(saved >= 0 ? 'Terminó con un ahorro de ${fmt(saved)}.' : 'Terminó con un déficit de ${fmt(-saved)}.', color: saved >= 0 ? _muted : _danger));
    }
  }

  if (d.buckets.isNotEmpty && d.spent > 0) {
    body.add(_section(d.isWeekly ? 'Evolución por semana' : 'Evolución por día'));
    body.add(_bars([for (final b in d.buckets) b.label], [for (final b in d.buckets) b.spent]));
  }

  if (!d.isPeriod && d.periods.isNotEmpty) {
    body.add(_section('Períodos en este tramo'));
    body.add(_table(
      ['Período', 'Fechas', 'Gastado aquí', 'Presupuesto prop.', 'Completo'],
      [
        for (final p in d.periods)
          [p.period.name, '${shortDate(p.period.start)} - ${shortDate(p.period.end)}', fmt(p.spentInRange), fmt(p.budgetShare), fmt(p.period.spent)],
      ],
      flex: [3, 3, 2, 2.4, 2],
      right: {2, 3, 4},
    ));
  }

  if (d.items.isNotEmpty) {
    body.add(_section('Partidas'));
    body.add(_table(
      ['Partida', 'Planificado', 'Gastado', 'Diferencia'],
      [
        for (final i in d.items)
          [i.name, i.planned > 0 ? fmt(i.planned) : '-', fmt(i.spent), i.planned > 0 ? fmt(i.planned - i.spent) : '-'],
      ],
      flex: [4, 2, 2, 2],
      right: {1, 2, 3},
    ));
  }

  if (d.categories.isNotEmpty) {
    body.add(_section('Por categoría'));
    body.add(_table(
      ['Categoría', 'Monto', '%'],
      [for (final c in d.categories) [c.name, fmt(c.total), catTotal == 0 ? '0 %' : '${(c.total / catTotal * 100).round()} %']],
      flex: [5, 2, 1],
      right: {1, 2},
    ));
  }

  if (d.top.isNotEmpty) {
    body.add(_section('Mayores gastos'));
    body.add(_table(
      ['Fecha', 'Concepto', 'Categoría', 'Monto'],
      [for (final x in d.top) [shortDate(x.date), x.title, x.categoryName ?? '-', fmt(x.amount)]],
      flex: [1.6, 4, 2.4, 2],
      right: {3},
    ));
  }

  body.add(pw.SizedBox(height: 14));
  if (d.fundSpent > 0) {
    body.add(_text('Además, ${fmt(d.fundSpent)} en gastos directos de la Caja General (no incluidos arriba).', size: 9, color: _muted));
  }
  if (!d.isPeriod) {
    body.add(_text(
      'El gasto sigue la fecha real de cada movimiento. El presupuesto es proporcional a los días de cada período que caen en este tramo.',
      size: 9,
      color: _muted,
    ));
  }
  return _build(title, body);
}

// ============================================================ Resumen anual

Future<Uint8List> buildAnnualPdf(AnnualData d, int year, String Function(num) fmt) {
  final ts = timeStatus(DateTime(year, 1, 1), DateTime(year, 12, 31));
  final peak = d.peakMonth;
  final catTotal = d.categories.fold<double>(0, (s, c) => s + c.total);

  final body = <pw.Widget>[
    _header('Resumen anual $year', 'Del 1 de enero al 31 de diciembre'),
    pw.SizedBox(height: 8),
    _text('${ts.label}  ·  ${ts.elapsedDays} de ${ts.totalDays} días transcurridos (${(ts.progress * 100).round()} %)',
        size: 10.5, bold: true, color: ts.phase == TimePhase.finished ? _muted : _primary),
    _kpiRow([
      ('Total gastado', fmt(d.totalSpent), _forest),
      ('Presupuestado', fmt(d.totalBudget), _primary),
      (d.saved >= 0 ? 'Ahorro' : 'Déficit', fmt(d.saved.abs()), d.saved >= 0 ? _emerald : _danger),
    ]),
    _kpiRow([
      ('Promedio mensual', fmt(d.monthlyAverage), _forest),
      ('Mes de mayor gasto', peak == null ? '-' : _month(peak.month), _forest),
      ('Gastos directos de la Caja', fmt(d.fundSpent), _forest),
    ]),
    _section('Gasto mensual'),
    _bars([for (final m in d.months) _month(m.month).substring(0, 3)], [for (final m in d.months) m.spent]),
    _section('Detalle por mes'),
    _table(
      ['Mes', 'Presupuesto', 'Gastado', 'Diferencia'],
      [for (final m in d.months) [_month(m.month), fmt(m.budget), fmt(m.spent), fmt(m.budget - m.spent)]],
      flex: [3, 2, 2, 2],
      right: {1, 2, 3},
    ),
  ];

  if (d.categories.isNotEmpty) {
    body.add(_section('Por categoría'));
    body.add(_table(
      ['Categoría', 'Monto', '%'],
      [for (final c in d.categories) [c.name, fmt(c.total), catTotal == 0 ? '0 %' : '${(c.total / catTotal * 100).round()} %']],
      flex: [5, 2, 1],
      right: {1, 2},
    ));
  }
  body.add(pw.SizedBox(height: 14));
  body.add(_text('Cada período cuenta en el mes de su fecha de inicio. Las transferencias entre la Caja General y los períodos no se cuentan como gasto.',
      size: 9, color: _muted));
  return _build('Resumen anual $year', body);
}