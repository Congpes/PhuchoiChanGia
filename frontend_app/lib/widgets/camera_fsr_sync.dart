import 'package:flutter/material.dart';

const _names = {'camera': 'Camera', 'left': 'FSR trái', 'right': 'FSR phải'};

int _count(Map? data, String key) => (data?[key] as num?)?.toInt() ?? 0;

class LiveSyncStrip extends StatelessWidget {
  const LiveSyncStrip({super.key, required this.status});
  final Map? status;

  @override
  Widget build(BuildContext context) {
    final waiting = <String>[];
    int gaps = 0, duplicates = 0, rejected = 0;
    for (final entry in _names.entries) {
      final info = status?[entry.key] as Map?;
      if (info?['fresh'] != true) waiting.add(entry.value);
      gaps += _count(info, 'gapCount');
      duplicates += _count(info, 'duplicates');
      rejected += _count(info, 'outOfOrder') + _count(info, 'ambiguousBatches');
    }
    final ready = waiting.isEmpty;
    final tone = ready ? const Color(0xff116453) : const Color(0xff914709);
    return Container(
      width: double.infinity,
      color: tone.withValues(alpha: 0.08),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(ready ? Icons.sync : Icons.sync_problem,
                size: 16, color: tone),
            Text(
                ready
                    ? 'Đang nhận camera và hai lót'
                    : 'Chờ dữ liệu mới · ${waiting.join(', ')}',
                style: TextStyle(
                    color: tone, fontSize: 13, fontWeight: FontWeight.w600)),
            if (gaps > 0) Text('$gaps lần gián đoạn'),
            if (duplicates > 0) Text('$duplicates mốc trùng'),
            if (rejected > 0) Text('$rejected mốc không rõ thứ tự'),
          ]),
    );
  }
}

class CameraFsrCoverage extends StatelessWidget {
  const CameraFsrCoverage(
      {super.key,
      required this.report,
      required this.start,
      required this.position,
      required this.onSeek});
  final Map report;
  final double start, position;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    final duration = (report['durationSec'] as num).toDouble();
    if (duration <= 0) return const SizedBox.shrink();
    final ranges = (report['ranges'] as List).cast<List>();
    final valid = ranges.any((r) => position >= r[0] && position <= r[1]);
    final longest = report['longestRange'] as List?;
    final offsets = report['offsetMs'] as Map?;
    String seconds(num value) => value.toStringAsFixed(2);
    double fraction(num t) => ((t - start) / duration).clamp(0.0, 1.0);
    const green = Color(0xff137767);
    final tone = valid ? green : const Color(0xff914709);
    final duplicates =
        _names.keys.fold<int>(0, (v, k) => v + _count(report[k], 'duplicates'));
    final recovered = _names.keys
        .fold<int>(0, (v, k) => v + _count(report[k], 'recoveredDuplicates'));
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Theme.of(context).dividerColor)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 12, runSpacing: 4, children: [
            Text(
                'Camera và hai lót · ${seconds(report['coveredSec'])} / ${seconds(duration)} s',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
                valid
                    ? 'Đủ tín hiệu tại mốc này'
                    : 'Thiếu tín hiệu tại mốc này',
                style: TextStyle(color: tone)),
          ]),
          const SizedBox(height: 8),
          LayoutBuilder(
              builder: (_, box) => GestureDetector(
                    onTapDown: (d) => onSeek(start +
                        duration *
                            (d.localPosition.dx / box.maxWidth)
                                .clamp(0.0, 1.0)),
                    child: SizedBox(
                        height: 22,
                        child: Stack(children: [
                          const Positioned.fill(
                              top: 6,
                              bottom: 6,
                              child: ColoredBox(color: Color(0xffe5e8ed))),
                          for (final r in ranges)
                            Positioned(
                                top: 6,
                                bottom: 6,
                                left: fraction(r[0]) * box.maxWidth,
                                width: (fraction(r[1]) - fraction(r[0])) *
                                    box.maxWidth,
                                child: const ColoredBox(color: green)),
                          Positioned(
                              top: 0,
                              bottom: 0,
                              left: fraction(position) * (box.maxWidth - 2),
                              width: 2,
                              child:
                                  const ColoredBox(color: Color(0xff152845))),
                        ])),
                  )),
          Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Xanh · đủ cả ba tín hiệu     Xám · thiếu dữ liệu'),
                if (longest != null)
                  TextButton.icon(
                      icon: const Icon(Icons.near_me_outlined, size: 16),
                      onPressed: () =>
                          onSeek((longest.first as num).toDouble()),
                      label: Text(
                          'Đoạn dài nhất ${seconds(longest[0])}–${seconds(longest[1])} s')),
              ]),
          Wrap(spacing: 16, runSpacing: 4, children: [
            for (final e in _names.entries)
              Text(
                  '${e.value} · ${_count(report[e.key], "gapCount")} lần gián đoạn'),
            if (duplicates > 0)
              Text('$duplicates mốc trùng · khôi phục $recovered từ giờ nhận'),
            if ((report['missingTailSec'] as num) > .10)
              Text('Thiếu ở cuối · ${seconds(report['missingTailSec'])} s'),
          ]),
          const SizedBox(height: 6),
          Text(
              report['contactAlignment'] == null
                  ? 'Theo giờ máy nhận tín hiệu. Chưa bù độ trễ thiết bị.'
                  : 'FSI đã bù theo mốc chạm · Trái ${offsets?["left"]} ms · Phải ${offsets?["right"]} ms',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}
