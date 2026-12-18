import 'dart:convert';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../models/recording_comparison.dart';
import '../models/recording_history.dart';
import '../providers/session_provider.dart';
import '../services/history_export_stub.dart'
    if (dart.library.js_interop) '../services/history_export_web.dart';
import 'history_comparison_chart.dart';

class RecordingReport extends StatefulWidget {
  const RecordingReport(
      {super.key,
      required this.a,
      required this.b,
      required this.onBack,
      required this.onSwap,
      required this.open,
      required this.check,
      required this.save});
  final AnalysisDetails a, b;
  final VoidCallback onBack, onSwap, save;
  final ValueChanged<RecordingSource> open;
  final Future<bool> Function() check;
  @override
  State<RecordingReport> createState() => _RecordingReportState();
}

class _RecordingReportState extends State<RecordingReport> {
  late String side = widget.a.source.side == 'right' ? 'right' : 'left';
  String joint = 'knee';
  bool saving = false;
  final note = TextEditingController();
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> addNote() async {
    final b = widget.b.source, content = note.text.trim();
    if (content.isEmpty || saving) return;
    final provider = context.read<SessionProvider>();
    setState(() => saving = true);
    try {
      if (!await widget.check() || !mounted || widget.b.source != b) return;
      final response = await http
          .post(
              Uri.parse(
                  'http://127.0.0.1:8000/patients/${Uri.encodeComponent(b.patientId)}/notes'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'sessionId': b.sessionId,
                'pinnedScanId': b.scanId,
                'noteType': 'history',
                'content': content
              }))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) throw const FormatException();
      if (mounted && provider.activePatient?.id == b.patientId) {
        note.clear();
        await provider.fetchPatients();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Không xác nhận được lưu. Kiểm tra ghi chú trước khi thử lại.')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, b = widget.b;
    final c = Comparison(a, b, side, joint);
    final patient = context.watch<SessionProvider>().activePatient;
    final caption =
        '${joint == "hip" ? "Góc hông 2D" : "Góc gối"} · chân ${side == "left" ? "trái" : "phải"}';
    final notes = [
      for (final e in [('A', a), ('B', b)]) ...[
        if (e.$2.scan?.actualAdjustmentNotes.trim().isNotEmpty == true)
          '${e.$1}: ${e.$2.scan!.actualAdjustmentNotes}',
        for (final n in patient?.clinicalNotes ?? <ClinicalNote>[])
          if (n.pinnedScanId == e.$2.source.scanId &&
              n.sessionId == e.$2.source.sessionId)
            '${e.$1}: ${n.content}',
      ]
    ];
    String meta(String name, AnalysisDetails d) {
      final s = d.source;
      final profiles = d.fsi['calibrationSources'];
      final calibration = profiles is Map
          ? 'trái ${(profiles['left'] as List?)?.length ?? 0}, phải ${(profiles['right'] as List?)?.length ?? 0} hồ sơ'
          : null;
      return '$name · ${s.description} · ${d.count(side, joint)} chu kỳ · ${s.exercise.isEmpty ? "Chưa rõ bài" : s.exercise} · Chân giả: ${s.side == "left" ? "trái" : s.side == "right" ? "phải" : "chưa rõ"} · Hỗ trợ: ${s.data['assistiveDevice'] ?? "chưa rõ"} · v${s.revision} · ${s.algorithm} · Pha: ${d.phase ?? "chưa rõ"} · Hiệu chuẩn: ${calibration ?? "chưa rõ nguồn"} · Đồng bộ: ${d.fsi['needsSyncReview'] == true ? "cần duyệt" : (d.fsi['cameraFsrSync']?['ranges'] as List?)?.isNotEmpty == true ? "có khoảng chung" : "chưa xác nhận"}';
    }

    final headings = [
      caption,
      meta('A', a),
      meta('B', b),
      c.conditions,
      'Cực trị đường trung bình, không phải trung bình cực trị từng bước. FSI hai chân: chênh lệch theo điểm phần trăm.'
    ];
    Future<void> send(bool print) async {
      if (!await widget.check() ||
          !mounted ||
          widget.a != a ||
          widget.b != b ||
          side != c.side ||
          joint != c.joint) {
        return;
      }
      try {
        outputReport(
            headings,
            [
              [
                'Chỉ số',
                'Đơn vị',
                'A',
                'B',
                'B − A',
                'Đơn vị chênh',
                'Trạng thái',
                'Chi tiết'
              ],
              for (final r in c.rows) r.columns
            ],
            print: print,
            curves: c.overlay
                ? [a.curve(side, joint), b.curve(side, joint)]
                : const []);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Trình duyệt chưa cho phép xuất.')));
        }
      }
    }

    Widget tile(String letter, AnalysisDetails d) => Card(
        child: ListTile(
            leading: CircleAvatar(child: Text(letter)),
            title: Text(d.source.displayDate),
            subtitle: Text(
                '${d.source.full ? "Toàn lượt" : d.source.interval} · ${d.count(side, joint)} chu kỳ'),
            onTap: () => widget.open(d.source),
            trailing: const Icon(Icons.north_east)));
    Widget settings(String value, Map<String, String> choices,
            ValueChanged<String> change) =>
        Wrap(spacing: 5, children: [
          for (final e in choices.entries)
            ChoiceChip(
                label: Text(e.value),
                selected: value == e.key,
                onSelected: (_) => setState(() => change(e.key)))
        ]);
    final graph =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 14, runSpacing: 6, children: [
        settings(
            side, {'left': 'Chân trái', 'right': 'Chân phải'}, (v) => side = v),
        settings(
            joint, {'knee': 'Góc gối', 'hip': 'Góc hông 2D'}, (v) => joint = v)
      ]),
      const SizedBox(height: 10),
      if (c.overlay)
        SizedBox(
            height: 320,
            child: HistoryComparisonChart(
                curveA:
                    GaitCycleCurve(label: 'A', angles: a.curve(side, joint)),
                curveB:
                    GaitCycleCurve(label: 'B', angles: b.curve(side, joint)),
                title: '$caption · Chu kỳ (%)'))
      else
        Padding(
            padding: const EdgeInsets.all(12),
            child: Text(c.angleRestriction ?? c.rows.first.note)),
      const SizedBox(height: 8),
      Text(c.conditions),
      if (joint == 'hip') const Text('Hông 2D: gập dương, duỗi âm.'),
      const Text(
          'Đường trung bình · A nét đứt, B nét liền. FSI hai chân không đổi theo chân đang xem.'),
    ]);
    final table = Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Chênh lệch',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const Text(
                      'Cực trị trên đường trung bình · FSI tính theo điểm %'),
                  const SizedBox(height: 10),
                  const Row(children: [
                    Expanded(flex: 3, child: Text('Chỉ số')),
                    Expanded(child: Text('A')),
                    Expanded(child: Text('B')),
                    Expanded(child: Text('B − A'))
                  ]),
                  for (final r in c.rows) ...[
                    const Divider(),
                    Row(children: [
                      Expanded(flex: 3, child: Text('${r.label} (${r.unit})')),
                      Expanded(child: Text(r.display(r.a))),
                      Expanded(child: Text(r.display(r.b))),
                      Expanded(
                          child: Text(r.display(r.delta, signed: true),
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)))
                    ]),
                    if (r.note.isNotEmpty)
                      Text(r.note,
                          style: TextStyle(
                              fontSize: 12,
                              color: r.delta == null
                                  ? const Color(0xff895116)
                                  : Colors.blueGrey)),
                  ],
                ])));
    return LayoutBuilder(
        builder: (context, box) => ListView(
                padding: EdgeInsets.all(box.maxWidth < 560 ? 8 : 20),
                children: [
                  Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        IconButton(
                            tooltip: 'Chọn lại',
                            onPressed: widget.onBack,
                            icon: const Icon(Icons.arrow_back)),
                        const Text('So sánh hai lần đo',
                            style: TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 23)),
                        TextButton.icon(
                            onPressed: widget.save,
                            icon: const Icon(Icons.bookmark_add_outlined),
                            label: const Text('Lưu cặp')),
                        TextButton.icon(
                            onPressed: () => send(false),
                            icon: const Icon(Icons.download_outlined),
                            label: const Text('Xuất CSV')),
                        FilledButton.icon(
                            onPressed: () => send(true),
                            icon: const Icon(Icons.print_outlined),
                            label: const Text('In / PDF ẩn danh')),
                      ]),
                  const SizedBox(height: 12),
                  if (box.maxWidth > 690)
                    Row(children: [
                      Expanded(child: tile('A', a)),
                      IconButton(
                          tooltip: 'Đảo A/B',
                          onPressed: saving ? null : widget.onSwap,
                          icon: const Icon(Icons.swap_horiz)),
                      Expanded(child: tile('B', b))
                    ])
                  else ...[
                    tile('A', a),
                    TextButton(
                        onPressed: saving ? null : widget.onSwap,
                        child: const Text('Đảo A/B')),
                    tile('B', b)
                  ],
                  const SizedBox(height: 12),
                  if (box.maxWidth >= 940)
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: graph),
                          const SizedBox(width: 12),
                          Expanded(flex: 5, child: table)
                        ])
                  else ...[graph, table],
                  const Text(
                      'Thiếu chỉ số? Mở thẻ A hoặc B phía trên để kiểm tra mốc, hiệu chuẩn và phân tích lại khi cần.'),
                  ExpansionTile(
                      title: const Text('Nguồn dữ liệu và ghi chú'),
                      children: [
                        for (final line in [headings[1], headings[2], ...notes])
                          ListTile(title: Text(line, translate: false)),
                        TextField(
                            controller: note,
                            decoration: const InputDecoration(
                                labelText:
                                    'Ghi chú thay đổi của lượt B (không đưa vào bản in)')),
                        TextButton(
                            onPressed: saving ? null : addNote,
                            child: const Text('Lưu ghi chú cho B')),
                      ]),
                ]));
  }
}
