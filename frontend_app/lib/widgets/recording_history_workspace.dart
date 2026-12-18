import 'dart:convert';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localized_text.dart';
import '../models/recording_comparison.dart';
import '../models/recording_history.dart';
import '../models/gait_data.dart';
import '../providers/session_provider.dart';
import 'recording_report.dart';
import 'recording_trend.dart';

class RecordingHistoryWorkspace extends StatefulWidget {
  const RecordingHistoryWorkspace(
      {super.key, this.repository = const HistoryRepository()});
  final HistoryRepository repository;
  @override
  State<RecordingHistoryWorkspace> createState() =>
      _RecordingHistoryWorkspaceState();
}

class _RecordingHistoryWorkspaceState extends State<RecordingHistoryWorkspace>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final pair = HistoryPair();
  final expanded = <String>{};
  final search = TextEditingController();
  final scroll = ScrollController();
  int generation = 0;
  bool loading = false, active = false, trend = false;
  String? owner, error, quality, exercise;
  DateTime? day;
  HistoryData? data;
  List<AnalysisDetails>? report;
  String get key => 'ai-progait.pair.1.$owner';
  @override
  void dispose() {
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  SessionProvider get provider => context.read<SessionProvider>();
  bool valid(int token) =>
      mounted && token == generation && provider.activePatient?.id == owner;
  void info(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<HistoryData> fresh(Patient patient) async {
    final data = await widget.repository
        .load(patient.id, patient.sessions.map((e) => e.id));
    final known = <RecordingSource>[...data.sources, ...data.orphans]
        .map((r) => (r.sessionId, r.scanId))
        .toSet();
    for (final session in patient.sessions) {
      for (final scan in [
        if (session.baseline != null) session.baseline!,
        ...session.scans
      ]) {
        if (!known.add((session.id, scan.id))) continue;
        data.orphans.add(RecordingSource(
            patient.id,
            {
              'sessionId': session.id,
              'scanId': scan.id,
              'segmentId': scan.segmentId,
              'label': scan == session.baseline ? 'Đo nền' : scan.label,
              'createdAt':
                  (scan.recordedAt ?? session.createdAt).toIso8601String(),
              'isReference': session.isReference,
            },
            linked: false));
      }
    }
    return data;
  }

  Future<void> reload() async {
    final patient = provider.activePatient;
    if (patient == null) return;
    final token = ++generation;
    setState(() {
      loading = true;
      error = null;
      report = null;
    });
    try {
      final next = await fresh(patient);
      if (!valid(token)) return;
      final oldA = pair.a, oldB = pair.b;
      pair.a = oldA == null ? null : next.resolve(oldA.identity);
      pair.b = oldB == null ? null : next.resolve(oldB.identity);
      if ((oldA != null && pair.a == null) ||
          (oldB != null && pair.b == null)) {
        error = 'Nguồn đã bị xóa hoặc thay đổi. Chọn lại mốc.';
      }
      final anchor = provider.historyAnchor;
      if (anchor != null && anchor['patientId'] == owner) {
        provider.historyAnchor = null;
        final target = next.sources
            .where((e) =>
                e.scanId == anchor['scanId'] &&
                e.sessionId == anchor['sessionId'] &&
                e.revision == anchor['analysisRevision'] &&
                e.selectable)
            .firstOrNull;
        if (target == null) {
          error = 'Mốc A không còn hợp lệ. Hãy tải lại nguồn.';
        } else {
          if (pair.b?.scanId == target.scanId) pair.b = null;
          pair.a = target;
          expanded.add(target.archiveId);
        }
      }
      data = next;
    } catch (_) {
      if (valid(token)) {
        data = null;
        error = 'Không tải được lịch sử. Kiểm tra backend rồi thử lại.';
      }
    } finally {
      if (valid(token)) setState(() => loading = false);
    }
  }

  Future<bool> revalidate() async {
    final a = pair.a, b = pair.b, patient = provider.activePatient;
    if (a == null || b == null || patient == null) return false;
    final tok = generation;
    try {
      final current = await fresh(patient);
      if (!valid(tok) || pair.a != a || pair.b != b) return false;
      if (current.resolve(a.identity) != null &&
          current.resolve(b.identity) != null) {
        return true;
      }
    } catch (_) {
      if (valid(tok)) info('Không xác minh được nguồn. Kiểm tra kết nối.');
      return false;
    }
    if (valid(tok)) {
      await reload();
    }
    return false;
  }

  Future<void> compare() async {
    final a = pair.a, b = pair.b, patient = provider.activePatient;
    if (a == null || b == null || patient == null || loading) return;
    final token = ++generation;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final details = await Future.wait([
        for (final source in [a, b])
          AnalysisDetails.load(widget.repository, source, patient)
      ]);
      if (!valid(token) || !await revalidate() || !valid(token)) return;
      if (details.any((e) => e.changed)) {
        error = 'Kết quả đã thay đổi. Tải lại trước khi so.';
        return;
      }
      report = details;
    } catch (_) {
      if (valid(token)) error = 'Không thể kiểm tra cặp. Thử tải lại.';
    } finally {
      if (valid(token)) setState(() => loading = false);
    }
  }

  Future<void> savePair() async {
    if (!await revalidate() || !mounted) return;
    final token = generation, name = key;
    final json = jsonEncode([pair.a!.identity, pair.b!.identity]);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!valid(token)) return;
      final ok = await prefs.setString(name, json);
      if (valid(token)) {
        info(ok ? 'Đã lưu cặp trên trình duyệt này.' : 'Không lưu được cặp.');
      }
    } catch (_) {
      if (valid(token)) info('Trình duyệt không cho phép lưu cặp.');
    }
  }

  Future<void> restorePair() async {
    final patient = provider.activePatient;
    if (patient == null) return;
    final token = ++generation, name = key;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(name);
      if (!valid(token)) return;
      if (raw == null) {
        info('Chưa có cặp đã lưu trên trình duyệt này.');
        return;
      }
      final ids = jsonDecode(raw) as List;
      final next = await fresh(patient);
      if (!valid(token)) return;
      final a = next.resolve(ids[0]), b = next.resolve(ids[1]);
      if (a == null ||
          b == null ||
          !a.selectable ||
          !b.selectable ||
          a.scanId == b.scanId) {
        info('Lượt gốc đã bị xóa hoặc phân tích lại. Hãy chọn cặp mới.');
        return;
      }
      setState(() {
        data = next;
        pair.a = a;
        pair.b = b;
        trend = false;
        error = null;
      });
    } catch (_) {
      if (valid(token)) info('Không thể mở cặp đã lưu.');
    }
  }

  Future<void> select(RecordingSource source) async {
    if (loading) return;
    if (source == pair.a || source == pair.b) {
      setState(() {
        if (source == pair.a) {
          pair.a = null;
        } else {
          pair.b = null;
        }
      });
      return;
    }
    bool? replace;
    if (pair.a != null && pair.b != null) {
      final tok = generation;
      replace = await showDialog<bool>(
          context: context,
          builder: (c) =>
              AlertDialog(title: const Text('Thay mốc nào?'), actions: [
                for (final letter in ['A', 'B'])
                  TextButton(
                      onPressed: () => Navigator.pop(c, letter == 'A'),
                      child: Text('Thay $letter'))
              ]));
      if (!valid(tok) || replace == null) return;
    }
    setState(() {
      pair.select(source, replaceA: replace);
    });
  }

  void open(RecordingSource source) {
    if (!provider.openRecording(source)) {
      info('Không mở được lượt. Kiểm tra phiên gốc và trạng thái ghi.');
    }
  }

  bool matches(RecordingSource row) {
    final text = historyFold(
        '${row.date} ${row.exercise} ${row.label} ${row.children.map((e) => e.label).join(' ')}');
    if (!text.contains(historyFold(search.text))) return false;
    if (day != null &&
        (row.time == null || !DateUtils.isSameDay(day, row.time))) {
      return false;
    }
    if (exercise != null && row.exercise != exercise) return false;
    return switch (quality) {
      'Có FSR' => row.hasFsr,
      'Thiếu FSR' => !row.hasFsr,
      'Chưa phân tích' => row.children.isEmpty,
      'Có kết quả' => row.children.any((e) => e.selectable),
      _ => true
    };
  }

  Widget sourceTile(RecordingSource row, {bool child = false}) {
    final full = row.children.where((e) => e.full);
    final target = full.length == 1 ? full.single : row;
    final cuts = row.children.where((e) => e != target).toList();
    final slot = target == pair.a
        ? 'A'
        : target == pair.b
            ? 'B'
            : null;
    final cameras =
        ['frontal', 'sagittal'].where((key) => row.hasView(key)).length;
    final opened = expanded.contains(row.archiveId);
    final status = row.reference
        ? 'Nguồn mẫu'
        : row.children.isEmpty && row.scanId.isEmpty
            ? 'Chưa phân tích'
            : row.hasFsr
                ? '$cameras cam + FSR'
                : '$cameras cam · Thiếu FSR';
    return Column(children: [
      Container(
          color: slot == 'A'
              ? const Color(0xffeff6ff)
              : slot == 'B'
                  ? const Color(0xfffff7ef)
                  : child
                      ? const Color(0xfff7fafc)
                      : Colors.white,
          padding: EdgeInsets.fromLTRB(child ? 26 : 8, 8, 8, 8),
          child: Row(children: [
            if (child) const Icon(Icons.subdirectory_arrow_right, size: 16),
            SizedBox(
                width: 44,
                child: IconButton(
                    key: ValueKey(
                        'choose-${target.scanId.isEmpty ? row.archiveId : target.scanId}'),
                    tooltip: slot != null
                        ? 'Bỏ $slot'
                        : target.selectable
                            ? 'Chọn mốc'
                            : 'Không có kết quả để so',
                    onPressed: !loading && target.selectable
                        ? () => select(target)
                        : null,
                    icon: slot != null
                        ? CircleAvatar(
                            radius: 14,
                            backgroundColor: slot == 'A'
                                ? const Color(0xff2459ce)
                                : const Color(0xffb9500b),
                            child: Text(slot,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold)))
                        : Icon(target.selectable
                            ? Icons.add_box_outlined
                            : Icons.remove))),
            const SizedBox(width: 8),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(
                      child
                          ? '${row.interval} · ${row.label}'
                          : row.displayDate,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Wrap(
                      spacing: 14,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!child) Text('${row.end.toStringAsFixed(1)} s'),
                        Text(row.exercise.isEmpty
                            ? 'Chưa rõ bài đo'
                            : row.exercise),
                        if (target.data['scanType'] == 'baseline')
                          const Text('Đo nền'),
                        Text(status,
                            style: TextStyle(
                                color: row.hasFsr
                                    ? const Color(0xff137064)
                                    : const Color(0xff74522f))),
                        Text('${target.data['cycleCount'] ?? '—'} chu kỳ'),
                        if (cuts.isNotEmpty)
                          TextButton.icon(
                              onPressed: () => setState(() {
                                    if (opened) {
                                      expanded.remove(row.archiveId);
                                    } else {
                                      expanded.add(row.archiveId);
                                    }
                                  }),
                              icon: Icon(opened
                                  ? Icons.expand_less
                                  : Icons.expand_more),
                              label: Text('${cuts.length} đoạn')),
                      ])
                ])),
            TextButton(
                onPressed: cameras == 0 ||
                        row.end <= row.start ||
                        row.data['status'] != 'complete'
                    ? null
                    : () => open(target),
                child: const Text('Xem')),
          ])),
      const Divider(height: 1),
      if (opened)
        for (final item in cuts) sourceTile(item, child: true)
    ]);
  }

  Widget bar(bool narrow) {
    Widget slot(String letter, RecordingSource? s) => Expanded(
            child: Row(children: [
          Expanded(
              child: TextButton(
                  onPressed: s == null ? null : () => open(s),
                  child: Text('$letter · ${s?.description ?? "Chưa chọn"}',
                      maxLines: 2, overflow: TextOverflow.ellipsis))),
          if (s != null)
            IconButton(
                tooltip: 'Bỏ mốc $letter',
                onPressed: loading ? null : () => select(s),
                icon: const Icon(Icons.close, size: 16))
        ]));
    final slots = Row(children: [
      slot('A', pair.a),
      IconButton(
          tooltip: 'Đảo A/B',
          onPressed: loading ? null : () => setState(pair.swap),
          icon: const Icon(Icons.swap_horiz)),
      slot('B', pair.b)
    ]);
    final action = FilledButton.icon(
        onPressed:
            !loading && pair.a != null && pair.b != null ? compare : null,
        icon: const Icon(Icons.compare_arrows),
        label: const Text('So sánh'));
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(6),
            child: narrow
                ? Column(
                    mainAxisSize: MainAxisSize.min, children: [slots, action])
                : Row(children: [Expanded(child: slots), action])));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = context.watch<SessionProvider>(),
        patient = state.activePatient;
    final shown = state.activeTabIndex == 4;
    if (owner != patient?.id) {
      ++generation;
      owner = patient?.id;
      data = null;
      loading = false;
      active = false;
      report = null;
      error = null;
      expanded.clear();
      pair.clear();
      trend = false;
      day = null;
      quality = null;
      exercise = null;
      search.clear();
    }
    if (patient == null) {
      return const Center(child: Text('Chọn người bệnh để xem lịch sử.'));
    }
    if (shown && !active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && provider.activePatient?.id == patient.id) reload();
      });
    }
    active = shown;
    final rows = data?.rows.where(matches).toList() ?? [];
    final choices =
        data?.rows.map((e) => e.exercise).where((e) => e.isNotEmpty).toSet() ??
            {};
    if (report != null) {
      return RecordingReport(
          a: report!.first,
          b: report!.last,
          onBack: () => setState(() => report = null),
          onSwap: () => setState(() {
                pair.swap();
                report = report!.reversed.toList();
              }),
          open: open,
          check: revalidate,
          save: savePair);
    }
    return LayoutBuilder(builder: (context, size) {
      final narrow = size.maxWidth < 680;
      return Padding(
          padding: EdgeInsets.all(narrow ? 8 : 20),
          child: Column(children: [
            if (loading) const LinearProgressIndicator(),
            Expanded(
                child: ListView(controller: scroll, children: [
              Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    const Text('Lịch sử đo',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 25)),
                    IconButton(
                        tooltip: 'Tải lại',
                        onPressed: loading ? null : reload,
                        icon: const Icon(Icons.refresh)),
                    TextButton.icon(
                        onPressed: loading ? null : restorePair,
                        icon: const Icon(Icons.bookmark_outline),
                        label: const Text('Mở cặp đã lưu')),
                    FilledButton.icon(
                        onPressed: () => state.setTabIndex(1),
                        icon: const Icon(Icons.add),
                        label: const Text('Ghi đo mới')),
                  ]),
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.deepOrange)),
              Wrap(spacing: 12, children: [
                for (final item in [false, true])
                  ChoiceChip(
                      label: Text(item ? 'Xu hướng' : 'Lượt ghi'),
                      selected: trend == item,
                      onSelected: (_) => setState(() => trend = item))
              ]),
              if (trend && data != null)
                RecordingTrend(
                    data: data!,
                    patient: patient,
                    repo: widget.repository,
                    open: open)
              else
                Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child: Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text('Lượt ghi · ${rows.length}',
                                        style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600)),
                                    SizedBox(
                                        width: 225,
                                        child: TextField(
                                            key: const ValueKey(
                                                'history-search'),
                                            controller: search,
                                            onChanged: (_) => setState(() {}),
                                            decoration: const InputDecoration(
                                                isDense: true,
                                                hintText:
                                                    'Tìm ngày, bài đo, đoạn',
                                                prefixIcon:
                                                    Icon(Icons.search)))),
                                    TextButton.icon(
                                        onPressed: () async {
                                          final selected = await showDatePicker(
                                              context: context,
                                              initialDate:
                                                  day ?? DateTime.now(),
                                              firstDate: DateTime(1970),
                                              lastDate: DateTime.now());
                                          if (mounted && selected != null) {
                                            setState(() => day = selected);
                                          }
                                        },
                                        icon: const Icon(
                                            Icons.calendar_month_outlined),
                                        label: Text(
                                            day?.toString().split(' ').first ??
                                                'Ngày')),
                                    DropdownButton<String>(
                                        hint: const Text('Chất lượng'),
                                        value: quality,
                                        items: [
                                          for (final e in [
                                            'Có FSR',
                                            'Thiếu FSR',
                                            'Chưa phân tích',
                                            'Có kết quả'
                                          ])
                                            DropdownMenuItem(
                                                value: e, child: Text(e))
                                        ],
                                        onChanged: (v) =>
                                            setState(() => quality = v)),
                                    if (choices.isNotEmpty)
                                      SizedBox(
                                          width: 152,
                                          child: DropdownButton<String>(
                                              isExpanded: true,
                                              hint: const Text('Bài đo'),
                                              value: choices.contains(exercise)
                                                  ? exercise
                                                  : null,
                                              items: [
                                                for (final e in choices)
                                                  DropdownMenuItem(
                                                      value: e, child: Text(e))
                                              ],
                                              onChanged: (v) => setState(
                                                  () => exercise = v))),
                                    IconButton(
                                        tooltip: 'Xóa bộ lọc',
                                        icon: const Icon(
                                            Icons.filter_alt_off_outlined),
                                        onPressed: () => setState(() {
                                              day = null;
                                              exercise = null;
                                              quality = null;
                                              search.clear();
                                            })),
                                  ])),
                          const Divider(height: 1),
                          for (final row in rows) sourceTile(row),
                          if (!loading && rows.isEmpty)
                            const Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                    'Không có lượt phù hợp. Xóa bộ lọc hoặc vào Chuẩn bị để ghi.')),
                          if (data?.orphans.isNotEmpty == true)
                            ExpansionTile(
                                title: const Text('Chưa xác định lượt gốc'),
                                children: [
                                  for (final item in data!.orphans)
                                    ListTile(
                                        title: Text(
                                            '${item.label} · ${item.interval}'),
                                        subtitle: const Text(
                                            'Thiếu liên kết nguồn, không tự ghép.'))
                                ]),
                          const Padding(
                              padding: EdgeInsets.all(14),
                              child: Text(
                                  'Chọn hai kết quả bằng dấu +. A là mốc đối chiếu, B là lần cần xem.')),
                        ])),
            ])),
            if (!trend) bar(narrow),
          ]));
    });
  }
}
