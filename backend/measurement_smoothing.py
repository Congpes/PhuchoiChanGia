"""Timestamp-aware filtering for web measurements, plus legacy import helpers."""
from collections import deque
import numpy as np

ANGLE_KEYS = ("left_knee", "right_knee", "left_hip", "right_hip", "trunk", "lateral_trunk")
CAMERA_GAP = 0.15
FORCE_GAP = 0.10
FILTER_VERSION = "centered-linear-peak-lock-v1"


def _weights(times, channels, max_gap, *, force=False):
    """Single pass at original sample times. One set of weights per frame.

    For uniform sampling the kernel is [1, 2, 1]/4. On an irregular clock
    blend the center with the line between its neighbours evaluated at t[i].
    Lock extrema in a +/-3 sample neighbourhood (including tied maxima).
    Do not look past missing data, a clock reset, or a long packet gap.
    """
    t = np.asarray(times, dtype=float)
    y = np.asarray(channels, dtype=float).reshape(len(t), -1)
    valid = np.isfinite(t) & np.isfinite(y).all(axis=1)
    dt = np.diff(t)
    connected = valid[:-1] & valid[1:] & (dt > 0) & (dt <= max_gap + 1e-9)
    movable = np.zeros(len(t), dtype=bool)
    movable[1:-1] = connected[:-1] & connected[1:]
    high, low = y.copy(), y.copy()
    for _ in range(3):
        for bound, op in ((high, np.maximum), (low, np.minimum)):
            pairs = op(bound[:-1], bound[1:])
            bound[:-1] = np.where(connected[:, None], pairs, bound[:-1])
            bound[1:] = np.where(connected[:, None], op(pairs, bound[1:]), bound[1:])
    anchors = ((y == high) | (y == low)) & (high > low)
    if force:
        # Do not create contact out of a zero load, including at toe-off.
        anchors |= (y == 0) & (high > 0)
    movable &= ~anchors.any(axis=1)
    i = np.flatnonzero(movable)
    frac = (t[i] - t[i-1]) / (t[i+1] - t[i-1])
    return i, frac


def _apply(values, weights):
    """Convex interpolation cannot overshoot. Endpoints stay live and unlagged."""
    y = np.asarray(values, dtype=float)
    out = y.copy()
    i, frac = weights
    f = frac.reshape((-1,) + (1,) * (y.ndim - 1))
    out[i] = 0.5 * y[i] + 0.5 * ((1-f) * y[i-1] + f * y[i+1])
    return out


def denoise_trace(times, values, *, force=False):
    if len(times) != len(values):
        raise ValueError("One timestamp per measurement is required")
    if len(times) < 3:
        return list(values)
    weights = _weights(times, values, FORCE_GAP if force else CAMERA_GAP, force=force)
    result = list(values)
    filtered = _apply(values, weights)
    for i in weights[0]:
        result[i] = float(filtered[i])
    return result


def preserve_phase_extrema(original, filtered):
    """Keep the heights and indices already represented on the 101-point grid.

    Even when an original extremum stays fixed, its neighbouring samples
    contribute to an interpolated bin. Use the original bin at such extrema.
    The actual peak and time are always read from the native samples.
    """
    if not original:
        return []
    lo, hi = min(original), max(original)
    return [b if lo < a < hi and lo < b < hi else a
            for a, b in zip(original, filtered, strict=True)]


def angle_timeline(times, signals):
    return {
        "timestamps": list(times),
        **{k: denoise_trace(times, signals[k]) for k in ANGLE_KEYS if k in signals},
    }


def force_signals(times, regions, matrices=None):
    """Lock peaks for the whole foot and each band. Share weights across cells
    so the replay map and its region totals use the same physical samples.
    """
    if len(times) < 3:
        return regions, matrices
    channels = np.column_stack(list(regions.values()))
    weights = _weights(times, channels, FORCE_GAP, force=True)
    curves = {key: _apply(values, weights).tolist() for key, values in regions.items()}
    cells = _apply(matrices, weights).tolist() if matrices is not None else None
    return curves, cells


def smooth_camera_segments(values, window=5):
    """Historical median + boxcar, separately for each finite run."""
    result=list(values)
    index=0
    while index<len(values):
        if values[index] is None or not np.isfinite(values[index]):
            result[index]=None;index+=1;continue
        end=index
        while end<len(values) and values[end] is not None and np.isfinite(values[end]):end+=1
        data=np.asarray(values[index:end],dtype=float)
        if len(data)>=window:
            radius=window//2
            padded=np.pad(data,radius,mode='edge')
            median=np.asarray([np.median(padded[n:n+window]) for n in range(len(data))])
            data=np.convolve(np.pad(median,radius,mode='edge'),np.ones(window)/window,mode='valid')
        result[index:end]=np.round(data,4).tolist();index=end
    return result


class FsrMedianFilter:
    def __init__(self):
        self.frames={side:deque(maxlen=5) for side in ('left','right')}
        self.last={}

    def apply(self,side,matrix,timestamp):
        raw=np.asarray(matrix,dtype=float)
        history=self.frames[side]
        if side not in self.last or timestamp-self.last[side]>.35 or timestamp<=self.last[side]:history.clear()
        if history and history[-1].shape!=raw.shape:history.clear()
        history.append(raw.copy());self.last[side]=timestamp
        return np.median(np.stack(history),axis=0).round(2).tolist()
