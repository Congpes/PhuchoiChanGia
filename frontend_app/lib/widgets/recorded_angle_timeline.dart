import 'dart:convert';
import '../theme/app_theme.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class RecordedAngleTimeline extends StatefulWidget {
  const RecordedAngleTimeline(
      {super.key,
      required this.scanId,
      required this.position,
      required this.balance,
      required this.start,
      required this.end});
  final String scanId;
  final bool balance;
  final double position, start, end;
  @override
  State<RecordedAngleTimeline> createState() => _RecordedAngleTimelineState();
}

class _RecordedAngleTimelineState extends State<RecordedAngleTimeline> {
  late final Future<Map> source = load();
  Future<Map> load() async {
    final res = await http
        .get(Uri.parse(
            'http://127.0.0.1:8000/scans/${widget.scanId}/gait-analysis'))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) throw Exception('Không tải được góc khớp.');
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final analysis = data['videoPoseAnalysis'];
    return data['angleTimeline'] ??
        analysis?['angleTimeline'] ??
        analysis?['continuousTrunk'] ??
        {};
  }

  Widget chart(Map data, String title, List<String> keys) {
    final times = data['timestamps'] as List? ?? [];
    final lines = <LineChartBarData>[];
    for (var side = 0; side < keys.length; side++) {
      final v = data[keys[side]] as List? ?? [];
      var points = <FlSpot>[];
      void flush() {
        if (points.isEmpty) return;
        lines.add(LineChartBarData(
            spots: points,
            color: side == 0 ? AppColors.leftLeg : AppColors.rightLeg,
            dashArray: side == 1 ? const [8, 5] : null,
            barWidth: 2,
            dotData: FlDotData(show: points.length == 1)));
        points = [];
      }

      for (var i = 0; i < times.length && i < v.length; i++) {
        final t = times[i], y = v[i];
        if (t is! num ||
            y is! num ||
            !t.isFinite ||
            !y.isFinite ||
            t < widget.start ||
            t > widget.end) {
          flush();
          continue;
        }
        if (points.isNotEmpty && t - points.last.x > 0.25) flush();
        points.add(FlSpot(t.toDouble(), y.toDouble()));
      }
      flush();
    }
    return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              '$title (°) · thời gian bản ghi (s)${keys.length == 2 ? ' · trái xanh / phải đỏ nét đứt' : ''}'),
          if (lines.isEmpty)
            const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                    'Thiếu chuỗi góc có timestamp. Có thể phân tích lại từ video gốc.'))
          else
            SizedBox(
                height: 170,
                child: LineChart(
                    LineChartData(
                        minX: widget.start,
                        maxX: widget.end,
                        titlesData: const FlTitlesData(
                            topTitles: AxisTitles(), rightTitles: AxisTitles()),
                        clipData: const FlClipData.all(),
                        lineBarsData: lines,
                        extraLinesData: ExtraLinesData(verticalLines: [
                          VerticalLine(
                              x: widget.position,
                              color: Colors.black54,
                              strokeWidth: 1)
                        ])),
                    duration: Duration.zero)),
        ]));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map>(
      future: source,
      builder: (context, s) {
        if (s.hasError) {
          return const Center(
              child: Text('Không tải được chuỗi góc của bản ghi.'));
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return ListView(
            children: widget.balance
                ? [
                    chart(s.data!, 'Nghiêng trước–sau', ['trunk']),
                    chart(s.data!, 'Nghiêng trái–phải', ['lateral_trunk'])
                  ]
                : [
                    chart(s.data!, 'Góc gối', ['left_knee', 'right_knee']),
                    chart(s.data!, 'Góc hông', ['left_hip', 'right_hip'])
                  ]);
      });
}
