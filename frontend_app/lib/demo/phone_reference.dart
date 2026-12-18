const phoneReferenceFrontal =
    'assets/assets/demo/phone-02-frontal-rtmpose-x.mp4';
const phoneReferenceSagittal =
    'assets/assets/demo/phone-02-sagittal-rtmpose-x.mp4';
const phoneReferenceDuration = 8.0;
const phoneReferenceFsrScanId = 'clip-fd7a8f16';

({double start, double period})? phoneReferenceFsrWalkingRange(dynamic pairs) {
  if (pairs is! List || pairs.length < 2) return null;

  double? rightContact(dynamic pair) {
    final right = pair is Map ? pair['right'] : null;
    final time = right is Map ? right['start'] : null;
    return time is num && time.isFinite ? time.toDouble() : null;
  }

  final start = rightContact(pairs.first);
  final next = rightContact(pairs.last);
  if (start == null || next == null || next - start < 0.25) return null;
  return (start: start, period: next - start);
}

/// Copy the walking portion of the saved FSR preview onto the video clock.
List<Map<String, dynamic>> phoneReferenceFsrFrames(
  List<Map<String, dynamic>> frames,
  dynamic pairs,
  double duration,
) {
  final range = phoneReferenceFsrWalkingRange(pairs);
  if (range == null || frames.isEmpty) return frames;
  final (start: start, period: period) = range;
  final end = start + period;
  final times = frames.map((frame) => frame['time']).whereType<num>();
  if (!times.any((time) => time >= end)) return frames;

  // Start and end on the same foot's contact so the cadence survives a repeat.
  final walkingFrames = frames.where((frame) {
    final time = frame['time'];
    return time is num && time >= start && time < end;
  }).toList();
  if (walkingFrames.isEmpty) return frames;

  return [
    for (var offset = 0.0; offset <= duration; offset += period)
      for (final frame in walkingFrames)
        if (offset + (frame['time'] as num) - start <= duration)
          {...frame, 'time': offset + (frame['time'] as num) - start},
  ];
}
