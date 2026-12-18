import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../demo/phone_reference.dart';
import '../l10n/localized_text.dart';
import '../theme/app_theme.dart';
import 'smoothed_line_chart.dart';
import 'video_stream.dart';

enum PhoneDemoAngle { knee, hip, trunk, lateralTrunk }

class PhoneDemoCharts extends StatefulWidget {
  const PhoneDemoCharts({
    super.key,
    required this.controller,
    this.showSummary = false,
    this.angles = const {
      PhoneDemoAngle.knee,
      PhoneDemoAngle.hip,
      PhoneDemoAngle.trunk,
      PhoneDemoAngle.lateralTrunk,
    },
  });

  final SyncedVideoController controller;
  final bool showSummary;
  final Set<PhoneDemoAngle> angles;

  @override
  State<PhoneDemoCharts> createState() => _PhoneDemoChartsState();
}

class _PhoneDemoChartsState extends State<PhoneDemoCharts> {
  static const _sides = ['left', 'right'];
  static const _colors = [AppColors.leftLeg, AppColors.rightLeg];
  static const _angleTickWidth = 42.0;
  static const _axisNameSize = 18.0;

  Map<String, dynamic>? _gait;
  Map<String, dynamic>? _signals;
  String? _error;
  double _fps = 30;
  int _sagittalReferenceStartFrame = 0;
  bool _signedHip = false;
  int _windowIndex = -1;

  List<dynamic> get _windows => _gait?['windows'] as List? ?? const [];
  bool get _hasLegAngles =>
      widget.angles.contains(PhoneDemoAngle.knee) ||
      widget.angles.contains(PhoneDemoAngle.hip);

  ({double start, double end}) get _window {
    if (!_hasLegAngles || _windowIndex < 0 || _windowIndex >= _windows.length) {
      return (start: 0, end: phoneReferenceDuration);
    }
    final window = _windows[_windowIndex] as Map;
    return (
      start: (window['start'] as num).toDouble(),
      end: (window['end'] as num).toDouble(),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_followWindow);
    _load();
  }

  void _followWindow() {
    if (_windowIndex < 0) return;
    final position = widget.controller.positionSeconds;
    if (position < _window.start - .001 || position > _window.end + .001) {
      setState(() => _windowIndex = -1);
    }
  }

  @override
  void didUpdateWidget(covariant PhoneDemoCharts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_followWindow);
      widget.controller.addListener(_followWindow);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_followWindow);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final gait = jsonDecode(
              await rootBundle.loadString('assets/demo/phone-02-gait.json'))
          as Map<String, dynamic>;
      final response = await http
          .get(Uri.parse('http://127.0.0.1:8000/phone-demos/phone-02'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final preview = data['cameraPreview'] as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _gait = gait;
        _signals = preview['signals'] as Map<String, dynamic>;
        _fps = (preview['fps'] as num).toDouble();
        _sagittalReferenceStartFrame =
            (preview['sagittalReferenceStartFrame'] as num?)?.toInt() ?? 0;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Chưa tải được dữ liệu góc của video.');
      }
    }
  }

  LineChartBarData _line(List<FlSpot> points, Color color,
          {bool dashed = false, double width = 2}) =>
      LineChartBarData(
        spots: points,
        color: color,
        barWidth: width,
        dashArray: dashed ? const [5, 3] : null,
        isStrokeCapRound: true,
        dotData: FlDotData(show: points.length == 1 && width > 0),
      );

  List<FlSpot> _percentSpots(List values,
      {List? sd, int direction = 0, double floor = double.negativeInfinity}) {
    return [
      for (var i = 0; i < values.length; i++)
        FlSpot(
            i * 100 / math.max(1, values.length - 1),
            math.max(
              floor,
              (values[i] as num).toDouble() +
                  (sd == null ? 0 : direction * (sd[i] as num)),
            )),
    ];
  }

  Widget _plot({
    required List<LineChartBarData> lines,
    required double start,
    required double end,
    required double xInterval,
    required double yInterval,
    required double yMin,
    required double yMax,
    String? xUnit,
    List<BetweenBarsData> bands = const [],
    List<VerticalLine> markers = const [],
  }) {
    const labelStyle = TextStyle(fontSize: 10, color: AppColors.textSecondary);
    return LineChart(
      LineChartData(
        minX: start,
        maxX: end,
        baselineX: start,
        minY: yMin,
        maxY: yMax,
        clipData: const FlClipData.all(),
        lineTouchData: const LineTouchData(enabled: false),
        extraLinesData: ExtraLinesData(verticalLines: markers),
        lineBarsData: lines,
        betweenBarsData: bands,
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            axisNameWidget:
                xUnit == null ? null : Text(xUnit, style: labelStyle),
            axisNameSize: _axisNameSize,
            sideTitles: SideTitles(
              showTitles: true,
              interval: xInterval,
              reservedSize: 25,
              getTitlesWidget: (value, meta) {
                if (value != end && (value - end).abs() < 1e-7) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  axisSide: meta.axisSide,
                  fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                  child: Text(value.toStringAsFixed(xInterval < 1 ? 1 : 0),
                      style: labelStyle),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            axisNameWidget: const Text('(°)', style: labelStyle),
            axisNameSize: _axisNameSize,
            sideTitles: SideTitles(
              showTitles: true,
              interval: yInterval,
              reservedSize: _angleTickWidth,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                axisSide: meta.axisSide,
                fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                child: Text('${value.toStringAsFixed(0)}°',
                    style: labelStyle, softWrap: false),
              ),
            ),
          ),
        ),
        borderData: FlBorderData(
            show: true, border: Border.all(color: AppColors.border)),
        gridData: FlGridData(
          horizontalInterval: yInterval,
          verticalInterval: xInterval,
          getDrawingHorizontalLine: (_) =>
              const FlLine(color: AppColors.border, strokeWidth: 0.7),
          getDrawingVerticalLine: (_) =>
              const FlLine(color: AppColors.border, strokeWidth: 0.7),
        ),
      ),
      duration: Duration.zero,
    );
  }

  Widget _card(String title, String? detail, Widget child, {Widget? phases}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (detail != null)
              Text(detail,
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.textSecondary)),
            const SizedBox(height: 10),
            SizedBox(height: 185, child: child),
            if (phases != null) phases,
          ],
        ),
      ),
    );
  }

  Map? _sideData(String joint, String side) =>
      _gait?['joints']?[joint]?[side] as Map?;

  Widget _summary(String title, String joint, bool smooth) {
    final lines = <LineChartBarData>[];
    final bands = <BetweenBarsData>[];
    final markers = <VerticalLine>[];
    final counts = <String>[];
    final toeOffLabels = <String>[];
    for (var i = 0; i < _sides.length; i++) {
      final group =
          _sideData(joint, _sides[i])?[smooth ? 'smoothed' : 'raw'] as Map?;
      if (group == null) continue;
      final mean = group['mean'] as List;
      if (mean.isEmpty) continue;
      final sd = group['sd'] as List;
      final cycles = group['cycles'] as List;
      final color = _colors[i];
      final label = i == 0 ? 'Trái' : 'Phải';
      counts.add('$label ${cycles.length} chu kỳ');
      if (sd.length == mean.length) {
        final lower = lines.length;
        lines
          ..add(_line(
              _percentSpots(mean,
                  sd: sd,
                  direction: -1,
                  floor: joint == 'hipSigned' ? double.negativeInfinity : 0),
              Colors.transparent,
              width: 0))
          ..add(_line(
              _percentSpots(mean, sd: sd, direction: 1), Colors.transparent,
              width: 0));
        bands.add(BetweenBarsData(
            fromIndex: lower,
            toIndex: lower + 1,
            color: color.withValues(alpha: 0.13)));
      }
      for (final cycle in cycles.whereType<List>()) {
        lines.add(_line(_percentSpots(cycle), color.withValues(alpha: 0.23),
            width: 0.75));
      }
      lines.add(_line(_percentSpots(mean), color, dashed: i == 1));
      if (group['toeOff'] case final num toeOff) {
        toeOffLabels.add('$label ${toeOff.round()}%');
        markers.add(VerticalLine(
          x: toeOff.toDouble(),
          color: color.withValues(alpha: 0.65),
          strokeWidth: 1,
          dashArray: [3, 3],
        ));
      }
    }
    final axis = _angleAxis(joint, lines);
    return _card(
      title,
      'Chu kỳ cùng chân (%) · Mean ± SD · ${counts.join(' · ')}',
      lines.isEmpty
          ? const Center(child: Text('Chưa có chu kỳ đầy đủ trong video'))
          : _plot(
              lines: lines,
              bands: bands,
              markers: markers,
              start: 0,
              end: 100,
              xInterval: 20,
              yInterval: axis.interval,
              yMin: axis.min,
              yMax: axis.max,
            ),
      phases: toeOffLabels.isEmpty
          ? null
          : Text('Rời đất ước tính · ${toeOffLabels.join(' · ')}',
              style: const TextStyle(
                  fontSize: 10, color: AppColors.textSecondary)),
    );
  }

  Iterable<(double, dynamic)> _timeline(String joint, int side, bool smooth) {
    if (_sideData(joint, _sides[side])?['timeline'] case final List data) {
      return data.whereType<List>().map(
          (point) => ((point[0] as num).toDouble(), point[smooth ? 2 : 1]));
    }
    final values =
        _signals?[joint]?[smooth ? 'filtered' : 'raw'] as List? ?? [];
    final firstFrame = joint == 'trunkFront' ? _sagittalReferenceStartFrame : 0;
    return values.indexed
        .skip(firstFrame)
        .map((entry) => (entry.$1 / _fps, entry.$2));
  }

  ({double min, double max, double interval}) _angleAxis(
      String joint, List<LineChartBarData> lines) {
    final bounds = switch (joint) {
      'knee' => (0.0, 90.0, 30.0),
      'hip' => (0.0, 60.0, 30.0),
      'hipSigned' => (-30.0, 30.0, 15.0),
      _ => (-5.0, 5.0, 5.0),
    };
    var (min, max, interval) = bounds;
    for (final line in lines) {
      for (final spot in line.spots) {
        min = math.min(min, (spot.y / interval).floor() * interval);
        max = math.max(max, (spot.y / interval).ceil() * interval);
      }
    }
    return (min: min, max: max, interval: interval);
  }

  Widget _phaseBands(double start, double end) {
    return Column(
      children: [
        for (var i = 0; i < _sides.length; i++)
          Row(
            children: [
              SizedBox(
                width: _angleTickWidth + _axisNameSize,
                child: Text(i == 0 ? 'Trái' : 'Phải',
                    style: TextStyle(fontSize: 10, color: _colors[i])),
              ),
              Expanded(
                child: SizedBox(
                  height: 11,
                  child: LayoutBuilder(
                    builder: (context, size) {
                      final spans =
                          _gait?['phaseSpans']?[_sides[i]] as List? ?? [];
                      return Stack(
                        children: [
                          for (final span in spans.whereType<Map>())
                            if ((span['start'] as num) < end &&
                                (span['end'] as num) > start)
                              Positioned(
                                left: size.maxWidth *
                                    (math.max(start, span['start'] as num) -
                                        start) /
                                    (end - start),
                                width: size.maxWidth *
                                    (math.min(end, span['end'] as num) -
                                        math.max(start, span['start'] as num)) /
                                    (end - start),
                                height: 8,
                                child: ColoredBox(
                                    color: span['phase'] == 'stance'
                                        ? _colors[i].withValues(alpha: 0.25)
                                        : AppColors.surfaceMuted),
                              ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        const Text('Pha ước tính · Màu: trụ · Xám: đu đưa',
            style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
      ],
    );
  }

  Widget _timeChart(String title, String joint, bool smooth,
      {bool bilateral = true}) {
    final (start: start, end: end) = _window;
    final lines = <LineChartBarData>[];
    for (var i = 0; i < (bilateral ? 2 : 1); i++) {
      var points = <FlSpot>[];
      void finish() {
        if (points.isEmpty) return;
        lines.add(_line(points, _colors[i], dashed: i == 1));
        points = [];
      }

      for (final (time, value) in _timeline(joint, i, smooth)) {
        if (time < start - 0.000001 || time > end + 0.000001) continue;
        if (value is num && value.isFinite) {
          points.add(FlSpot(time.clamp(start, end), value.toDouble()));
        } else {
          finish();
        }
      }
      finish();
    }
    final axis = _angleAxis(joint, lines);
    return _card(
      title,
      bilateral ? 'Trái xanh · Phải đỏ nét đứt' : null,
      AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final position = widget.controller.positionSeconds;
          return _plot(
            lines: lines,
            start: start,
            end: end,
            xInterval:
                _hasLegAngles && _windowIndex >= 0 ? (end - start) / 5 : 2,
            yInterval: axis.interval,
            yMin: axis.min,
            yMax: axis.max,
            xUnit: '(s)',
            markers: [
              if (position >= start && position <= end)
                VerticalLine(
                    x: position,
                    color: Colors.teal,
                    strokeWidth: 1.5,
                    dashArray: [4, 4]),
            ],
          );
        },
      ),
      phases: bilateral ? _phaseBands(start, end) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text(_error!));
    if (_gait == null) return const Center(child: CircularProgressIndicator());
    final hipTitle =
        _signedHip ? 'Góc hông 2D · gập (+), duỗi (−)' : 'Góc hông';
    final hipJoint = _signedHip ? 'hipSigned' : 'hip';
    return ValueListenableBuilder<bool>(
      valueListenable: reportSmoothing,
      builder: (context, smooth, _) => ListView(
        padding: const EdgeInsets.all(8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 20,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Góc'),
                if (!widget.showSummary && _hasLegAngles && _windows.isNotEmpty)
                  DropdownButton<int>(
                    value: _windowIndex,
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _windowIndex = value);
                      if (value >= 0) widget.controller.seek(_window.start);
                    },
                    items: [
                      for (var i = 0; i < _windows.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                              'Đoạn ${i + 1} · ${_windows[i]['steps']} bước'),
                        ),
                      const DropdownMenuItem(
                          value: -1, child: Text('Toàn video')),
                    ],
                  ),
                if (widget.angles.contains(PhoneDemoAngle.hip))
                  FilterChip(
                    selected: _signedHip,
                    label: const Text('Gập/duỗi có dấu'),
                    onSelected: (value) => setState(() => _signedHip = value),
                  ),
              ],
            ),
          ),
          if (widget.angles.contains(PhoneDemoAngle.knee))
            widget.showSummary
                ? _summary('Góc gối', 'knee', smooth)
                : _timeChart('Góc gối', 'knee', smooth),
          if (widget.angles.contains(PhoneDemoAngle.hip))
            widget.showSummary
                ? _summary(hipTitle, hipJoint, smooth)
                : _timeChart(hipTitle, hipJoint, smooth),
          if (widget.angles.contains(PhoneDemoAngle.trunk))
            _timeChart('Nghiêng trước–sau', 'trunkFront', smooth,
                bilateral: false),
          if (widget.angles.contains(PhoneDemoAngle.lateralTrunk))
            _timeChart('Nghiêng trái–phải', 'trunkSide', smooth,
                bilateral: false),
        ],
      ),
    );
  }
}
