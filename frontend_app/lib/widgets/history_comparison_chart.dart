import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;

import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../theme/app_theme.dart';

class HistoryComparisonChart extends StatelessWidget {
  const HistoryComparisonChart({
    super.key,
    required this.curveA,
    required this.curveB,
    required this.title,
  });

  final GaitCycleCurve? curveA;
  final GaitCycleCurve? curveB;
  final String title;

  @visibleForTesting
  static List<FlSpot> spotsFor(GaitCycleCurve? curve) {
    if (curve == null || curve.angles.isEmpty) return const [];
    final length = curve.angles.length;
    return List<FlSpot>.generate(length, (index) {
      final value = curve.angles[index];
      if (!value.isFinite) return FlSpot.nullSpot;
      final x = length == 1 ? 0.0 : index * 100 / (length - 1);
      return FlSpot(x, value);
    }, growable: false);
  }

  static bool _hasFiniteValue(GaitCycleCurve? curve) =>
      curve?.angles.any((value) => value.isFinite) ?? false;

  @visibleForTesting
  LineChartData? buildChartData() {
    final validA = _hasFiniteValue(curveA) ? curveA : null;
    final validB = _hasFiniteValue(curveB) ? curveB : null;
    if (validA == null && validB == null) return null;

    final values = <double>[
      if (validA != null) ...validA.angles.where((value) => value.isFinite),
      if (validB != null) ...validB.angles.where((value) => value.isFinite),
    ];
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final padding = math.max(2.0, (high - low) * 0.08);
    final minY = low - padding;
    final maxY = high + padding;

    LineChartBarData makeBar(GaitCycleCurve curve, Color color,
        {bool dashed = false}) {
      final spots = spotsFor(curve);
      return LineChartBarData(
        spots: spots,
        isCurved: false,
        color: color,
        barWidth: 2.5,
        dashArray: dashed ? [7, 5] : null,
        dotData: FlDotData(
          show: true,
          checkToShowDot: (spot, bar) {
            final index = bar.spots.indexOf(spot);
            if (index < 0) return false;
            bool connected(int neighbor) {
              if (neighbor < 0 || neighbor >= bar.spots.length) return false;
              final candidate = bar.spots[neighbor];
              return candidate.x.isFinite && candidate.y.isFinite;
            }

            return !connected(index - 1) && !connected(index + 1);
          },
          getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
            radius: 3,
            color: color,
            strokeWidth: 1,
            strokeColor: AppColors.panel,
          ),
        ),
      );
    }

    return LineChartData(
      minX: 0,
      maxX: 100,
      minY: minY,
      maxY: maxY,
      clipData: const FlClipData.all(),
      gridData: FlGridData(
        show: true,
        drawVerticalLine: true,
        horizontalInterval: _axisInterval(maxY - minY),
        verticalInterval: 25,
        getDrawingHorizontalLine: (_) => FlLine(
          color: AppColors.border.withValues(alpha: 0.55),
          strokeWidth: 0.7,
        ),
        getDrawingVerticalLine: (_) => FlLine(
          color: AppColors.border.withValues(alpha: 0.4),
          strokeWidth: 0.6,
        ),
      ),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles:
            const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(
          axisNameWidget: const Text('°'),
          axisNameSize: 22,
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 44,
            interval: _axisInterval(maxY - minY),
            getTitlesWidget: (value, _) => Text(
              value.toStringAsFixed(0),
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ),
        bottomTitles: AxisTitles(
          axisNameWidget: const Text('%'),
          axisNameSize: 22,
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 30,
            interval: 25,
            getTitlesWidget: (value, _) => Text(
              '${value.toInt()}%',
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ),
      ),
      borderData:
          FlBorderData(show: true, border: Border.all(color: AppColors.border)),
      lineBarsData: [
        if (validA != null) makeBar(validA, AppColors.leftLeg, dashed: true),
        if (validB != null) makeBar(validB, AppColors.baseline),
      ],
      lineTouchData: const LineTouchData(enabled: false),
    );
  }

  static double _axisInterval(double span) {
    if (!span.isFinite || span <= 0) return 10;
    final rough = span / 4;
    final magnitude =
        math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    for (final factor in [1.0, 2.0, 5.0, 10.0]) {
      final interval = magnitude * factor;
      if (interval >= rough) return interval;
    }
    return magnitude * 10;
  }

  @override
  Widget build(BuildContext context) {
    final chartData = buildChartData();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.panel,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          const Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              _LegendItem(label: 'A', color: AppColors.leftLeg, dashed: true),
              _LegendItem(label: 'B', color: AppColors.baseline),
            ],
          ),
          if (!_hasFiniteValue(curveA) || !_hasFiniteValue(curveB)) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (!_hasFiniteValue(curveA))
                  const Text('A: Chưa có dữ liệu',
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 13)),
                if (!_hasFiniteValue(curveB))
                  const Text('B: Chưa có dữ liệu',
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 13)),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: chartData == null
                ? const Center(
                    child: Text('Chưa có đường dữ liệu hợp lệ để hiển thị.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: AppColors.textSecondary, fontSize: 15)),
                  )
                : LineChart(chartData, duration: Duration.zero),
          ),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem(
      {required this.label, required this.color, this.dashed = false});
  final String label;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 28,
            child: dashed
                ? CustomPaint(painter: _DashedLegendPainter(color))
                : Container(height: 3, color: color),
          ),
          const SizedBox(width: 8),
          Text(label,
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      );
}

class _DashedLegendPainter extends CustomPainter {
  const _DashedLegendPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, size.height / 2),
          Offset(math.min(x + 4, size.width), size.height / 2), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLegendPainter oldDelegate) =>
      oldDelegate.color != color;
}
