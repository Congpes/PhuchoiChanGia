"""Bilateral regional response in reviewer-marked phases on the archive clock."""
from bisect import bisect_left, bisect_right
from math import isfinite
from statistics import mean, median, quantiles
from measurement_smoothing import FORCE_GAP, denoise_trace
from measurement_sync import covered


SIDES = ("left", "right")
METRICS = (("loading", "heel", 0), ("single", "heel", 1),
           ("single", "forefoot", 1), ("preswing", "forefoot", 2))
MAX_GAP_SECONDS = FORCE_GAP


def number(x):
    return type(x) in (int, float) and isfinite(x)


def usable_phase_clock(row):
    return (row.get("timestampValid") is True or
            (row.get("timestampSource") == "serial_read_complete" and row.get("serialBatchSize") == 1
             and number(row.get("receivedAt"))))


def recording_readiness(samples, start, end):
    states = ("missing_coverage", "missing_clock", "missing_zero", "missing_calibration", "ready")
    best = dict.fromkeys(SIDES, 0)
    for row in samples:
        side = row.get("side")
        t = row.get("time")
        if side not in best or not number(t) or not start <= t <= end:
            continue
        rank = 1
        if usable_phase_clock(row):
            rank = 2
            if row.get("zeroApplied") is True and row.get("zeroCollecting") is False:
                rank = 3
                if (row.get("unit") == "N" and row.get("deviceId") and row.get("calibrationId")
                        and row.get("calibratedCells") and row.get("zeroNoise")
                        and row.get("zeroRevision") is not None):
                    rank = 4
        best[side] = max(best[side], rank)
    return {side: states[rank] for side, rank in best.items()}


def validate_review(review, start, end):
    if not isinstance(review, dict) or review.get("confirmed") is not True:
        raise ValueError("Cần xác nhận vị trí ô, tải chuẩn và đồng hồ camera–FSR.")
    for side in SIDES:
        seen = set()
        for region in ("heel", "forefoot"):
            cells = review.get("feet", {}).get(side, {}).get(region)
            if not isinstance(cells, list) or not cells:
                raise ValueError("Chọn ô gót và trước cho từng bên.")
            for cell in cells:
                if type(cell) is not int or not 1 <= cell <= 48 or cell in seen:
                    raise ValueError("Ô phải từ 1 đến 48 và mỗi ô chỉ thuộc một vùng.")
                seen.add(cell)
    pairs = review.get("pairs")
    if not isinstance(pairs, list) or not 1 <= len(pairs) <= 500:
        raise ValueError("Cần ít nhất một cặp bước.")
    last_end = {}
    for pair in pairs:
        first = pair.get("first")
        ts = pair.get("times")
        if (first not in SIDES or not isinstance(ts, list) or len(ts) != 6
                or not all(number(t) and start <= t <= end for t in ts)
                or any(a >= b for a, b in zip(ts, ts[1:]))):
            raise ValueError("Sáu mốc phải tăng dần và nằm trong đoạn video.")
        second = "right" if first == "left" else "left"
        for side, begin, finish in ((first, ts[0], ts[3]), (second, ts[2], ts[5])):
            if begin < last_end.get(side, start):
                raise ValueError("Một bước chỉ được dùng trong một cặp.")
            last_end[side] = finish


def window_value(series, stamps, cells, start, end):
    lo, hi = bisect_right(stamps, start)-1, bisect_left(stamps, end)
    if lo < 0 or hi >= len(stamps):
        return None, "missing_coverage", None, []
    if ((lo and stamps[lo-1] == stamps[lo])
            or (hi+1 < len(stamps) and stamps[hi+1] == stamps[hi])):
        return None, "sample_gap", None, []
    rows = series[lo:hi+1]
    times = stamps[lo:hi+1]
    if (sum(start <= t <= end for t in times) < 2
            or any(not 0 < b-a <= MAX_GAP_SECONDS+1e-9 for a,b in zip(times,times[1:]))):
        return None, "sample_gap", None, []
    points, bands = [], []
    identity = None
    for row in rows:
        if row.get("zeroApplied") is not True or row.get("zeroCollecting") is not False:
            return None, "missing_zero", None, []
        if not usable_phase_clock(row):
            return None, "missing_clock", None, []
        key = (row.get("deviceId"), row.get("calibrationId"), row.get("zeroRevision"))
        if not key[0] or not key[1] or key[2] is None or row.get("unit") != "N":
            return None, "missing_calibration", None, []
        if identity is not None and identity != key:
            return None, "profile_changed", None, []
        identity = key
        try:
            calibrated = row["calibratedCells"]
            if not all(i in calibrated for i in cells):
                return None, "missing_calibration", None, []
            values = [row["forceValues"][(i-1)//4][(i-1)%4] for i in cells]
            noise = [row["zeroNoise"][(i-1)//4][(i-1)%4] for i in cells]
            if not all(number(v) and v >= 0 for v in values + noise):
                raise ValueError()
        except (KeyError, IndexError, TypeError, ValueError):
            return None, "invalid_cell", None, []
        points.append(mean(values))
        bands.append(mean(noise))
    trace = []
    area = 0.
    for a,b,x,y in zip(times,times[1:],points,points[1:]):
        l, r = max(start,a), min(end,b)
        slope = (y-x)/(b-a)
        left_value = x + slope * (l-a)
        right_value = x + slope * (r-a)
        if not trace:
            trace.append([l, left_value])
        trace.append([r, right_value])
        area += (r-l) * (left_value+right_value) / 2
    result = area/(end-start)
    if result <= max(bands):
        return None, "below_noise", identity, []
    # Integrate original calibrated observations above. Only denoise the trace
    # after clipping, so both manually selected limits stay exactly in place.
    clock, loads = zip(*trace)
    trace = [[t, v] for t, v in zip(clock, denoise_trace(clock, loads, force=True))]
    return result, "ok", identity, trace


def compare(samples, review, start, end, *, ranges=None):
    validate_review(review, start, end)
    by_side = {s: sorted((r for r in samples if r.get("side")==s and number(r.get("time"))),
                         key=lambda r:r["time"]) for s in SIDES}
    clocks = {s:[r["time"] for r in rows] for s,rows in by_side.items()}
    results = []
    excluded = 0
    profiles = {}
    for index, pair in enumerate(review["pairs"]):
        ts = pair["times"]
        synchronized = ranges is None or covered(ranges, ts[0], ts[-1])
        if not synchronized:
            excluded += 1
        for phase, region, offset in METRICS:
            row = dict(pair=index+1, phase=phase, region=region, fsi=None)
            for side in SIDES:
                i = offset if side == pair["first"] else offset+2
                if not synchronized:
                    row[side] = dict(value=None, status="unsynchronized", start=ts[i], end=ts[i+1], trace=[])
                    continue
                value, status, profile, trace = window_value(by_side[side], clocks[side],
                    review["feet"][side][region], ts[i], ts[i+1])
                if profile and profiles.setdefault(side, profile) != profile:
                    value, status, trace = None, "profile_changed", []
                row[side] = dict(value=value, status=status, start=ts[i], end=ts[i+1], trace=trace)
            l, r = row["left"]["value"], row["right"]["value"]
            if l is not None and r is not None:
                row["fsi"] = 100*min(l,r)/max(l,r)
            results.append(row)
    summary = []
    for phase,region,_ in METRICS:
        values = [r["fsi"] for r in results if r["phase"]==phase and r["region"]==region and r["fsi"] is not None]
        qs = quantiles(values,method="inclusive") if len(values)>1 else None
        summary.append(dict(phase=phase, region=region, valid=len(values),
                            median=median(values) if values else None,
                            q1=qs[0] if qs else None, q3=qs[2] if qs else None))
    return dict(rows=results, summary=summary, excludedPairs=excluded)
