import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:http/http.dart' as http;

import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import 'comparison_summary.dart';

class HistoryClearanceCard extends StatefulWidget {
  const HistoryClearanceCard({
    super.key,
    required this.scanA,
    required this.scanB,
  });

  final ScanResult? scanA;
  final ScanResult? scanB;

  @override
  State<HistoryClearanceCard> createState() => _HistoryClearanceCardState();
}

class _HistoryClearanceCardState extends State<HistoryClearanceCard> {
  late Future<List<Map<String, double?>>> _values;

  @override
  void initState() {
    super.initState();
    _values = _loadPair();
  }

  @override
  void didUpdateWidget(HistoryClearanceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scanA != oldWidget.scanA || widget.scanB != oldWidget.scanB) {
      _values = _loadPair();
    }
  }

  Future<List<Map<String, double?>>> _loadPair() => Future.wait([
        _peaks(widget.scanA),
        _peaks(widget.scanB),
      ]);

  Future<Map<String, double?>> _peaks(ScanResult? scan) async {
    if (scan == null) return {};
    final uri = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: 8000,
        pathSegments: ['scans', scan.id, 'foot-clearance']);
    final response = await http.get(uri).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final data = jsonDecode(response.body);
    return {
      for (final side in LegSide.values)
        side.name: data is Map && data[side.name] is num
            ? finiteNumber((data[side.name] as num).toDouble())
            : null,
    };
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<Map<String, double?>>>(
        future: _values,
        builder: (context, snapshot) {
          final ready = snapshot.connectionState == ConnectionState.done;
          if (ready && snapshot.hasError) {
            return Column(children: [
              const Text('Không tải được độ cao nhấc chân'),
              TextButton(
                  onPressed: () => setState(() {
                        _values = _loadPair();
                      }),
                  child: const Text('Thử tải lại')),
            ]);
          }
          final values = ready ? snapshot.data : null;
          return Column(children: [
            for (final side in LegSide.values) ...[
              if (side == LegSide.right) const SizedBox(height: 8),
              ComparisonSummary(
                metric: side == LegSide.left
                    ? 'Độ cao nhấc chân trái · đỉnh trung bình ước tính'
                    : 'Độ cao nhấc chân phải · đỉnh trung bình ước tính',
                before: values?.first[side.name],
                after: values?.last[side.name],
                unit: 'cm',
                precision: 1,
              ),
            ],
          ]);
        },
      );
}
