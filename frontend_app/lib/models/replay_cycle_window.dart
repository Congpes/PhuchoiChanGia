class RecordedCycleSpan {
  const RecordedCycleSpan(this.startSeconds, this.endSeconds);

  final double startSeconds;
  final double endSeconds;

  @override
  bool operator ==(Object other) =>
      other is RecordedCycleSpan &&
      other.startSeconds == startSeconds &&
      other.endSeconds == endSeconds;

  @override
  int get hashCode => Object.hash(startSeconds, endSeconds);
}

/// Builds same-foot stride windows only between successive detected landings.
/// A malformed event breaks adjacency so spans are never bridged over it.
Map<String, List<RecordedCycleSpan>> spansFromContactLandings(dynamic events) {
  if (events is! List) return const {};
  final result = <String, List<RecordedCycleSpan>>{
    'left': <RecordedCycleSpan>[],
    'right': <RecordedCycleSpan>[],
  };
  final previous = <String, double>{};
  for (final event in events) {
    if (event is! Map) continue;
    final side = event['side']?.toString().toLowerCase();
    if (side != 'left' && side != 'right') continue;
    final validSide = side!;
    final time = event['end'];
    if (time is! num || !time.toDouble().isFinite || time < 0) {
      previous.remove(validSide);
      continue;
    }
    final landing = time.toDouble();
    final prior = previous[validSide];
    if (prior != null && landing > prior) {
      result[validSide]!.add(RecordedCycleSpan(prior, landing));
    } else if (prior != null && landing <= prior) {
      previous.remove(validSide);
      continue;
    }
    previous[validSide] = landing;
  }
  return {
    for (final entry in result.entries)
      if (entry.value.isNotEmpty) entry.key: entry.value,
  };
}

/// Demo-only cadence spans from the explicitly synthetic profile's same-side
/// contact starts. Never use this adapter for recorded sources.
Map<String, List<RecordedCycleSpan>> illustrativeSpansFromPairStarts(
  dynamic pairs,
) {
  if (pairs is! List) return const {};
  final result = <String, List<RecordedCycleSpan>>{
    'left': <RecordedCycleSpan>[],
    'right': <RecordedCycleSpan>[],
  };
  final previous = <String, double>{};
  for (final pair in pairs) {
    if (pair is! Map) continue;
    for (final side in const ['left', 'right']) {
      final step = pair[side];
      if (step is! Map) continue;
      final start = step['start'];
      if (start is! num || !start.toDouble().isFinite || start < 0) {
        previous.remove(side);
        continue;
      }
      final contact = start.toDouble();
      final prior = previous[side];
      if (prior != null && contact > prior) {
        result[side]!.add(RecordedCycleSpan(prior, contact));
      } else if (prior != null && contact <= prior) {
        previous.remove(side);
        continue;
      }
      previous[side] = contact;
    }
  }
  return {
    for (final entry in result.entries)
      if (entry.value.isNotEmpty) entry.key: entry.value,
  };
}

/// Selects the latest recorded spans that have started by [positionSeconds].
/// Spans remain in their recorded timebase and are never extended.
List<RecordedCycleSpan> selectReplayCycles(
  List<RecordedCycleSpan> cycles,
  double positionSeconds, {
  int maximum = 5,
}) {
  if (!positionSeconds.isFinite || maximum <= 0) {
    throw ArgumentError(
        'Position must be finite and maximum must be positive.');
  }
  final ordered = List<RecordedCycleSpan>.of(cycles)
    ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
  var previousEnd = double.negativeInfinity;
  for (final cycle in ordered) {
    if (!cycle.startSeconds.isFinite ||
        !cycle.endSeconds.isFinite ||
        cycle.startSeconds < 0 ||
        cycle.endSeconds <= cycle.startSeconds ||
        cycle.startSeconds < previousEnd) {
      throw ArgumentError('Recorded cycle bounds are invalid or overlapping.');
    }
    previousEnd = cycle.endSeconds;
  }
  final started = ordered
      .where((cycle) => cycle.startSeconds <= positionSeconds)
      .toList(growable: false);
  if (started.length <= maximum) return started;
  return started.sublist(started.length - maximum);
}

List<T> selectReplayFramesInCycles<T>(
  Iterable<T> frames,
  List<RecordedCycleSpan> cycles,
  double Function(T frame) timestamp,
) {
  return frames.where((frame) {
    final time = timestamp(frame);
    return time.isFinite &&
        cycles.any(
            (cycle) => time >= cycle.startSeconds && time <= cycle.endSeconds);
  }).toList(growable: false);
}

List<List<T>> groupReplayFrames<T>(
  Iterable<T> frames,
  double Function(T frame) timestamp, {
  required double maximumGapSeconds,
  int? Function(T frame)? segment,
}) {
  if (!maximumGapSeconds.isFinite || maximumGapSeconds <= 0) {
    throw ArgumentError('Maximum gap must be finite and positive.');
  }
  final ordered = List<T>.of(frames)
    ..sort((a, b) => timestamp(a).compareTo(timestamp(b)));
  final groups = <List<T>>[];
  for (final frame in ordered) {
    final time = timestamp(frame);
    if (!time.isFinite) continue;
    if (groups.isEmpty ||
        (segment != null && segment(frame) != segment(groups.last.last)) ||
        time - timestamp(groups.last.last) > maximumGapSeconds + 1e-9) {
      groups.add(<T>[frame]);
    } else {
      groups.last.add(frame);
    }
  }
  return groups;
}
