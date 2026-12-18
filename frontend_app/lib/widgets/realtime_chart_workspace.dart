import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;

import '../l10n/app_language.dart';
import '../l10n/localized_text.dart';
import 'package:http/http.dart' as http;

import 'chart_labels.dart';
import '../theme/app_theme.dart';

enum RealtimeChartType {
  pressure,
  kneeCycle,
  trunkCycle,
  lateralTrunkCycle,
  hipCycle,
  footClearance,
}

extension RealtimeChartTypeLabel on RealtimeChartType {
  String get label => switch (this) {
        RealtimeChartType.pressure => 'FSR · 48 ô mỗi chân',
        RealtimeChartType.kneeCycle => cameraChartTitle('knee'),
        RealtimeChartType.trunkCycle => cameraChartTitle('trunk'),
        RealtimeChartType.lateralTrunkCycle =>
          cameraChartTitle('lateral_trunk'),
        RealtimeChartType.hipCycle => cameraChartTitle('hip'),
        RealtimeChartType.footClearance => 'Độ cao nhấc bàn chân',
      };

  String get selectionLabel => switch (this) {
        RealtimeChartType.trunkCycle => cameraChartSelector('trunk'),
        RealtimeChartType.lateralTrunkCycle =>
          cameraChartSelector('lateral_trunk'),
        _ => label,
      };

  IconData get icon => switch (this) {
        RealtimeChartType.pressure => Icons.grid_view_outlined,
        RealtimeChartType.kneeCycle => Icons.directions_walk,
        RealtimeChartType.trunkCycle => Icons.accessibility_new,
        RealtimeChartType.lateralTrunkCycle => Icons.balance_outlined,
        RealtimeChartType.hipCycle => Icons.monitor_heart_outlined,
        RealtimeChartType.footClearance => Icons.height,
      };
}

class RealtimeChartWorkspace extends StatefulWidget {
  const RealtimeChartWorkspace({
    super.key,
    required this.selectedCharts,
    this.onClose,
    required this.healthySide,
    this.patientHeightCm,
    this.leftLegLengthCm,
    this.rightLegLengthCm,
  });

  final Set<RealtimeChartType> selectedCharts;
  final ValueChanged<RealtimeChartType>? onClose;
  final String healthySide;
  final double? patientHeightCm;
  final double? leftLegLengthCm;
  final double? rightLegLengthCm;
  @override
  State<RealtimeChartWorkspace> createState() => _RealtimeChartWorkspaceState();
}

class _RealtimeChartWorkspaceState extends State<RealtimeChartWorkspace> {
  Timer? _timer;
  final _chartRevision = ValueNotifier<int>(0);
  bool _refreshInFlight = false;
  List<List<double>>? _leftMatrix;
  List<List<double>>? _rightMatrix;
  double? _sampleSkew;
  Map<String, dynamic> _gaitSteps = const {};
  static const int _realtimeHistoryWindow = 5;
  static const double _trunkRealtimeWindowSeconds = 3.0;
  bool _gaitOnline = false;
  int _gaitConsecutiveFailures = 0;
  @override
  void initState() {
    super.initState();
    _refresh();
    _timer =
        Timer.periodic(const Duration(milliseconds: 250), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _chartRevision.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    try {
      await Future.wait([
        if (widget.selectedCharts.contains(RealtimeChartType.pressure))
          _refreshFsr(),
        _refreshGait()
      ]);
    } finally {
      _refreshInFlight = false;
      if (mounted) _chartRevision.value++;
    }
  }

  Future<void> _refreshFsr() async {
    try {
      final response = await http
          .get(Uri.parse('http://127.0.0.1:8000/fsr/latest'))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode != 200) throw Exception();
      final fsr = jsonDecode(response.body);
      List<List<double>>? read(String side) =>
          fsr[side]?['connected'] == true && fsr[side]?['freshForDisplay'] != false
          ? _matrix(fsr[side], field: 'forceValues')
          : null;
      final left = read('left'), right = read('right');
      final leftTime = fsr['left']?['sampledAt'],
          rightTime = fsr['right']?['sampledAt'];
      final skew = left != null &&
              right != null &&
              leftTime is num &&
              rightTime is num &&
              fsr['left']?['timestampValid'] == true &&
              fsr['right']?['timestampValid'] == true
          ? (leftTime - rightTime).abs().toDouble()
          : null;
      if (mounted) {
        setState(() {
          _leftMatrix = left;
          _rightMatrix = right;
          _sampleSkew = skew;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _leftMatrix = null;
          _rightMatrix = null;
          _sampleSkew = null;
        });
      }
    }
  }

  Future<void> _refreshGait() async {
    try {
      final query = <String, String>{
        'window': '$_realtimeHistoryWindow',
        if (widget.patientHeightCm != null)
          'height_cm': '${widget.patientHeightCm}',
        if (widget.leftLegLengthCm != null)
          'left_leg_length_cm': '${widget.leftLegLengthCm}',
        if (widget.rightLegLengthCm != null)
          'right_leg_length_cm': '${widget.rightLegLengthCm}',
      };
      final response = await http
          .get(Uri.http('127.0.0.1:8000', '/gait/steps', query))
          .timeout(const Duration(milliseconds: 2200));
      if (!mounted) return;
      if (response.statusCode != 200) {
        _gaitConsecutiveFailures++;
        if (_gaitConsecutiveFailures >= 3) {
          setState(() => _gaitOnline = false);
        }
        return;
      }
      final gait = jsonDecode(response.body) as Map<String, dynamic>;
      _gaitConsecutiveFailures = 0;
      setState(() {
        _gaitSteps = gait;
        _gaitOnline = true;
      });
    } catch (_) {
      _gaitConsecutiveFailures++;
      if (mounted && _gaitConsecutiveFailures >= 3) {
        setState(() => _gaitOnline = false);
      }
    }
  }

  String _gaitEmptyMessage() {
    if (!_gaitOnline) return 'Backend chưa chạy hoặc chưa phản hồi.';
    if (_gaitSteps['poseDetected'] != true) {
      return 'Camera dọc chưa thấy đủ toàn thân. Hãy đứng lùi để thấy từ vai đến bàn chân.';
    }
    final samples = (_gaitSteps['sampleCount'] as num?)?.toInt() ?? 0;
    return 'Đã nhận $samples mẫu. Hãy hoàn tất ít nhất một bước trái và một bước phải.';
  }

  List<List<double>>? _matrix(dynamic sample, {String field = 'values'}) {
    final values = sample is Map ? sample[field] : null;
    if (values is! List) return null;
    return values
        .whereType<List>()
        .map((row) => row.map((value) => (value as num).toDouble()).toList())
        .toList();
  }

  List<double> _curve(dynamic values) => values is List
      ? values
          .map((value) => value is num ? value.toDouble() : double.nan)
          .toList()
      : const [];

  List<Map<String, dynamic>> _gaitCycles() {
    final source = _gaitSteps['cycles'];
    if (source is! List) return const [];
    return source
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Map<String, dynamic>? _activeGaitCycle() {
    final cycles = _gaitCycles();
    return cycles.isEmpty ? null : cycles.last;
  }

  List<double> _curveFromGaitCycle(
    Map<String, dynamic>? cycle,
    String side,
    String metric,
  ) {
    final sideData = cycle?[side];
    final curves = sideData is Map ? sideData['curves'] : null;
    return _curve(curves is Map ? curves[metric] : null);
  }

  List<double> _gaitCurve(String side, String metric) =>
      _curveFromGaitCycle(_activeGaitCycle(), side, metric);
  ({List<double> values, List<double> times}) _continuousTrunkCurve(
      String metric) {
    final live = _gaitSteps['liveWaveform'];
    if (live is! Map) return (values: <double>[], times: <double>[]);
    return (
      values: _curve(live['central']?[metric]),
      times: _curve(live['timestamps'])
    );
  }

  @override
  Widget build(BuildContext context) {
    final charts =
        RealtimeChartType.values.where(widget.selectedCharts.contains).toList();
    if (charts.isEmpty) return _emptyState();
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columns =
                  charts.length == 1 || constraints.maxWidth < 580 ? 1 : 2;
              final extent=max(205.0,constraints.maxHeight-16);
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: extent,
                ),
                itemCount: charts.length,
                itemBuilder: (_, index) => _chartCard(charts[index]),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _emptyState() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.insert_chart_outlined,
            size: 34,
            color: AppColors.baseline,
          ),
          SizedBox(height: 10),
          Text(
            'Ch\u1ecdn bi\u1ec3u \u0111\u1ed3 t\u1eeb menu b\u00ean tr\u00e1i \u0111\u1ec3 hi\u1ec3n th\u1ecb v\u00e0 so s\u00e1nh d\u1eef li\u1ec7u.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _chartCard(RealtimeChartType type) {
    final isGait = type != RealtimeChartType.pressure;
    final gaitCycles = (_gaitSteps['cycleCount'] as num?)?.toInt() ?? 0;
    final gaitPoseDetected = _gaitSteps['poseDetected'] == true;
    final gaitQuality = _gaitSteps['poseQuality'];
    final gaitUnreliable =
        gaitQuality is Map && gaitQuality['status'] == 'unreliable';

    return Container(
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 6),
            child: Row(
              children: [
                Icon(type.icon, size: 16, color: AppColors.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    type.label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (isGait&&MediaQuery.sizeOf(context).width>800) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: !_gaitOnline
                          ? AppColors.critical
                          : gaitUnreliable
                              ? AppColors.warning
                              : gaitCycles > 0
                                  ? AppColors.accentGreen
                                  : gaitPoseDetected
                                      ? AppColors.warning
                                      : AppColors.baseline,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    !_gaitOnline
                        ? 'Backend chưa kết nối'
                        : gaitCycles > 0
                            ? gaitUnreliable
                                ? '$gaitCycles cặp bước · cần kiểm tra'
                                : '$gaitCycles cặp bước'
                            : gaitPoseDetected
                                ? 'Đang thu chuyển động'
                                : 'Chưa thấy toàn thân',
                    style: const TextStyle(
                      fontSize: 9,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                if(widget.onClose!=null)IconButton(tooltip:'Đóng ${type.selectionLabel}',icon:const Icon(Icons.close,size:16),visualDensity:VisualDensity.compact,onPressed:()=>widget.onClose!(type)),
                IconButton(
                  onPressed: () => _showExpanded(type),
                  icon: const Icon(Icons.open_in_full, size: 15),
                  tooltip: context.tr('Ph\u00f3ng to'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
              child: _chartBody(type),
            ),
          ),
          _legend(type),
        ],
      ),
    );
  }

  Widget _legend(RealtimeChartType type) {
    if (type == RealtimeChartType.pressure) {
      return const SizedBox(height: 6);
    }
    if (type == RealtimeChartType.trunkCycle ||
        type == RealtimeChartType.lateralTrunkCycle) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 7),
        child: Wrap(
          alignment: WrapAlignment.center,
          children: [
            _Legend(
              color: AppColors.leftLeg,
              label: 'Trục thân trung tâm',
            ),
          ],
        ),
      );
    }
    String label(String side) {
      return chartLegLabel(side);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 18,
        runSpacing: 4,
        children: [
          _Legend(color: AppColors.leftLeg, label: label('left')),
          _Legend(
            color: AppColors.rightLeg,
            label: label('right'),
            dashed: true,
          ),
        ],
      ),
    );
  }

  void _showExpanded(RealtimeChartType type) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: SizedBox(
          width: 920,
          height: 580,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(type.icon, color: AppColors.accent),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        type.label,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const Divider(color: AppColors.border),
                Expanded(
                    child: AnimatedBuilder(
                        animation: _chartRevision,
                        builder: (_, __) => _chartBody(type))),
                _legend(type),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chartBody(RealtimeChartType type) {
    if (!_gaitOnline && type != RealtimeChartType.pressure) {
      return const Center(child: Text('Đang chờ dữ liệu camera.'));
    }
    final sagittalTrunk = _continuousTrunkCurve('trunk');
    final lateralTrunk = _continuousTrunkCurve('lateral_trunk');
    return switch (type) {
      RealtimeChartType.pressure => _pressureView(),
      RealtimeChartType.kneeCycle => _lineChart(
          _gaitCurve('left', 'knee'),
          _gaitCurve('right', 'knee'),
          xLabel: '% pha bước chuẩn hóa',
          yLabel: 'Góc gối (°) · 0° = duỗi thẳng',
          emptyMessage: _gaitEmptyMessage(),
          showPeakSummary: true,
        ),
      RealtimeChartType.hipCycle => _lineChart(
          _gaitCurve('left', 'hip'),
          _gaitCurve('right', 'hip'),
          xLabel: '% pha bước chuẩn hóa',
          yLabel: 'Góc hông (°) · góc đùi–thân 2D',
          emptyMessage: _gaitEmptyMessage(),
          showPeakSummary: true,
        ),
      RealtimeChartType.trunkCycle => _lineChart(
          sagittalTrunk.values,
          const [],
          xValues: sagittalTrunk.times,
          fixedMaxX: _trunkRealtimeWindowSeconds,
          xLabel: 'Thời gian realtime (giây) · 3 giây gần nhất',
          yLabel: 'Góc nghiêng thân (°) · trước–sau',
          dataSummary: cameraChartDirection('trunk'),
          emptyMessage:
              'Đang chờ trục vai–hông từ camera ngang để vẽ realtime.',
        ),
      RealtimeChartType.lateralTrunkCycle => _lineChart(
          lateralTrunk.values,
          const [],
          xValues: lateralTrunk.times,
          fixedMaxX: _trunkRealtimeWindowSeconds,
          xLabel: 'Thời gian realtime (giây) · 3 giây gần nhất',
          yLabel: 'Góc nghiêng thân (°) · trái–phải',
          dataSummary: cameraChartDirection('lateral_trunk'),
          emptyMessage:
              'Đang chờ trục vai–hông từ camera chính diện để vẽ realtime.',
        ),
      RealtimeChartType.footClearance => _footClearanceBarChart(),
    };
  }

  Widget _footClearanceBarChart() {
    final cycles = _gaitCycles();
    final latest = cycles.isEmpty ? null : cycles.last;
    Map<String, dynamic>? summary(String side) {
      final sideData = latest?[side];
      final value = sideData is Map ? sideData['footClearance'] : null;
      return value is Map ? Map<String, dynamic>.from(value) : null;
    }

    final left = summary('left');
    final right = summary('right');
    double? value(Map<String, dynamic>? source, String key) =>
        (source?[key] as num?)?.toDouble();
    final leftPeak = value(left, 'peakCm');
    final rightPeak = value(right, 'peakCm');
    final leftMtc = value(left, 'mtcCm');
    final rightMtc = value(right, 'mtcCm');
    final values = [leftPeak, rightPeak, leftMtc, rightMtc]
        .whereType<double>()
        .where((item) => item.isFinite)
        .toList();
    if (values.isEmpty) {
      final missingMeasurements =
          widget.leftLegLengthCm == null || widget.rightLegLengthCm == null;
      return Center(
        child: Text(
          missingMeasurements
              ? 'Nhập chiều dài chân trái/phải trong hồ sơ để đổi pixel sang cm.'
              : '${_gaitEmptyMessage()}\nCần thấy rõ hông, gối, gót và mũi chân.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      );
    }
    // Quantize the live axis to 5 cm steps so ordinary frame-to-frame changes
    // do not make the bars appear to jump in size.
    final requestedMaxY = values.reduce(max) * 1.22;
    final maxY = max(5.0, (requestedMaxY / 5).ceil() * 5.0);
    BarChartGroupData group(int x, double? leftValue, double? rightValue) {
      return BarChartGroupData(
        x: x,
        barsSpace: 7,
        barRods: [
          if (leftValue != null)
            BarChartRodData(
              toY: leftValue,
              width: 20,
              color: AppColors.leftLeg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(4)),
            ),
          if (rightValue != null)
            BarChartRodData(
              toY: rightValue,
              width: 20,
              color: AppColors.rightLeg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(4)),
            ),
        ],
      );
    }

    String text(double? number) =>
        number == null ? '—' : number.toStringAsFixed(1);
    final pairIndex = (latest?['pairIndex'] as num?)?.toInt();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cặp bước ${pairIndex ?? cycles.length} gần nhất · cm ước tính theo chiều dài chân',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 9, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 3),
        Wrap(
          spacing: 18,
          runSpacing: 2,
          children: [
            Text(
              'Peak  T ${text(leftPeak)} · P ${text(rightPeak)} cm',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
            ),
            Text(
              'MTC  T ${text(leftMtc)} · P ${text(rightMtc)} cm',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Expanded(
          child: BarChart(
            BarChartData(
              minY: 0,
              maxY: maxY,
              alignment: BarChartAlignment.spaceAround,
              barGroups: [
                group(0, leftPeak, rightPeak),
                group(1, leftMtc, rightMtc),
              ],
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) => const FlLine(
                  color: AppColors.border,
                  strokeWidth: 0.7,
                  dashArray: [4, 4],
                ),
              ),
              borderData: FlBorderData(show: false),
              barTouchData: BarTouchData(enabled: true),
              titlesData: FlTitlesData(
                topTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  axisNameWidget:
                      const Text('cm', style: TextStyle(fontSize: 9)),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 34,
                    getTitlesWidget: (number, _) => Text(
                      number.toStringAsFixed(number >= 10 ? 0 : 1),
                      style: const TextStyle(fontSize: 8),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 24,
                    getTitlesWidget: (number, _) => Text(
                      number.round() == 0 ? 'Peak' : 'MTC ước tính',
                      style: const TextStyle(fontSize: 9),
                    ),
                  ),
                ),
              ),
            ),
            duration: Duration.zero,
            curve: Curves.easeOutCubic,
          ),
        ),
      ],
    );
  }

  Widget _pressureView() {
    final sides = [_leftMatrix, _rightMatrix];
    const topOfScale = 20.0;
    return Column(children: [
      const Text('Thang màu 0–20 N/ô · từ 20 N cùng màu đậm nhất',
          style: TextStyle(fontSize: 10)),
      if (_sampleSkew != null)
        Text('Lệch giờ mẫu trái–phải: ${(_sampleSkew! * 1000).round()} ms',
            style: TextStyle(
                fontSize: 10,
                color: _sampleSkew! > .1
                    ? AppColors.warning
                    : AppColors.textSecondary)),
      Expanded(
          child: Row(children: [
        for (var i = 0; i < 2; i++)
          Expanded(
              child: Column(children: [
            Text(i == 0 ? 'Trái' : 'Phải'),
            if (sides[i] == null)
              const Text('Chưa có mẫu')
            else
              Expanded(
                  child: Column(children: [
                for (final (ri, row) in sides[i]!.indexed)
                  Expanded(
                      child: Row(children: [
                    for (final (ci, value) in row.indexed)
                      Expanded(
                          child: Tooltip(
                              message:
                                  'Ô ${ri * 4 + ci + 1} · ${value.toStringAsFixed(2)} N (ước tính)',
                              child: Container(
                                  margin: const EdgeInsets.all(1),
                                  color: Color.lerp(
                                      Colors.grey.shade200,
                                      Colors.teal,
                                      (value / topOfScale).clamp(0, 1)))))
                  ]))
              ])),
          ]))
      ])),
    ]);
  }

  Widget _lineChart(
    List<double> left,
    List<double> right, {
    required String xLabel,
    required String yLabel,
    List<double>? xValues,
    double? fixedMaxX,
    double? minimumMaxY,
    String emptyMessage = 'Chưa có dữ liệu realtime.',
    bool showPeakSummary = false,
    String? dataSummary,
  }) {
    if (left.isEmpty && right.isEmpty) {
      return Center(
        child: Text(
          emptyMessage,
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.textSecondary,
          ),
        ),
      );
    }

    final sampleCount = max(left.length, right.length);
    final normalizedCycle = xLabel.startsWith('%');
    final hasExplicitTimes = xValues != null && xValues.length >= sampleCount;
    final xScale = normalizedCycle
        ? (sampleCount <= 1 ? 1.0 : 100 / (sampleCount - 1))
        : 0.2;
    final maxX = fixedMaxX ??
        (hasExplicitTimes
            ? max(1.0, xValues.take(sampleCount).reduce(max))
            : max(1.0, (sampleCount - 1) * xScale));
    final xInterval = normalizedCycle ? 20.0 : max(1.0, maxX / 5);
    final plottedValues =
        <double>[...left, ...right].where((value) => value.isFinite).toList();
    if (plottedValues.isEmpty) {
      return const Center(child: Text('Chưa đủ dữ liệu camera tại cặp này.'));
    }
    final dataMin = plottedValues.reduce(min);
    final dataMax = plottedValues.reduce(max);
    final ySpan = max(1.0, dataMax - dataMin);
    final yPadding = max(2.0, ySpan * 0.12);
    final isFlexionAngle = showPeakSummary;
    final lowerYLabel = yLabel.toLowerCase();
    final isSignedTrunkAngle = lowerYLabel.contains('nghiêng thân');
    final isRelativeLoad =
        lowerYLabel.contains('tải') || lowerYLabel.contains('lực');
    final signedExtent = max(
      5.0,
      ((max(dataMin.abs(), dataMax.abs()) + yPadding) / 5).ceil() * 5.0,
    );
    final chartMinY = isSignedTrunkAngle
        ? -signedExtent
        : isRelativeLoad
            ? 0.0
            : min(0.0, dataMin - yPadding);
    final automaticMaxY = isSignedTrunkAngle
        ? signedExtent
        : isFlexionAngle
            ? max(50.0, dataMax + yPadding)
            : dataMax + yPadding;
    final chartMaxY = minimumMaxY ?? automaticMaxY;

    String peakSummary(String label, List<double> values) {
      if (values.isEmpty) return '';
      var peakIndex = values.indexWhere((value) => value.isFinite);
      if (peakIndex < 0) return '$label —';
      for (var index = 1; index < values.length; index++) {
        if (values[index] > values[peakIndex]) peakIndex = index;
      }
      final phase =
          values.length <= 1 ? 0.0 : 100.0 * peakIndex / (values.length - 1);
      return '$label ${values[peakIndex].toStringAsFixed(1)}° · ${phase.toStringAsFixed(0)}%';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              List<Widget> summaries() => [
                    if (dataSummary != null)
                      Text(
                        dataSummary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    if (showPeakSummary && left.isNotEmpty)
                      Text(
                        peakSummary('Peak T', left),
                        style: const TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: AppColors.leftLeg,
                        ),
                      ),
                    if (showPeakSummary && right.isNotEmpty)
                      Text(
                        peakSummary('Peak P', right),
                        style: const TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: AppColors.rightLeg,
                        ),
                      ),
                  ];

              final hasSummary = dataSummary != null ||
                  (showPeakSummary && (left.isNotEmpty || right.isNotEmpty));
              final title = Text(
                yLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9,
                  color: AppColors.textSecondary,
                ),
              );
              if (!hasSummary) return title;

              final compact = constraints.maxWidth < 560;
              final details = Wrap(
                alignment: compact ? WrapAlignment.start : WrapAlignment.end,
                spacing: 10,
                runSpacing: 2,
                children: summaries(),
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: 2),
                    details,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: title),
                  const SizedBox(width: 10),
                  Flexible(child: details),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: maxX,
              minY: chartMinY,
              maxY: chartMaxY,
              gridData: FlGridData(
                show: true,
                drawVerticalLine: true,
                horizontalInterval: minimumMaxY == null ? null : 50,
                getDrawingHorizontalLine: (_) => const FlLine(
                  color: AppColors.border,
                  strokeWidth: 0.7,
                  dashArray: [4, 4],
                ),
                getDrawingVerticalLine: (_) => const FlLine(
                  color: AppColors.border,
                  strokeWidth: 0.7,
                  dashArray: [4, 4],
                ),
              ),
              borderData: FlBorderData(
                show: true,
                border: Border.all(color: AppColors.border),
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 46,
                    interval: minimumMaxY == null ? null : 50,
                    getTitlesWidget: (value, _) => Text(
                      _formatAxisValue(value),
                      style: const TextStyle(fontSize: 8),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  axisNameWidget: Text(
                    xLabel,
                    style: const TextStyle(fontSize: 9),
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: xInterval,
                    reservedSize: 25,
                    getTitlesWidget: (value, _) => Text(
                      normalizedCycle
                          ? value.toStringAsFixed(0)
                          : value.toStringAsFixed(1),
                      style: const TextStyle(fontSize: 8),
                    ),
                  ),
                ),
              ),
              lineBarsData: [
                _series(
                  left,
                  AppColors.leftLeg,
                  xScale: xScale,
                  xValues: hasExplicitTimes ? xValues : null,
                ),
                _series(
                  right,
                  AppColors.rightLeg,
                  xScale: xScale,
                  xValues: hasExplicitTimes ? xValues : null,
                  dashed: true,
                ),
              ],
              lineTouchData: const LineTouchData(enabled: false),
            ),
            duration: Duration.zero,
            curve: Curves.easeOutCubic,
          ),
        ),
      ],
    );
  }

  String _formatAxisValue(double value) {
    final magnitude = value.abs();
    if (magnitude >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (magnitude >= 1000) {
      return '${(value / 1000).toStringAsFixed(magnitude >= 10000 ? 0 : 1)}K';
    }
    return value.toStringAsFixed(0);
  }

  LineChartBarData _series(
    List<double> values,
    Color color, {
    required double xScale,
    List<double>? xValues,
    bool dashed = false,
  }) {
    return LineChartBarData(
      spots: [
        for (var i = 0; i < values.length; i++) ...[
          if (xValues != null &&
              i > 0 &&
              i < xValues.length &&
              xValues[i] - xValues[i - 1] > 0.25)
            FlSpot.nullSpot,
          if (!values[i].isFinite ||
              (xValues != null &&
                  (i >= xValues.length || !xValues[i].isFinite)))
            FlSpot.nullSpot
          else
            FlSpot(xValues == null ? i * xScale : xValues[i], values[i]),
        ],
      ],
      color: color,
      barWidth: 2.4,
      isCurved: false,
      preventCurveOverShooting: true,
      isStrokeCapRound: true,
      isStrokeJoinRound: true,
      dashArray: dashed ? const [8, 5] : null,
      dotData: const FlDotData(show: false),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(
      {required this.color, required this.label, this.dashed = false});

  final Color color;
  final String label;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 20,
          child: Row(
            children: List.generate(
              dashed ? 3 : 1,
              (_) => Expanded(
                child: Container(
                  height: 2.4,
                  margin: EdgeInsets.symmetric(horizontal: dashed ? 1 : 0),
                  color: color,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 9,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}
