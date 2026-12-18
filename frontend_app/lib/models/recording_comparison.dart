import 'dart:math' as math;
import 'recording_history.dart';
import 'gait_data.dart';

double? _number(dynamic value) =>
    value is num && value.isFinite ? value.toDouble() : null;

class AnalysisDetails {
  AnalysisDetails(this.source, this.gait, this.fsi,
      {this.scan, this.clearance = const {}});
  final RecordingSource source;
  final JsonMap gait, fsi, clearance;
  final ScanResult? scan;
  static Future<AnalysisDetails> load(
      HistoryRepository repo, RecordingSource source, Patient patient) async {
    if (source.patientId != patient.id || !source.selectable) {
      throw const FormatException('Không xác định được nguồn.');
    }
    final prefix = '/scans/${Uri.encodeComponent(source.scanId)}';
    Future<JsonMap> optional(String path) async {
      try {
        return (await repo.get('$prefix/$path')) as JsonMap;
      } catch (_) {
        return {'unavailable': true};
      }
    }

    final results = await Future.wait([
      optional('gait-analysis?window=0'),
      optional('regional-fsi'),
      optional('foot-clearance')
    ]);
    final session =
        patient.sessions.where((e) => e.id == source.sessionId).firstOrNull;
    final scan = [
      if (session?.baseline != null) session!.baseline!,
      ...?session?.scans
    ]
        .where((e) => e.id == source.scanId && e.segmentId == source.segmentId)
        .firstOrNull;
    return AnalysisDetails(source, results[0], results[1],
        scan: scan, clearance: results[2]);
  }

  String? get phase {
    final cycles = (gait['cycles'] as List?) ?? [];
    final phases = cycles.map((c) => c['phaseDefinition']).toSet();
    return phases.length == 1 && phases.first is String && phases.first != ''
        ? phases.first as String
        : null;
  }

  bool get changed =>
      (gait['analysisRevision'] != null &&
          gait['analysisRevision'] != source.revision) ||
      (gait['algorithmVersion'] != null &&
          gait['algorithmVersion'] != source.algorithm) ||
      (fsi['revision'] != null &&
          fsi['revision'] != (source.data['reviewRevision'] ?? 0));
  int count(String side, String joint) =>
      (gait['metrics']?[joint]?[side]?['cycles'] as num?)?.toInt() ?? 0;
  // Legacy video-only scans store 0 for several unmeasured scalar fields.
  // Test data availability, not numeric truthiness: a measured 0 is valid.
  bool get scanMeasured =>
      gait['unavailable'] != true &&
      !changed &&
      gait['needsReanalysis'] != true &&
      gait['analysisStatus'] != 'video_only' &&
      gait['analysisStatus'] != 'pose_only' &&
      gait['windowSize'] == 0 &&
      gait['analysisRevision'] == source.revision &&
      gait['algorithmVersion'] == source.algorithm &&
      ((gait['cycleCount'] as num?) ?? (gait['cycles'] as List?)?.length ?? 0) >
          0;
  String? cameraIssue(String side, String joint) {
    if (gait['analysisStatus'] == 'video_only') return 'Chỉ có video';
    if (gait['unavailable'] == true) return 'Không tải được góc';
    if (changed || gait['needsReanalysis'] == true) return 'Cần phân tích lại';
    if (gait['unit'] != 'degree' ||
        gait['windowSize'] != 0 ||
        count(side, joint) <= 0) {
      return 'Thiếu chu kỳ';
    }
    if (phase == null) return 'Chưa rõ quy ước pha';
    if (gait['analysisRevision'] != source.revision ||
        gait['algorithmVersion'] != source.algorithm) {
      return 'Chưa xác minh phiên bản';
    }
    final mean = gait['metrics']?[joint]?[side]?['mean'];
    if (mean is! List || mean.isEmpty || mean.any((e) => _number(e) == null)) {
      return 'Thiếu mẫu trên đường trung bình';
    }
    return null;
  }

  List<double> curve(String side, String joint) =>
      cameraIssue(side, joint) == null
          ? (gait['metrics'][joint][side]['mean'] as List)
              .map((e) => (e as num).toDouble())
              .toList()
          : [];
  (double?, String) regional(String phase, String region) {
    if (!source.hasFsr) return (null, 'Thiếu dữ liệu lót');
    if (fsi['unavailable'] == true) return (null, 'Không tải được FSI');
    final profiles = fsi['calibrationSources'];
    if (profiles is Map &&
        [
          'left',
          'right'
        ].any((s) => profiles[s] is! List || (profiles[s] as List).isEmpty)) {
      return (null, 'Thiếu hiệu chuẩn');
    }
    final ready = fsi['readiness'];
    if (ready is Map && ready.values.contains('missing_calibration')) {
      return (null, 'Thiếu hiệu chuẩn');
    }
    if (fsi['available'] != true ||
        fsi['review']?['confirmed'] != true ||
        changed ||
        fsi['revision'] != source.data['reviewRevision']) {
      return (null, 'Chưa xác nhận FSI');
    }
    if (fsi['needsSyncReview'] == true ||
        (fsi['cameraFsrSync']?['ranges'] as List?)?.isNotEmpty != true) {
      return (null, 'Chưa xác nhận đồng bộ');
    }
    final item = (fsi['summary'] as List?)
        ?.where((e) => e['phase'] == phase && e['region'] == region)
        .firstOrNull;
    final valid = (item?['valid'] as num?)?.toInt() ?? 0;
    final total = (fsi['review']?['pairs'] as List?)?.length ?? 0;
    final value = _number(item?['median']);
    if (valid < 1 || value == null) {
      final rows = (fsi['rows'] as List?) ?? [];
      final missing = rows
          .where((e) => e['phase'] == phase && e['region'] == region)
          .any((e) => ['left', 'right']
              .any((s) => e[s]?['status'] == 'missing_calibration'));
      return (null, missing ? 'Thiếu hiệu chuẩn' : 'Không có cặp hợp lệ');
    }
    return (value, '$valid hợp lệ, ${total - valid} loại');
  }
}

class ComparisonRow {
  ComparisonRow(this.label, this.a, this.b, this.unit, this.note,
      {this.blocked = false});
  final String label, unit, note;
  final double? a, b;
  final bool blocked;
  double? get delta => !blocked && a != null && b != null ? b! - a! : null;
  String display(double? n, {bool signed = false}) => n == null
      ? '—'
      : '${signed && n > 0 ? "+" : ""}${n.toStringAsFixed(unit == "m" || unit == "m/s" ? 2 : 1)}';
  List<String> get columns => [
        label,
        unit,
        display(a),
        display(b),
        display(delta, signed: true),
        unit == '%' ? 'điểm %' : unit,
        delta == null ? 'Không so' : 'Đủ dữ liệu',
        note
      ];
}

class Comparison {
  Comparison(this.a, this.b, this.side, this.joint);
  final AnalysisDetails a, b;
  final String side, joint;
  String? get restriction {
    if (a.source.patientId != b.source.patientId ||
        a.source.scanId == b.source.scanId ||
        !a.source.selectable ||
        !b.source.selectable) {
      return 'Nguồn không hợp lệ';
    }
    if (a.changed || b.changed) return 'Bản gốc đã thay đổi. Tải lại.';
    if (a.source.full != b.source.full) {
      return 'Đoạn cắt và toàn lượt: chỉ xem riêng';
    }
    if (a.source.exercise != b.source.exercise) {
      return 'Khác bài đo: chỉ xem riêng';
    }
    if (a.source.algorithm.isEmpty ||
        a.source.algorithm != b.source.algorithm) {
      return 'Khác hoặc thiếu phiên bản thuật toán';
    }
    return null;
  }

  String? get angleRestriction =>
      restriction ?? (a.phase != b.phase ? 'Khác quy ước pha' : null);
  bool get overlay =>
      angleRestriction == null &&
      a.cameraIssue(side, joint) == null &&
      b.cameraIssue(side, joint) == null;
  String get conditions => [
        if (restriction != null) restriction!,
        if (a.source.archiveId == b.source.archiveId)
          'Chung một lượt quay, không phải hai buổi khám.',
        if (a.source.exercise.isEmpty || b.source.exercise.isEmpty)
          'Chưa rõ bài đo. Kiểm tra điều kiện trước khi diễn giải.',
        'B − A không tự thể hiện tốt hay xấu.',
      ].join(' ');
  List<ComparisonRow> get rows {
    final result = <ComparisonRow>[];
    final ca = a.curve(side, joint), cb = b.curve(side, joint);
    final angleNote = [
      if (angleRestriction != null) angleRestriction!,
      for (final e in [('A', a), ('B', b)])
        '${e.$1}: ${e.$2.cameraIssue(side, joint) ?? "${e.$2.count(side, joint)} chu kỳ"}'
    ].join(' · ');
    double? peak(List<double> c) => c.isEmpty ? null : c.reduce(math.max);
    double? low(List<double> c) => c.isEmpty ? null : c.reduce(math.min);
    double? rom(List<double> c) => c.isEmpty ? null : peak(c)! - low(c)!;
    for (final metric in [
      ('Gập lớn nhất', peak),
      ('Góc nhỏ nhất', low),
      ('Biên độ góc', rom)
    ]) {
      result.add(ComparisonRow(
          metric.$1, metric.$2(ca), metric.$2(cb), '°', angleNote,
          blocked: angleRestriction != null));
    }
    for (final m in <(String, String, double? Function(AnalysisDetails))>[
      ('Nhịp bước', 'bước/phút', (d) => _number(d.scan?.cadence)),
      ('Sải chân ước tính', 'm', (d) => _number(d.scan?.strideLength)),
      (
        'Tốc độ ước tính',
        'm/s',
        (d) => _number(d.scan?.estimatedWalkingSpeedMps)
      ),
      (
        'Độ dao động xương chậu',
        '°',
        (d) {
          final c = d.scan?.pelvicTilt?.angles;
          return c == null || c.any((e) => !e.isFinite) ? null : rom(c);
        }
      ),
      ('Nhấc chân ước tính', 'cm', (d) => _number(d.clearance[side])),
    ]) {
      final x = a.scanMeasured ? m.$3(a) : null;
      final y = b.scanMeasured ? m.$3(b) : null;
      result.add(ComparisonRow(
          m.$1,
          x,
          y,
          m.$2,
          restriction ??
              (x == null || y == null ? 'Thiếu dữ liệu lượt đo' : ''),
          blocked: restriction != null));
    }
    for (final entry in [
      ('loading', 'heel', 'Gót · nhận tải'),
      ('single', 'heel', 'Gót · trụ một chân'),
      ('single', 'forefoot', 'Trước bàn · trụ một chân'),
      ('preswing', 'forefoot', 'Trước bàn · tiền vung')
    ]) {
      final x = a.regional(entry.$1, entry.$2),
          y = b.regional(entry.$1, entry.$2);
      result.add(ComparisonRow('FSI ${entry.$3}', x.$1, y.$1, '%',
          restriction ?? 'A: ${x.$2} · B: ${y.$2}',
          blocked: restriction != null));
    }
    return result;
  }
}
