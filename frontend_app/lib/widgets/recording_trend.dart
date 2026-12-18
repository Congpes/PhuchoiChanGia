import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../models/gait_data.dart';
import '../models/recording_comparison.dart';
import '../models/recording_history.dart';

class RecordingTrend extends StatefulWidget {
  const RecordingTrend(
      {super.key,
      required this.data,
      required this.patient,
      required this.repo,
      required this.open});
  final HistoryData data;
  final Patient patient;
  final HistoryRepository repo;
  final ValueChanged<RecordingSource> open;
  @override
  State<RecordingTrend> createState() => _RecordingTrendState();
}

class _RecordingTrendState extends State<RecordingTrend> {
  String? selected;
  String side = 'left';
  Future<List<AnalysisDetails>>? pending;
  @override
  void didUpdateWidget(RecordingTrend old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data) {
      pending = null;
      selected = null;
    }
  }

  Future<List<AnalysisDetails>> load(List<RecordingSource> list) async {
    final result = <AnalysisDetails>[];
    for (final e in list) {
      if (!mounted) break;
      final d = await AnalysisDetails.load(widget.repo, e, widget.patient);
      if (d.cameraIssue(side, 'knee') == null) result.add(d);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<RecordingSource>>{};
    for (final r in widget.data.rows.reversed) {
      final full = r.children.where((e) => e.full && e.selectable);
      if (full.length != 1 || r.exercise.isEmpty) continue;
      groups.putIfAbsent(r.exercise, () => []).add(full.single);
    }
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text(
                  'Xu hướng · Gập gối lớn nhất trên đường trung bình (°)',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
              const Text(
                  'Mỗi lượt lấy một kết quả toàn lượt đã liên kết. Cần ít nhất ba lượt cùng bài, phiên bản và pha. Không gộp bài chưa rõ.'),
              Wrap(spacing: 8, children: [
                for (final s in ['left', 'right'])
                  ChoiceChip(
                      label: Text(s == 'left' ? 'Chân trái' : 'Chân phải'),
                      selected: side == s,
                      onSelected: (_) => setState(() {
                            side = s;
                            selected = null;
                            pending = null;
                          }))
              ]),
              for (final e in groups.entries)
                TextButton(
                    onPressed: e.value.length < 3
                        ? null
                        : () => setState(() {
                              selected = e.key;
                              pending = load(e.value);
                            }),
                    child: Text('${e.key} · ${e.value.length} lượt')),
              if (groups.isEmpty)
                const Text('Chưa có lượt toàn bài có tên bài đã lưu.'),
              if (pending != null)
                FutureBuilder<List<AnalysisDetails>>(
                    key: ValueKey(selected),
                    future: pending,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Text('Không thể đọc nguồn.');
                      }
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      final list = snapshot.data!;
                      if (list.length < 3 ||
                          list
                                  .map((e) => (e.phase, e.source.algorithm))
                                  .toSet()
                                  .length !=
                              1) {
                        return const Text('Chưa đủ lượt có cùng điều kiện.');
                      }
                      final points = [
                        for (var i = 0; i < list.length; i++)
                          FlSpot(
                              i.toDouble(),
                              list[i]
                                  .curve(side, 'knee')
                                  .reduce((a, b) => a > b ? a : b))
                      ];
                      return Column(children: [
                        SizedBox(
                            height: 260,
                            child: LineChart(LineChartData(
                                minX: 0,
                                maxX: (list.length - 1).toDouble(),
                                lineBarsData: [
                                  LineChartBarData(
                                      spots: points, isCurved: false)
                                ],
                                lineTouchData: LineTouchData(
                                    touchCallback: (event, response) {
                                  final spot =
                                      response?.lineBarSpots?.firstOrNull;
                                  if (event is FlTapUpEvent && spot != null) {
                                    widget.open(list[spot.spotIndex].source);
                                  }
                                }),
                                titlesData: const FlTitlesData(
                                    topTitles: AxisTitles(
                                        sideTitles:
                                            SideTitles(showTitles: false)),
                                    rightTitles: AxisTitles(
                                        sideTitles:
                                            SideTitles(showTitles: false)),
                                    bottomTitles: AxisTitles(
                                        axisNameWidget:
                                            Text('Thứ tự lượt (từ 0)'),
                                        axisNameSize: 20,
                                        sideTitles: SideTitles(
                                            showTitles: true, interval: 1)))))),
                        for (final p in points)
                          ListTile(
                              title: Text(
                                  '${p.x.toInt()} · ${list[p.x.toInt()].source.displayDate} · ${p.y.toStringAsFixed(1)}°'),
                              trailing: const Icon(Icons.open_in_new),
                              onTap: () =>
                                  widget.open(list[p.x.toInt()].source)),
                      ]);
                    }),
            ])));
  }
}
