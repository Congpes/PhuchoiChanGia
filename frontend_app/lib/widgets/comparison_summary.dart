import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../theme/app_theme.dart';

/// Neutral A/B values and their signed delta for one recorded measurement.
class ComparisonSummary extends StatelessWidget {
  const ComparisonSummary({
    super.key,
    required this.metric,
    required this.before,
    required this.after,
    required this.unit,
    this.precision = 1,
  });

  final String metric;
  final double? before;
  final double? after;
  final String unit;
  final int precision;

  static double? _finite(double? value) =>
      value != null && value.isFinite ? value : null;

  static String _format(double? value, String unit,
      {required int precision, bool signed = false}) {
    if (value == null || !value.isFinite) return '—';
    final sign = signed && value > 0 ? '+' : '';
    final separator = unit == '°' ? '' : ' ';
    return '$sign${value.toStringAsFixed(precision)}$separator$unit';
  }

  @override
  Widget build(BuildContext context) {
    final a = _finite(before);
    final b = _finite(after);
    final difference = a == null || b == null ? null : _finite(b - a);
    final items = <(String, String)>[
      ('A', _format(a, unit, precision: precision)),
      ('B', _format(b, unit, precision: precision)),
      ('B − A', _format(difference, unit, precision: precision, signed: true)),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.panel,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(metric,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 12,
            children: [
              for (final item in items)
                SizedBox(
                  width: 88,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.$1,
                          style: const TextStyle(
                              color: AppColors.textSecondary, fontSize: 13)),
                      const SizedBox(height: 4),
                      Text(item.$2,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600),
                          softWrap: true),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Returns a clinical aggregate only when every recorded sample is usable.
double? finiteCurveRange(GaitCycleCurve? curve) {
  final values = curve?.angles;
  if (values == null ||
      values.isEmpty ||
      values.any((value) => !value.isFinite)) {
    return null;
  }
  final low = values.reduce(math.min);
  final high = values.reduce(math.max);
  final range = high - low;
  return range.isFinite ? range : null;
}

double? finiteCurveMaximum(GaitCycleCurve? curve) {
  final values = curve?.angles;
  if (values == null ||
      values.isEmpty ||
      values.any((value) => !value.isFinite)) {
    return null;
  }
  return values.reduce(math.max);
}

double? finiteCurveMinimum(GaitCycleCurve? curve) {
  final values = curve?.angles;
  if (values == null ||
      values.isEmpty ||
      values.any((value) => !value.isFinite)) {
    return null;
  }
  return values.reduce(math.min);
}

double? finiteNumber(double? value) =>
    value != null && value.isFinite ? value : null;
