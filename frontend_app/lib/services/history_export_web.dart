import 'dart:js_interop';
import 'dart:convert';
import 'dart:math' as math;
import 'package:web/web.dart' as web;

String _cell(String value) {
  final safe =
      RegExp(r'^\s*[=+@-]').hasMatch(value) && double.tryParse(value) == null
          ? "'$value"
          : value;
  return '"${safe.replaceAll('"', '""')}"';
}

String _chart(List<List<double>> curves) {
  if (curves.length != 2 || curves.any((c) => c.length < 2)) return '';
  final all = curves.expand((c) => c),
      low = all.reduce(math.min),
      high = all.reduce(math.max);
  String points(List<double> c) => [
        for (var i = 0; i < c.length; i++)
          '${45 + 610 * i / (c.length - 1)},${155 - 130 * (c[i] - low) / math.max(1, high - low)}'
      ].join(' ');
  return '<svg viewBox="0 0 690 190" width="100%"><path d="M45,20V155H655" stroke="#222" fill="none"/>'
      '<text x="0" y="25">${high.toStringAsFixed(1)}°</text><text x="0" y="155">${low.toStringAsFixed(1)}°</text>'
      '<text x="45" y="180">0%</text><text x="610" y="180">100%</text>'
      '<polyline points="${points(curves.first)}" fill="none" stroke="black" stroke-width="2" stroke-dasharray="7 5"/>'
      '<polyline points="${points(curves.last)}" fill="none" stroke="#555" stroke-width="2"/></svg>A: nét đứt · B: nét liền · Chu kỳ (%)';
}

void outputReport(List<String> headings, List<List<String>> rows,
    {required bool print, required List<List<double>> curves}) {
  if (!print) {
    final csv = '\ufeff${[
      ...headings.map((s) => [s]),
      ...rows
    ].map((r) => r.map(_cell).join(',')).join('\r\n')}';
    final url = web.URL.createObjectURL(web.Blob(
        [csv.toJS].toJS, web.BlobPropertyBag(type: 'text/csv;charset=utf-8')));
    web.HTMLAnchorElement()
      ..href = url
      ..download = 'AI-ProGait-AB.csv'
      ..click();
    Future.delayed(
        const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
    return;
  }
  final escape = const HtmlEscape().convert;
  final html =
      '<!doctype html><html lang="vi"><meta charset="utf-8"><title>AI-ProGait | So sánh A/B</title>'
      '<style>body{font:12px Arial;color:#13263c}td,th{border:1px solid #ccd3de;padding:5px}table{border-collapse:collapse;width:100%}tr{break-inside:avoid}svg{max-height:180px}</style>'
      '<h2>AI-ProGait · So sánh A/B</h2>${headings.map((s) => "<p>${escape(s)}</p>").join()}'
      '${_chart(curves)}<table>${rows.map((r) => "<tr>${r.map((s) => "<td>${escape(s)}</td>").join()}</tr>").join()}</table></html>';
  final frame = web.HTMLIFrameElement()
    ..style.position = 'fixed'
    ..style.left = '-2000px'
    ..style.width = '1000px'
    ..style.height = '900px';
  frame.addEventListener(
      'load',
      ((web.Event _) {
        final win = frame.contentWindow;
        if (win != null) {
          win.focus();
          win.print();
        }
        Future.delayed(const Duration(minutes: 2), () => frame.remove());
      }).toJS);
  frame.srcdoc = html.toJS;
  web.document.body!.appendChild(frame);
}
