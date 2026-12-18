import 'dart:convert';
import 'camera_fsr_sync.dart';
import 'package:fl_chart/fl_chart.dart';
import '../theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class RegionalFsiPanel extends StatefulWidget {
  const RegionalFsiPanel(
      {super.key,
      required this.scanId,
      required this.position,
      required this.healthySide,
      required this.onSeek,
      required this.playing});
  final String scanId, healthySide;
  final double position;
  final bool playing;
  final ValueChanged<double> onSeek;
  @override
  State<RegionalFsiPanel> createState() => _RegionalFsiPanelState();
}

class _RegionalFsiPanelState extends State<RegionalFsiPanel> {
  final fields = List.generate(4, (_) => TextEditingController());
  final pairs = <Map<String, dynamic>>[];
  List<double?> marks = List.filled(6, null);
  String first = 'left';
  String? error;
  bool confirmed = false, busy = false, editing = false;
  bool compensateDelay = false;
  final syncMarks = <String, List<double>>{'left': [], 'right': []};
  Map? preview;
  String? syncError;
  Map? data;
  Uri get url => Uri.parse(
      'http://127.0.0.1:8000/scans/${Uri.encodeComponent(widget.scanId)}/regional-fsi');
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      final res = await http.get(url).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        throw Exception('Không đọc được bản phân tích.');
      }
      final value = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
      if (!mounted) return;
      final review = value['review'] as Map?;
      preview = null;
      syncError = null;
      for (final side in syncMarks.keys) {
        final saved = review?['syncMarks']?[side] as List? ?? [];
        syncMarks[side] = saved.cast<num>().map((t) => t.toDouble()).toList();
      }
      pairs.clear();
      marks = List.filled(6, null);
      if (review != null) {
        pairs.addAll(
            (review['pairs'] as List).map((x) => Map<String, dynamic>.from(x)));
        for (var i = 0; i < 4; i++) {
          fields[i].text =
              (review['feet'][side(i)][region(i)] as List).join(', ');
        }
      }
      setState(() {
        data = value;
        error = null;
        compensateDelay = review?['compensateDelay'] == true;
        confirmed = review != null;
        editing = review == null;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  String side(int i) => i < 2 ? 'left' : 'right';
  String region(int i) => i.isEven ? 'heel' : 'forefoot';
  String leg(String name) => name == 'left' ? 'Trái' : 'Phải';
  String get other => first == 'left' ? 'right' : 'left';
  static const names = {
    'loading': 'Nhận tải',
    'single': 'Trụ một chân',
    'preswing': 'Tiền vung'
  };
  static const reasons = {
    'missing_coverage': 'thiếu mẫu',
    'unsynchronized': 'thiếu camera hoặc FSR trong cặp bước',
    'missing_zero': 'thiếu zero',
    'missing_clock': 'thiếu mốc đồng bộ',
    'sample_gap': 'mẫu thưa hoặc trùng',
    'invalid_cell': 'ô lỗi',
    'below_noise': 'dưới ngưỡng nhiễu',
    'profile_changed': 'đổi cấu hình',
    'missing_calibration': 'thiếu hiệu chuẩn ô'
  };
  String title(Map r) =>
      '${names[r['phase']]} · ${r['region'] == 'heel' ? 'gót' : 'bàn trước'}';
  void addPair() {
    if (marks.any((v) => v == null)) return;
    for (var i = 1; i < 6; i++) {
      if (marks[i]! <= marks[i - 1]!) {
        setState(() => error = 'Các mốc phải tăng dần.');
        return;
      }
    }
    setState(() {
      confirmed = false;
      pairs.add({'first': first, 'times': marks.cast<double>().toList()});
      marks = List.filled(6, null);
      error = null;
    });
  }

  void changeMark(String side, double t, {bool remove = false}) {
    final list = syncMarks[side]!;
    if (!remove && list.any((value) => (value - t).abs() < .05)) return;
    setState(() {
      if (remove) {
        list.remove(t);
      } else {
        list.add(t);
        list.sort();
      }
      confirmed = false;
      compensateDelay = false;
      preview = null;
      syncError = null;
    });
  }

  Future<void> checkDelay() async {
    setState(() {
      busy = true;
      syncError = null;
    });
    try {
      final response = await http
          .post(
            url.resolve('camera-fsr-sync'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'syncMarks': syncMarks}),
          )
          .timeout(const Duration(seconds: 20));
      final report = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      if (!mounted) return;
      setState(() {
        if (response.statusCode == 200) {
          preview = report;
        } else {
          syncError =
              report['detail']?.toString() ?? 'Không ước tính được độ trễ.';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => syncError = 'Không đọc được thời gian camera và lót.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget delayControls() {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Kiểm tra độ trễ camera và FSR'),
      children: [
        const Text(
            'Dừng video khi chân vừa chạm đất. Đánh dấu ít nhất 3 lần rõ cho mỗi bên trong cùng một lượt đi.'),
        for (final s in syncMarks.keys)
          Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                      icon: const Icon(Icons.add, size: 16),
                      label: Text('${leg(s)} chạm · ${syncMarks[s]!.length}'),
                      onPressed: busy || widget.playing
                          ? null
                          : () => changeMark(s, widget.position)),
                  for (final t in syncMarks[s]!)
                    InputChip(
                        label: Text('${t.toStringAsFixed(2)} s'),
                        onPressed: () => widget.onSeek(t),
                        onDeleted:
                            busy ? null : () => changeMark(s, t, remove: true)),
                ],
              )),
        TextButton(
            onPressed: busy || syncMarks.values.any((v) => v.length < 3)
                ? null
                : checkDelay,
            child: const Text('Ước tính độ trễ')),
        if (syncError != null)
          Text(syncError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (preview != null) ...[
          for (final s in syncMarks.keys)
            Text(
                '${leg(s)} · ${preview!["offsetMs"][s]} ms · ${preview!["contactAlignment"][s]["matches"]} lần khớp'),
          const Text(
              'Số dương nghĩa là lót báo sau hình. Kết quả này chỉ để xem trước.'),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final feet = <String, Map<String, List<int>>>{'left': {}, 'right': {}};
      for (var i = 0; i < 4; i++) {
        feet[side(i)]![region(i)] = fields[i]
            .text
            .trim()
            .split(RegExp(r'[,\s]+'))
            .map(int.parse)
            .toList();
      }
      final res = await http
          .put(url,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'feet': feet,
                'pairs': pairs,
                'confirmed': confirmed,
                'compensateDelay': compensateDelay,
                'syncMarks': syncMarks,
                'revision': data?['revision'] ?? 0
              }))
          .timeout(const Duration(seconds: 45));
      final value = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
      if (res.statusCode != 200) {
        throw Exception(value['detail'] ?? 'Không lưu được.');
      }
      if (mounted) {
        setState(() {
          data = value;
          editing = false;
          preview = null;
        });
      }
    } on FormatException {
      if (mounted) {
        setState(() => error = 'Nhập số ô nguyên, cách nhau bằng dấu phẩy.');
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget phaseTrace(Map row) {
    final lines = <LineChartBarData>[];
    for (final side in ['left', 'right']) {
      final points = row[side]['trace'] as List? ?? const [];
      final start = (row[side]['start'] as num).toDouble();
      final duration = (row[side]['end'] as num).toDouble() - start;
      if (points.isEmpty || duration <= 0) continue;
      lines.add(LineChartBarData(
        spots: [
          for (final p in points)
            FlSpot(100 * ((p[0] as num).toDouble() - start) / duration,
                (p[1] as num).toDouble())
        ],
        color: side == 'left' ? AppColors.leftLeg : AppColors.rightLeg,
        dashArray: side == 'right' ? const [8, 5] : null,
        barWidth: 2,
        dotData: const FlDotData(show: false),
      ));
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text(
              'Lực trung bình (N/ô) · 0–100% của cùng pha ở mỗi chân · trái xanh / phải đỏ nét đứt'),
          SizedBox(
              height: 140,
              child: LineChart(
                  LineChartData(
                      minX: 0,
                      maxX: 100,
                      minY: 0,
                      lineBarsData: lines,
                      clipData: const FlClipData.all(),
                      titlesData: const FlTitlesData(
                          topTitles: AxisTitles(), rightTitles: AxisTitles())),
                  duration: Duration.zero)),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    if (data == null && error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final readiness = data?['readiness'] as Map?;
    final eligible = (readiness == null ||
            ['left', 'right'].every((s) => readiness[s] == 'ready')) &&
        data?['cameraTimesAvailable'] != false;
    final rows = data?['rows'] as List? ?? [];
    final summaries = data?['summary'] as List? ?? [];
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('FSI tín hiệu vùng', style: Theme.of(context).textTheme.titleMedium),
      Text(
          'Chân lành: ${leg(widget.healthySide)} · Thời điểm video ${widget.position.toStringAsFixed(2)} s'),
      if (data?['needsSyncReview'] == true)
        const Text(
            'Kết quả cũ chưa kiểm tra đồng bộ. Xem lại mốc và tính lại FSI.'),
      if ((data?['excludedPairs'] ?? 0) > 0 && !editing)
        Text('Đã loại ${data?["excludedPairs"]} cặp thiếu camera hoặc FSR.'),
      if (data?['cameraFsrSync'] case final Map report)
        CameraFsrCoverage(
          report: report,
          start: (data!['start'] as num).toDouble(),
          position: widget.position,
          onSeek: widget.onSeek,
        ),
      if (editing && data?['cameraFsrSync']?['cameraView'] != null)
        delayControls(),
      if (error != null)
        Text(error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
      if (error != null)
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: busy ? null : load,
                child: const Text('Tải lại bản đã lưu'))),
      if (data != null && data!['available'] != true)
        const Text('Thiếu bản ghi cảm biến cùng lượt quay.'),
      if (data?['available'] == true && !editing) ...[
        for (final s in ['left', 'right'])
          Text(
              '${leg(s)} · Ô gót: ${fields[s == 'left' ? 0 : 2].text} · Ô bàn trước: ${fields[s == 'left' ? 1 : 3].text}'),
        const Text(
            'FSI = 100 × bên thấp / bên cao. Mỗi bên dùng đáp ứng trung bình theo thời gian trên các ô của vùng (N/ô). Thanh biểu diễn trung vị các cặp đạt.'),
        for (final r in summaries)
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(title(r)),
              subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (r['median'] != null)
                      LinearProgressIndicator(
                          value: (r['median'] as num) / 100),
                    Text(
                        '${r['valid']}/${pairs.length} cặp đạt${r['q1'] == null ? '' : ' · Q1–Q3 ${r['q1'].toStringAsFixed(1)}–${r['q3'].toStringAsFixed(1)}%'}')
                  ]),
              trailing: Text(r['median'] == null
                  ? '—'
                  : '${r['median'].toStringAsFixed(1)}%')),
        for (final r in rows)
          ExpansionTile(
              initiallyExpanded: false,
              title: Text(
                  'Cặp ${r['pair']} · ${title(r)} · ${r['fsi'] == null ? '—' : '${r['fsi'].toStringAsFixed(1)}%'}'),
              subtitle: Text(r['fsi'] == null
                  ? 'Cặp chưa đủ điều kiện tính'
                  : r['left']['value'] == r['right']['value']
                      ? 'Hai bên bằng nhau'
                      : '${r['left']['value'] < r['right']['value'] ? 'Trái' : 'Phải'} có đáp ứng thấp hơn'),
              children: [
                phaseTrace(r),
                for (final s in ['left', 'right'])
                  ListTile(
                      selected: widget.position >= r[s]['start'] &&
                          widget.position < r[s]['end'],
                      title: Text(
                          '${leg(s)} · ${(r[s]['value'] == null ? null : "${r[s]['value'].toStringAsFixed(2)} N/ô") ?? reasons[r[s]['status']] ?? '—'}'),
                      subtitle: Text(
                          '${r[s]['start'].toStringAsFixed(2)}–${r[s]['end'].toStringAsFixed(2)} s'),
                      onTap: () =>
                          widget.onSeek((r[s]['start'] as num).toDouble()))
              ]),
        TextButton(
            onPressed: () => setState(() => editing = true),
            child: const Text('Chỉnh vùng và mốc bước')),
      ],
      if (data?['available'] == true && !eligible) ...[
        const Text('Đoạn này chưa đủ dữ liệu để tính FSI vùng.'),
        if (readiness != null)
          for (final s in ['left', 'right'])
            Text(
                '${leg(s)} · ${reasons[readiness[s]] ?? "có mẫu đã hiệu chuẩn và zero"}'),
        if (data?['cameraTimesAvailable'] == false)
          const Text('Thiếu thời gian khung hình gốc.'),
      ],
      if (data?['available'] == true && editing && eligible) ...[
        const Text(
            'Với bản ghi Bluetooth trực tiếp, mốc FSR là lúc máy nhận khung. Đối chiếu thời điểm tiếp xúc với video trước khi xác nhận.'),
        const Text(
            'Ô 1–48 theo hàng ma trận đã giải mã. Xác nhận gót và vùng dưới các đầu xương bàn riêng cho từng lót; với chân giả, chọn vùng đỡ tương ứng.'),
        for (var i = 0; i < 4; i++)
          TextField(
              controller: fields[i],
              enabled: !busy,
              onChanged: (_) {
                if (confirmed) setState(() => confirmed = false);
              },
              decoration: InputDecoration(
                  labelText:
                      '${leg(side(i))} · ${i.isEven ? 'gót' : 'bàn trước'}')),
        for (var i = 0; i < pairs.length; i++)
          ListTile(
              title:
                  Text('Cặp ${i + 1} · ${leg(pairs[i]['first'])} chạm trước'),
              subtitle: Text((pairs[i]['times'] as List)
                  .map((x) => x.toStringAsFixed(2))
                  .join(' / ')),
              trailing: IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: busy
                      ? null
                      : () => setState(() {
                            pairs.removeAt(i);
                            confirmed = false;
                          }))),
        DropdownButton<String>(
            value: first,
            items: [
              for (final s in ['left', 'right'])
                DropdownMenuItem(value: s, child: Text('${leg(s)} chạm trước'))
            ],
            onChanged: busy
                ? null
                : (s) => setState(() {
                      first = s!;
                      marks = List.filled(6, null);
                    })),
        const Text('Dừng video tại từng sự kiện rồi bấm mốc tương ứng.'),
        Wrap(spacing: 6, children: [
          for (var i = 0; i < 6; i++)
            ActionChip(
                label: Text(
                    '${i + 1}. ${leg(i == 0 || i == 3 || i == 4 ? first : other)} ${i.isEven ? 'chạm' : 'rời'} · ${marks[i]?.toStringAsFixed(2) ?? '—'}'),
                onPressed: busy || widget.playing
                    ? null
                    : () => setState(() => marks[i] = widget.position))
        ]),
        TextButton(
            onPressed: busy || marks.contains(null) ? null : addPair,
            child: const Text('Thêm cặp bước')),
        if (marks.any((m) => m != null))
          TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() => marks = List.filled(6, null)),
              child: const Text('Xóa mốc của cặp đang chọn')),
        if (preview != null ||
            compensateDelay ||
            data?['review']?['compensateDelay'] == true)
          CheckboxListTile(
              value: compensateDelay,
              title: const Text('Bù trễ từng lót khi tính FSI'),
              subtitle: const Text(
                  'Dùng các mốc trong phần kiểm tra độ trễ. Giữ nguyên bản ghi gốc.'),
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                        compensateDelay = v == true;
                        confirmed = false;
                      })),
        CheckboxListTile(
            value: confirmed,
            onChanged:
                busy ? null : (v) => setState(() => confirmed = v == true),
            title: const Text(
                'Đã đối chiếu vùng, cùng tải chuẩn và mốc đồng bộ video–FSR của lượt đi.')),
        FilledButton(
            onPressed: busy ||
                    !confirmed ||
                    pairs.isEmpty ||
                    marks.any((m) => m != null)
                ? null
                : save,
            child: Text(busy ? 'Đang tính…' : 'Lưu và tính FSI')),
      ],
    ]);
  }
}
