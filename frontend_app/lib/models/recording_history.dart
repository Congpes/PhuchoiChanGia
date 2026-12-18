import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef JsonMap = Map<String, dynamic>;

String historyFold(String value) {
  var text =
      value.trim().toLowerCase().replaceAll(RegExp(r'[\u0300-\u036f]'), '');
  for (final entry in const {
    'a': 'àáạảãâầấậẩẫăằắặẳẵ',
    'e': 'èéẹẻẽêềếệểễ',
    'i': 'ìíịỉĩ',
    'o': 'òóọỏõôồốộổỗơờớợởỡ',
    'u': 'ùúụủũưừứựửữ',
    'y': 'ỳýỵỷỹ',
    'd': 'đ'
  }.entries) {
    text = text.replaceAll(RegExp('[${entry.value}]'), entry.key);
  }
  return text;
}

class RecordingSource {
  RecordingSource(this.patientId, this.data, {required this.linked});
  final String patientId;
  final JsonMap data;
  final bool linked;
  final List<RecordingSource> children = [];
  String get sessionId => data['sessionId']?.toString() ?? '';
  String get archiveId => data['archiveId']?.toString() ?? '';
  String get scanId => data['scanId']?.toString() ?? '';
  String get segmentId => data['segmentId']?.toString() ?? '';
  String get exercise => data['exercise']?.toString().trim() ?? '';
  String get label => data['label']?.toString().trim() ?? '';
  String get frontal => data['frontalVideoUrl']?.toString() ?? '';
  String get sagittal => data['sagittalVideoUrl']?.toString() ?? '';
  String get algorithm => data['algorithmVersion']?.toString() ?? '';
  String get side => data['prostheticSide']?.toString() ?? '';
  int get revision => (data['analysisRevision'] as num?)?.toInt() ?? 0;
  double get start => (data['startOffsetSec'] as num?)?.toDouble() ?? 0;
  double get end =>
      ((data['endOffsetSec'] ?? data['durationSec']) as num?)?.toDouble() ?? 0;
  bool get reference => data['isReference'] == true;
  bool get full => data['scanType'] == 'full_recording' || scanId.isEmpty;
  bool get selectable =>
      linked &&
      !reference &&
      scanId.isNotEmpty &&
      segmentId.isNotEmpty &&
      revision > 0 &&
      end > start;
  bool get hasFsr => data['available']?['fsr'] == true;
  bool hasView(String name) => data['available']?[name] == true;
  DateTime? get time => DateTime.tryParse(
          (data['startedAt'] ?? data['createdAt'] ?? '').toString())
      ?.toLocal();
  String get date => time?.toString().split('.').first ?? 'Chưa rõ ngày';
  int? tieIndex;
  String get displayDate => tieIndex == null ? date : '$date · Lượt $tieIndex';
  String get interval =>
      '${start.toStringAsFixed(2)}–${end.toStringAsFixed(2)} s';
  String get description => '$displayDate · ${full ? "Toàn lượt" : interval}';
  JsonMap get identity => {
        'patientId': patientId,
        'sessionId': sessionId,
        'archiveId': archiveId,
        'segmentId': segmentId,
        'scanId': scanId,
        'analysisRevision': revision,
        'algorithmVersion': algorithm,
        'reviewRevision': data['reviewRevision'] ?? 0,
        'start': start,
        'end': end
      };
  bool belongsTo(RecordingSource row) {
    if (sessionId != row.sessionId ||
        archiveId.isEmpty ||
        archiveId != row.archiveId ||
        start < 0 ||
        end <= start ||
        end > row.end + .001 ||
        row.reference != reference) {
      return false;
    }
    for (final name in ['frontal', 'sagittal']) {
      final uri = Uri.tryParse(data['${name}VideoUrl']?.toString() ?? '');
      final path = uri?.path;
      if (row.hasView(name)) {
        if (uri == null ||
            uri.hasAuthority ||
            uri.hasScheme ||
            !path!.startsWith('/session-video/$sessionId/')) {
          return false;
        }
        for (final stamp in [('start', start), ('end', end)]) {
          final source = double.tryParse(uri.queryParameters[stamp.$1] ?? '');
          if (source == null ||
              !source.isFinite ||
              (source - stamp.$2).abs() > 0.000001) {
            return false;
          }
        }
      }
      if (row.hasView(name) &&
          (path == null ||
              path.isEmpty ||
              path !=
                  row.data['${name}VideoUrl']?.toString().split('?').first)) {
        return false;
      }
    }
    return true;
  }
}

class HistoryData {
  HistoryData(this.patientId, this.rows, this.orphans);
  final String patientId;
  final List<RecordingSource> rows, orphans;
  Iterable<RecordingSource> get sources =>
      rows.expand((e) => [e, ...e.children]);

  /// Only an exact archive can own the raw recording or its automatic analysis.
  RecordingSource? primary(String session, String archive) {
    final row = rows
        .where((r) => r.sessionId == session && r.archiveId == archive)
        .firstOrNull;
    if (row == null) return null;
    final full = row.children.where((e) => e.full && e.scanId.isNotEmpty);
    return full.length == 1 ? full.single : row;
  }

  RecordingSource? resolve(JsonMap identity) =>
      sources.where((e) => mapEquals(e.identity, identity)).firstOrNull;
  static HistoryData join(
      String patient, List<JsonMap> recordings, List<JsonMap> clips) {
    bool own(JsonMap item) =>
        item['patientId'] == null || item['patientId'] == patient;
    final rows = [
      for (final item in recordings.where(own))
        RecordingSource(patient, item, linked: true)
    ]..sort((a, b) => b.date.compareTo(a.date));
    // Equal local times are possible. Display-only ordinal, never used for linking.
    final ties = <String, List<RecordingSource>>{};
    for (final row in rows) {
      ties.putIfAbsent(row.date, () => []).add(row);
    }
    for (final group in ties.values.where((g) => g.length > 1)) {
      group.sort((a, b) => a.archiveId.compareTo(b.archiveId));
      for (var i = 0; i < group.length; i++) {
        group[i].tieIndex = i + 1;
      }
    }
    final lookup = {
      for (final row in rows) (row.sessionId, row.archiveId): row
    };
    final orphans = <RecordingSource>[];
    for (final item in clips.where(own)) {
      final raw = RecordingSource(patient, item, linked: false);
      final owner = lookup[(raw.sessionId, raw.archiveId)];
      if (owner == null || !raw.belongsTo(owner)) {
        orphans.add(raw);
        continue;
      }
      owner.children.add(
          RecordingSource(patient, {...owner.data, ...item}, linked: true)
            ..tieIndex = owner.tieIndex);
    }
    return HistoryData(patient, rows, orphans);
  }
}

class HistoryPair {
  RecordingSource? a, b;
  bool select(RecordingSource source, {bool? replaceA}) {
    if (!source.selectable ||
        [a, b].any((e) =>
            e != null &&
            (source.patientId != e.patientId || source.scanId == e.scanId))) {
      return false;
    }
    if (replaceA == null && a != null && b != null) return false;
    if (replaceA ?? (a == null)) {
      a = source;
    } else {
      b = source;
    }
    return true;
  }

  void clear() {
    a = null;
    b = null;
  }

  void swap() {
    final old = a;
    a = b;
    b = old;
  }
}

class HistoryRepository {
  const HistoryRepository();
  Future<dynamic> get(String path) async {
    final response = await http
        .get(Uri.parse('http://127.0.0.1:8000$path'))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw const FormatException('Không tải được dữ liệu nguồn.');
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<HistoryData> load(String patient, Iterable<String> sessionIds) async {
    final rows =
        (await get('/patients/${Uri.encodeComponent(patient)}/recordings')
                as List)
            .whereType<JsonMap>()
            .toList();
    final ids = {...sessionIds, ...rows.map((e) => e['sessionId'].toString())};
    final clips = <JsonMap>[];
    // Bound concurrency for long patient histories. Never fetch analysis here.
    final ordered = ids.toList();
    for (var i = 0; i < ordered.length; i += 4) {
      final pages = await Future.wait(ordered.skip(i).take(4).map((id) async {
        final page =
            await get('/sessions/${Uri.encodeComponent(id)}/analysis-clips')
                as List;
        return page
            .whereType<JsonMap>()
            .where((e) => e['sessionId'] == null || e['sessionId'] == id)
            .map((e) => <String, dynamic>{...e, 'sessionId': id});
      }));
      clips.addAll(pages.expand((e) => e));
    }
    return HistoryData.join(patient, rows, clips);
  }
}
