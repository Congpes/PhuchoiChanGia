"""One host acquisition clock and conservative camera/insole overlap on that clock."""
import math
import time
from statistics import median
from bisect import bisect_right

from measurement_smoothing import CAMERA_GAP, FORCE_GAP

_EPOCH = time.time() - time.perf_counter()
SIDES = ("left", "right")
_EPS = 1e-6  # Camera sidecars have microsecond resolution.


def acquisition_time(counter=None):
    """Epoch-compatible, monotonic read completion. Not a device exposure time."""
    return _EPOCH + (time.perf_counter() if counter is None else counter)


class Stream:
    """One ordered source. Keep raw rows elsewhere, never synthesize time or force."""

    def __init__(self, gap=FORCE_GAP):
        self.gap = gap
        self.ranges = []
        self.last_seen = self.profile = self.sequence = None
        self.interrupted = False
        self.count = self.duplicates = self.backwards = self.invalid = 0
        self.batched = self.gaps = self.missing = self.changes = 0
        self.longest_gap = 0.0
        self.recovered = 0

    def accept(self, t, *, ambiguous=False, profile=None, sequence=None):
        if not isinstance(t, (int, float)) or not math.isfinite(t) or t < 0:
            self.invalid += 1
            self.interrupted = True
            return False
        if self.last_seen is not None and t <= self.last_seen:
            if t == self.last_seen:
                self.duplicates += 1
            else:
                self.backwards += 1
                self.interrupted = True
            return False
        self.last_seen = t
        if ambiguous:
            self.batched += 1
            self.interrupted = True
            return False
        if self.ranges:
            delta = t - self.ranges[-1][1]
            if delta > self.gap + _EPS:
                self.gaps += 1
                self.longest_gap = max(self.longest_gap, delta)
                self.interrupted = True
            if profile != self.profile:
                self.changes += 1
                self.interrupted = True
            elif isinstance(sequence, int) and isinstance(self.sequence, int):
                if sequence <= self.sequence:
                    self.invalid += 1
                    self.interrupted = True
                    return False
                if sequence > self.sequence + 1:
                    self.missing += sequence - self.sequence - 1
                    self.interrupted = True
        if self.interrupted or not self.ranges:
            self.ranges.append([t, t])
        else:
            self.ranges[-1][1] = t
        self.count += 1
        self.profile, self.sequence = profile, sequence
        self.interrupted = False
        return True

    def accept_force(self, row):
        profile = tuple(row.get(k) for k in (
            "deviceId", "connectionId", "unit", "forceSource", "zeroRevision",
            "zeroApplied", "zeroCollecting", "calibrationId"))
        return self.accept(
            row.get("time"), profile=profile, sequence=row.get("sequence"),
            ambiguous=(row.get("serialBatchSize", 1) not in (None, 1)
                       and row.get("timestampValid") is not True),
        )

    def status(self, now):
        last = self.ranges[-1][1] if self.ranges else None
        age = None if last is None else max(0.0, now - last)
        return dict(samples=self.count, duplicates=self.duplicates, outOfOrder=self.backwards,
                    recoveredDuplicates=self.recovered,
                    invalid=self.invalid, ambiguousBatches=self.batched,
                    gapCount=self.gaps, maxGapSec=round(self.longest_gap, 6),
                    missingBySequence=self.missing, sourceChanges=self.changes,
                    lastTime=last, ageMs=None if age is None else round(age * 1000),
                    fresh=age is not None and age <= self.gap + _EPS and not self.interrupted)


def overlap(a, b):
    out = []
    i = j = 0
    while i < len(a) and j < len(b):
        start, end = max(a[i][0], b[j][0]), min(a[i][1], b[j][1])
        if end > start:
            out.append([start, end])
        if a[i][1] <= b[j][1]:
            i += 1
        else:
            j += 1
    return out


def covered(ranges, start, end):
    i = bisect_right(ranges, [start + _EPS, math.inf]) - 1
    return i >= 0 and start <= end <= ranges[i][1] + _EPS


def complete_pairs(pairs, ranges):
    return [pair for pair in pairs if covered(
        ranges, min(pair[s]["rawSamples"][0]["time"] for s in SIDES),
        max(pair[s]["rawSamples"][-1]["time"] for s in SIDES))]


def complete_contacts(events, ranges):
    return [e for e in events if covered(
        ranges, e["end"] if e["start"] is None else e["start"], e["end"])]


def valid_frames(entries):
    """Sidecar in acquisition order as (frame index, time). Keep actual indices."""
    stream = Stream(CAMERA_GAP)
    for index, t in entries:
        if stream.accept(t, sequence=index):
            yield index, t


def distinct_read_times(rows):
    """Recover coarse elapsed ties only from distinct, recorded host reads.

    Never spread a packet batch or override hardware timestamps. Anchor to the
    first read at this tick and stay strictly inside the next observed tick.
    """
    i = 0
    while i < len(rows):
        t, base = rows[i]
        j = i + 1
        while j < len(rows) and rows[j][0] == t:
            j += 1
        yield t, base, False
        first = base.get("receivedAt")
        previous = t
        for _, row in rows[i+1:j]:
            arrival = row.get("receivedAt")
            if (j < len(rows) and isinstance(first, (int, float))
                    and isinstance(arrival, (int, float))
                    and all(r.get("timestampSource") == "serial_read_complete"
                            and r.get("serialBatchSize") == 1 and not r.get("timestampValid")
                            for r in (base, row))):
                actual = t + (arrival - first)
                if previous < actual < rows[j][0] and actual - t <= FORCE_GAP:
                    previous = actual
                    yield actual, row, True
                    continue
            yield previous, row, False
        i = j


def synchronize(samples, frames, start, end, offsets=None):
    """Clip only after per-side offset correction. Input order is needed for rollback detection."""
    feet = {side: Stream() for side in SIDES}
    clean = []
    ordered = {side: [] for side in SIDES}
    offsets = offsets or {}
    for source in samples:
        side = source.get("side")
        if side not in feet:
            continue
        try:
            t = float(source.get("time"))
            if side in offsets:
                t = round(t - offsets[side], 9)
        except (TypeError, ValueError, OverflowError):
            t = math.nan
        ordered[side].append((t, source))
    for side, rows in ordered.items():
        stream = feet[side]
        for t, source, recovered in distinct_read_times(rows):
            if not math.isfinite(t):
                stream.accept(t)
                continue
            if not start <= t <= end:
                continue
            row = dict(source, time=t)
            if stream.accept_force(row):
                if recovered:
                    stream.recovered += 1
                    stream.duplicates += 1
                    row["recoveredFromReadTime"] = True
                row["syncSegment"] = len(stream.ranges)
                clean.append(row)
    clean.sort(key=lambda r: r["time"])
    # Use the gait view. A frontal camera cannot silently fill a hole in this stream.
    view = "sagittal" if frames.get("sagittal") else "frontal"
    camera = Stream(CAMERA_GAP)
    for t, index in frames.get(view, ()):
        if start <= t <= end:
            camera.accept(t, sequence=index)
    bilateral = overlap(feet["left"].ranges, feet["right"].ranges)
    common = overlap(bilateral, camera.ranges)
    duration = sum(b - a for a, b in common)
    report = {
        "clock": "host_read_completion", "cameraView": view if camera.count else None,
        "camera": camera.status(end), **{s: feet[s].status(end) for s in SIDES},
        "forceGapMs": round(FORCE_GAP * 1000), "cameraGapMs": round(CAMERA_GAP * 1000),
        "offsetMs": {s: round(offsets.get(s, 0) * 1000, 3) for s in SIDES},
        "ranges": common, "coveredSec": round(duration, 6),
        "durationSec": round(end - start, 6),
        "coverage": round(duration / (end - start), 6) if end > start else 0,
        "longestRange": max(common, key=lambda pair: pair[1] - pair[0], default=None),
        "missingTailSec": round(end - (common[-1][1] if common else start), 6),
    }
    return clean, bilateral, report


def contact_offsets(marks, events):
    """Observed FSR minus video, from distinct same-foot contacts selected on video.

    A constant shift is optional. Reject ambiguous matches, too few independent
    anchors, an inconsistent delay or a clock break rather than fitting a warp.
    """
    offsets, evidence = {}, {}
    for side, name in (("left", "trái"), ("right", "phải")):
        contacts = sorted(e["end"] for e in events if e["side"] == side)
        used, differences = set(), []
        for mark in sorted(set(marks[side])):
            choices = [t for t in contacts if abs(t - mark) <= .45]
            if len(choices) != 1 or choices[0] in used:
                continue
            used.add(choices[0])
            differences.append(choices[0] - mark)
        if len(differences) < 3:
            raise ValueError(f"Chân {name} chưa có 3 lần chạm khớp duy nhất để bù trễ.")
        delay = median(differences)
        residual = max(abs(d - delay) for d in differences)
        if residual > .060 + _EPS:
            raise ValueError(f"Độ trễ chân {name} thay đổi quá 60 ms so với trung vị. Kiểm tra lại mốc.")
        offsets[side] = delay
        evidence[side] = {"matches": len(differences), "maxResidualMs": round(1000 * residual, 2)}
    return offsets, evidence
