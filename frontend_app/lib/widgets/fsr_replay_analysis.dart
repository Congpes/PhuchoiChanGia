import 'dart:convert';
import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;

import '../demo/phone_reference.dart';
import '../l10n/localized_text.dart';
import 'package:http/http.dart' as http;

import '../theme/app_theme.dart';
import '../models/replay_cycle_window.dart';
import 'foot_pressure_map.dart';
import 'chart_labels.dart';

class FsrReplayAnalysis extends StatefulWidget {
  const FsrReplayAnalysis({
    super.key,
    required this.scanId,
    required this.position,
    this.presentationProfile = false,
    this.synchronizedToVideo = false,
    this.referenceVideoDuration,
    this.onDiagnosticsChanged,
  });

  final String scanId;
  final double position;
  final bool presentationProfile;
  final bool synchronizedToVideo;
  final double? referenceVideoDuration;
  final ValueChanged<String?>? onDiagnosticsChanged;

  @override
  State<FsrReplayAnalysis> createState() => _FsrReplayAnalysisState();
}

class _FsrReplayAnalysisState extends State<FsrReplayAnalysis> {
  List<_ReplayFrame> _frames = const [];
  final Map<String, List<RecordedCycleSpan>> _cycleSpans = {};
  double _sampleRateHz = 15;
  int _requestGeneration = 0;
  String _unit = 'N_estimated';
  bool _loading = false;
  String? _error;
  bool get _videoSynced =>
      !widget.presentationProfile && widget.synchronizedToVideo;
  bool get _loopToVideo => widget.referenceVideoDuration != null;
  bool get _followsPlayback => _videoSynced || _loopToVideo;

  double _loopStart = 0;
  double _loopDuration = 0;

  double get _samplePosition => _loopToVideo && _loopDuration > 0
      ? _loopStart + widget.position % _loopDuration
      : widget.position;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FsrReplayAnalysis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scanId != widget.scanId ||
        oldWidget.presentationProfile != widget.presentationProfile) {
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_requestGeneration;
    final requestScanId = widget.scanId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await http.get(
        Uri.parse(
            'http://127.0.0.1:8000/scans/$requestScanId/fsr-analysis?window=0&demo60=${widget.presentationProfile}'),
      );
      if (response.statusCode != 200) {
        throw Exception('Backend trả mã ${response.statusCode}');
      }
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) {
        throw Exception('Dữ liệu FSR không đúng định dạng');
      }
      var sourceFrames = (data['replayFrames'] as List?)
              ?.whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList() ??
          const <Map<String, dynamic>>[];
      if (widget.referenceVideoDuration case final duration?) {
        sourceFrames =
            phoneReferenceFsrFrames(sourceFrames, data['pairs'], duration);
      }
      final frames = sourceFrames
          .map(_ReplayFrame.fromJson)
          .whereType<_ReplayFrame>()
          .toList();
      final spans = widget.presentationProfile
          ? illustrativeSpansFromPairStarts(data['pairs'])
          : spansFromContactLandings(data['contactEvents']);
      if (mounted &&
          request == _requestGeneration &&
          requestScanId == widget.scanId) {
        setState(() {
          _frames = frames;
          if (frames.isNotEmpty) {
            final times = frames.map((frame) => frame.time);
            _loopStart = times.reduce(min);
            _loopDuration = times.reduce(max) - _loopStart;
          }
          _cycleSpans
            ..clear()
            ..addAll(spans);
          _sampleRateHz =
              (data['replaySampleRateHz'] as num?)?.toDouble() ?? 15;
          _unit = data['unit']?.toString() ?? 'N_estimated';
        });
        widget.onDiagnosticsChanged?.call(_diagnosticFor(frames, spans));
      }
    } catch (error) {
      if (mounted &&
          request == _requestGeneration &&
          requestScanId == widget.scanId) {
        setState(() => _error = error.toString());
        widget.onDiagnosticsChanged?.call('FSR: không tải được mẫu phát lại.');
      }
    } finally {
      if (mounted &&
          request == _requestGeneration &&
          requestScanId == widget.scanId) {
        setState(() => _loading = false);
      }
    }
  }

  String _diagnosticFor(
    List<_ReplayFrame> frames,
    Map<String, List<RecordedCycleSpan>> spans,
  ) {
    if (frames.isEmpty) return 'FSR: không có mẫu timestamp để phát lại.';
    final hasLeft = spans['left']?.isNotEmpty ?? false;
    final hasRight = spans['right']?.isNotEmpty ?? false;
    if (widget.presentationProfile) {
      return hasLeft && hasRight
          ? 'FSR minh họa: chu kỳ tổng hợp từ nhịp mẫu; không đồng bộ video.'
          : 'FSR minh họa: thiếu nhịp mẫu để xác định chu kỳ.';
    }
    if (hasLeft != hasRight) {
      return 'FSR: thiếu mốc tiếp đất ở một chân; chân đó giữ toàn bộ timestamp nguồn.';
    }
    if (!hasLeft && !hasRight) {
      return 'FSR: chưa có mốc tiếp đất; giữ toàn bộ timestamp nguồn.';
    }
    return _videoSynced
        ? 'FSR: tối đa 5 chu kỳ mỗi chân; mỗi đường giữ tới mốc kết thúc đã đo.'
        : 'FSR: tối đa 5 chu kỳ mỗi chân theo timestamp nguồn; video chưa đồng bộ.';
  }

  _ReplayFrame? _frameAt(String side) {
    final candidates = _frames.where((frame) => frame.side == side).toList();
    if (candidates.isEmpty) return null;
    if (!_followsPlayback) {
      candidates.sort((a, b) => a.time.compareTo(b.time));
      return candidates.last;
    }
    final position = _samplePosition;
    candidates.sort((a, b) =>
        (a.time - position).abs().compareTo((b.time - position).abs()));
    if (_videoSynced && !_loopToVideo &&
        (candidates.first.time - position).abs() > 0.05) {
      return null;
    }
    return candidates.first;
  }

  List<_ReplayFrame> _window(String side) {
    if (_loopToVideo) {
      final end = _loopStart + widget.referenceVideoDuration!;
      return _frames
          .where((frame) => frame.side == side && frame.time <= end)
          .toList();
    }
    final cycles = _cycleSpans[side];
    if (cycles == null || cycles.isEmpty) {
      return _frames.where((frame) => frame.side == side).toList()
        ..sort((a, b) => a.time.compareTo(b.time));
    }
    final sourceFrames = _frames.where((frame) => frame.side == side).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    if (sourceFrames.isEmpty) return const [];
    final position =
        _followsPlayback ? _samplePosition : sourceFrames.last.time;
    final selected = selectReplayCycles(cycles, position);
    return selectReplayFramesInCycles(
      sourceFrames,
      selected,
      (frame) => frame.time,
    )..sort((a, b) => a.time.compareTo(b.time));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Text(
          _error!,
          style: const TextStyle(color: AppColors.critical),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_frames.isEmpty) return const _ReplayEmptyState();

    final left = _frameAt('left');
    final right = _frameAt('right');
    final cellPeak = <double>[
      ...left?.forceValues.expand((row) => row) ?? const [],
      ...right?.forceValues.expand((row) => row) ?? const []
    ].fold(0.0, max);
    final sharedMax =
        _loopToVideo ? max(5.0, cellPeak * 1.12) : max(80.0, cellPeak);
    final forceUnit = displayForceUnit(_unit);
    final leftWindow = _window('left');
    final rightWindow = _window('right');
    final maxGap = widget.presentationProfile && _sampleRateHz > 0
        ? 1.5 / _sampleRateHz
        : 0.10;
    final leftSegments = groupReplayFrames(
      leftWindow,
      (frame) => frame.time,
      maximumGapSeconds: maxGap,
      segment: (frame) => frame.syncSegment,
    );
    final rightSegments = groupReplayFrames(
      rightWindow,
      (frame) => frame.time,
      maximumGapSeconds: maxGap,
      segment: (frame) => frame.syncSegment,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      children: [
        _ReplayHeader(
          position: widget.position,
          unit: forceUnit,
          synchronizedToVideo: _videoSynced,
          looped: _loopToVideo,
        ),
        const SizedBox(height: 10),
        _InstantForceSummary(left: left, right: right, unit: forceUnit),
        const SizedBox(height: 10),
        _PressureReplayCard(
          left: left,
          right: right,
          scaleMax: sharedMax,
          unit: forceUnit,
          synchronizedToVideo: _videoSynced,
          looped: _loopToVideo,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final charts = [
              _ReplayMetricChart(
                title: 'TỔNG LỰC',
                metric: 'total',
                leftSegments: leftSegments,
                rightSegments: rightSegments,
                position: _samplePosition,
                unit: forceUnit,
                presentationProfile: widget.presentationProfile,
                synchronizedToVideo: _followsPlayback,
              ),
              _ReplayMetricChart(
                title: 'GÓT',
                metric: 'heel',
                leftSegments: leftSegments,
                rightSegments: rightSegments,
                position: _samplePosition,
                unit: forceUnit,
                presentationProfile: widget.presentationProfile,
                synchronizedToVideo: _followsPlayback,
              ),
              _ReplayMetricChart(
                title: 'GIỮA BÀN',
                metric: 'midfoot',
                leftSegments: leftSegments,
                rightSegments: rightSegments,
                position: _samplePosition,
                unit: forceUnit,
                presentationProfile: widget.presentationProfile,
                synchronizedToVideo: _followsPlayback,
              ),
              _ReplayMetricChart(
                title: 'TRƯỚC BÀN',
                metric: 'forefoot',
                leftSegments: leftSegments,
                rightSegments: rightSegments,
                position: _samplePosition,
                unit: forceUnit,
                presentationProfile: widget.presentationProfile,
                synchronizedToVideo: _followsPlayback,
              ),
            ];
            if (constraints.maxWidth < 760) {
              return Column(
                children: [
                  for (var index = 0; index < charts.length; index++) ...[
                    SizedBox(height: 230, child: charts[index]),
                    if (index < charts.length - 1) const SizedBox(height: 10),
                  ],
                ],
              );
            }
            return Column(
              children: [
                for (var row = 0; row < 2; row++) ...[
                  SizedBox(
                    height: 230,
                    child: Row(
                      children: [
                        Expanded(child: charts[row * 2]),
                        const SizedBox(width: 10),
                        Expanded(child: charts[row * 2 + 1]),
                      ],
                    ),
                  ),
                  if (row == 0) const SizedBox(height: 10),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ReplayFrame {
  const _ReplayFrame({
    this.syncSegment,
    required this.time,
    required this.side,
    required this.regions,
    required this.forceValues,
  });

  final double time;
  final int? syncSegment;
  final String side;
  final Map<String, double> regions;
  final List<List<double>> forceValues;

  static _ReplayFrame? fromJson(dynamic value) {
    if (value is! Map) return null;
    final time = value['time'];
    final side = value['side']?.toString().toLowerCase();
    if (time is! num ||
        !time.toDouble().isFinite ||
        (side != 'left' && side != 'right')) {
      return null;
    }
    final sourceRegions = value['regions'];
    final regions = <String, double>{
      if (sourceRegions is Map)
        for (final name in const ['heel', 'midfoot', 'forefoot', 'total'])
          if (sourceRegions[name] is num &&
              (sourceRegions[name] as num).toDouble().isFinite)
            name: (sourceRegions[name] as num).toDouble(),
    };
    final matrix = value['forceValues'];
    final forceValues = matrix is List
        ? matrix
            .whereType<List>()
            .map((row) =>
                row.whereType<num>().map((item) => item.toDouble()).toList())
            .toList()
        : const <List<double>>[];
    return _ReplayFrame(
      syncSegment: value['syncSegment'] as int?,
      time: time.toDouble(),
      side: side!,
      regions: regions,
      forceValues: forceValues,
    );
  }
}

class _ReplayHeader extends StatelessWidget {
  const _ReplayHeader({
    required this.position,
    required this.unit,
    required this.synchronizedToVideo,
    required this.looped,
  });

  final double position;
  final String unit;
  final bool synchronizedToVideo;
  final bool looped;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.replay_outlined, size: 17, color: AppColors.accent),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              looped ? 'FSR mẫu · phát lặp' : 'FSR',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
          Text(
            synchronizedToVideo || looped
                ? 't = ${position.toStringAsFixed(1)} s · $unit'
                : 's · $unit',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _InstantForceSummary extends StatelessWidget {
  const _InstantForceSummary({
    required this.left,
    required this.right,
    required this.unit,
  });

  final _ReplayFrame? left;
  final _ReplayFrame? right;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          _InstantFootCard(
            title: 'CHÂN TRÁI',
            frame: left,
            unit: unit,
            color: AppColors.leftLeg,
          ),
          _InstantFootCard(
            title: 'CHÂN PHẢI',
            frame: right,
            unit: unit,
            color: AppColors.rightLeg,
          ),
        ];
        if (constraints.maxWidth < 620) {
          return Column(
            children: [
              cards.first,
              const SizedBox(height: 8),
              cards.last,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: cards.first),
            const SizedBox(width: 10),
            Expanded(child: cards.last),
          ],
        );
      },
    );
  }
}

class _InstantFootCard extends StatelessWidget {
  const _InstantFootCard({
    required this.title,
    required this.frame,
    required this.unit,
    required this.color,
  });

  final String title;
  final _ReplayFrame? frame;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final total = frame?.regions['total'];
    final contact = total != null && total > 0.01;
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 9),
      decoration: BoxDecoration(
        color: AppColors.panel,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 3, height: 14, color: color),
              const SizedBox(width: 6),
              Text(title,
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w700)),
              const Spacer(),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: contact ? AppColors.accentGreen : AppColors.baseline,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                frame == null
                    ? 'Không có dữ liệu'
                    : total == null
                        ? 'Thiếu tổng lực'
                        : contact
                            ? 'Đang chạm'
                            : 'Không tải',
                style: const TextStyle(
                    fontSize: 9, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              for (final metric in const [
                ('total', 'Tổng'),
                ('heel', 'Gót'),
                ('midfoot', 'Giữa'),
                ('forefoot', 'Trước'),
              ])
                Expanded(
                  child: _InstantValue(
                    label: metric.$2,
                    value: frame?.regions[metric.$1],
                    unit: unit,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InstantValue extends StatelessWidget {
  const _InstantValue({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final double? value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style:
                const TextStyle(fontSize: 8, color: AppColors.textSecondary)),
        const SizedBox(height: 1),
        Text(
          value == null ? '—' : '${value!.toStringAsFixed(1)} $unit',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _PressureReplayCard extends StatelessWidget {
  const _PressureReplayCard({
    required this.left,
    required this.right,
    required this.scaleMax,
    required this.unit,
    required this.synchronizedToVideo,
    required this.looped,
  });

  final _ReplayFrame? left;
  final _ReplayFrame? right;
  final double scaleMax;
  final String unit;
  final bool synchronizedToVideo;
  final bool looped;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 265,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: AppColors.panel,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('BẢN ĐỒ ÁP LỰC TỨC THỜI',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(
            looped
                ? 'FSR mẫu tại vị trí đang phát · $unit'
                : synchronizedToVideo
                    ? 'Khung FSR tại con trỏ video · $unit'
                    : 'Khung FSR mới nhất trong nguồn · $unit',
            style: const TextStyle(fontSize: 9, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 5),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: _ReplayFoot(
                    title: 'TRÁI',
                    frame: left,
                    isLeft: true,
                    scaleMax: scaleMax,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _ReplayFoot(
                    title: 'PHẢI',
                    frame: right,
                    isLeft: false,
                    scaleMax: scaleMax,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReplayFoot extends StatelessWidget {
  const _ReplayFoot({
    required this.title,
    required this.frame,
    required this.isLeft,
    required this.scaleMax,
  });

  final String title;
  final _ReplayFrame? frame;
  final bool isLeft;
  final double scaleMax;

  @override
  Widget build(BuildContext context) {
    final hasMatrix = frame != null && frame!.forceValues.isNotEmpty;
    return Column(
      children: [
        Text('CHÂN $title',
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Expanded(
          child: hasMatrix
              ? Center(
                  child: AspectRatio(
                    aspectRatio: 0.43,
                    child: FootPressureMap(
                      matrix: frame!.forceValues,
                      isLeft: isLeft,
                      scaleMax: scaleMax,
                    ),
                  ),
                )
              : const Center(
                  child: Text(
                    'Không có khung FSR',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 9, color: AppColors.textSecondary),
                  ),
                ),
        ),
      ],
    );
  }
}

class _ReplayMetricChart extends StatelessWidget {
  const _ReplayMetricChart({
    required this.title,
    required this.metric,
    required this.leftSegments,
    required this.rightSegments,
    required this.position,
    required this.unit,
    required this.presentationProfile,
    required this.synchronizedToVideo,
  });

  final String title;
  final String metric;
  final List<List<_ReplayFrame>> leftSegments;
  final List<List<_ReplayFrame>> rightSegments;
  final double position;
  final String unit;
  final bool presentationProfile;
  final bool synchronizedToVideo;

  double _stableAxisMax(Iterable<double> values) {
    final finite = values.where((value) => value.isFinite && value >= 0);
    final peak = finite.isEmpty ? 0.0 : finite.reduce(max);
    final target = max(1.0, peak * 1.12);
    final magnitude = pow(10, (log(target) / ln10).floor()).toDouble();
    final step = max(1.0, magnitude / 5);
    return (target / step).ceil() * step;
  }

  List<FlSpot> _spots(List<_ReplayFrame> frames, double start) => frames
      .where((frame) => frame.regions[metric] != null)
      .map((frame) => FlSpot(frame.time - start, frame.regions[metric]!))
      .toList();

  LineChartBarData _line(List<_ReplayFrame> frames, Color color, double start,
          {bool dashed = false}) =>
      LineChartBarData(
        spots: _spots(frames, start),
        color: color,
        barWidth: 2.4,
        isCurved: false,
        preventCurveOverShooting: true,
        isStrokeCapRound: true,
        isStrokeJoinRound: true,
        dashArray: dashed ? const [8, 5] : null,
        dotData: const FlDotData(show: false),
      );

  @override
  Widget build(BuildContext context) {
    final allFrames = [
      ...leftSegments.expand((segment) => segment),
      ...rightSegments.expand((segment) => segment),
    ];
    final start = allFrames.isEmpty
        ? 0.0
        : allFrames.map((frame) => frame.time).reduce(min);
    final values = [
      for (final frame in allFrames)
        if (frame.regions[metric] case final double value) value,
    ].where((value) => value.isFinite).toList();
    final maxY = presentationProfile
        ? metric == 'total'
            ? 650.0
            : 350.0
        : _stableAxisMax(values);
    final latestSampleTime = allFrames.isEmpty
        ? position
        : allFrames.map((frame) => frame.time).reduce(max);
    final maxX = max(
      0.2,
      (synchronizedToVideo
              ? max(position, latestSampleTime)
              : latestSampleTime) -
          start,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 12, 8),
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(
              synchronizedToVideo
                  ? presentationProfile
                      ? 'Chu kỳ lực quanh thời điểm đang xem'
                      : 'Mẫu lực gốc trong cửa sổ thời gian đang xem'
                  : 'Mẫu lực gốc theo timestamp nguồn',
              style:
                  const TextStyle(fontSize: 9, color: AppColors.textSecondary)),
          const SizedBox(height: 5),
          Expanded(
            child: allFrames.isEmpty
                ? const Center(
                    child: Text('Chưa có mẫu FSR ở thời điểm này',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 10, color: AppColors.textSecondary)),
                  )
                : LineChart(
                    LineChartData(
                      minX: 0,
                      maxX: maxX,
                      minY: 0,
                      maxY: maxY,
                      lineBarsData: [
                        for (final segment in leftSegments)
                          if (segment.length > 1)
                            _line(segment, AppColors.leftLeg, start),
                        for (final segment in rightSegments)
                          if (segment.length > 1)
                            _line(
                              segment,
                              AppColors.rightLeg,
                              start,
                              dashed: true,
                            ),
                      ],
                      extraLinesData: synchronizedToVideo &&
                              position >= start &&
                              position <= start + maxX
                          ? ExtraLinesData(
                              verticalLines: [
                                VerticalLine(
                                  x: position - start,
                                  color: AppColors.accent,
                                  strokeWidth: 1.2,
                                  dashArray: const [4, 3],
                                ),
                              ],
                            )
                          : const ExtraLinesData(),
                      gridData: FlGridData(
                        show: true,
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
                            sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        bottomTitles: AxisTitles(
                          axisNameWidget:
                              const Text('s', style: TextStyle(fontSize: 8)),
                          sideTitles: SideTitles(
                            showTitles: true,
                            interval: 1,
                            reservedSize: 22,
                            getTitlesWidget: (value, _) => Text(
                              value.toStringAsFixed(1),
                              style: const TextStyle(fontSize: 8),
                            ),
                          ),
                        ),
                        leftTitles: AxisTitles(
                          axisNameWidget: Text(
                            unit,
                            style: const TextStyle(fontSize: 8),
                          ),
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 40,
                            getTitlesWidget: (value, _) => Text(
                              value.toStringAsFixed(0),
                              style: const TextStyle(fontSize: 8),
                            ),
                          ),
                        ),
                      ),
                      lineTouchData: const LineTouchData(enabled: false),
                    ),
                    duration: Duration.zero,
                  ),
          ),
          const SizedBox(height: 5),
          const Wrap(
            spacing: 10,
            children: [
              _ReplayLegend(color: AppColors.leftLeg, label: 'T'),
              _ReplayLegend(
                color: AppColors.rightLeg,
                label: 'P',
                dashed: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReplayLegend extends StatelessWidget {
  const _ReplayLegend({
    required this.color,
    required this.label,
    this.dashed = false,
  });

  final Color color;
  final String label;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          child: Row(
            children: List.generate(
              dashed ? 3 : 1,
              (_) => Expanded(
                child: Container(
                  height: 2,
                  margin: EdgeInsets.symmetric(horizontal: dashed ? 1 : 0),
                  color: color,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 8)),
      ],
    );
  }
}

class _ReplayEmptyState extends StatelessWidget {
  const _ReplayEmptyState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sensors_off_outlined,
                size: 34, color: AppColors.baseline),
            SizedBox(height: 10),
            Text(
              'Clip này chưa có dữ liệu FSR phát lại theo thời điểm.\n'
              'Hãy ghi clip mới khi hai tấm FSR đã kết nối.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
