"""Session shoe tare from the direct serial insole stream. Call under the receiver lock."""
import json
import math
import uuid
from collections import deque
from pathlib import Path

from fsr_force import apply_cell_calibration
from fsr_zero import summarize_zero_round

LIFT_MAX_METHOD = "web_lift_cell_max"


def profile_catalog():
    result = {}
    for path in sorted((Path(__file__).resolve().parent.parent / "calibration").glob("*.json")):
        try:
            profile = json.loads(path.read_text(encoding="utf-8"))
            cells = profile["cells"]
            if (profile["version"] != 1 or profile["side"] not in ("left", "right")
                    or not isinstance(profile["id"], str) or not profile["id"]
                    or len(cells) != 12 or any(len(row) != 4 for row in cells)):
                continue
            apply_cell_calibration([[0.0]*4 for _ in range(12)], profile["side"], profile)
            result[path.name] = profile
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return result


def valid_matrix(matrix):
    return (isinstance(matrix, list) and len(matrix) == 12 and
            all(isinstance(row, list) and len(row) == 4 and
                all(type(v) in (int, float) and math.isfinite(v) and v >= 0 for v in row)
                for row in matrix))


class FootCalibration:
    def __init__(self, side):
        self.side = side
        self.samples = deque()
        self.source = None
        self.stream = None
        self.version = None
        self.tare = None

    def reset(self, source=None):
        self.source = source
        self.samples.clear()
        self.tare = None
        self.version = uuid.uuid4().hex
        self.stream = self.version

    def observe(self, source, timestamp, matrix):
        if self.source != source or (self.samples and not 0 <= timestamp-self.samples[-1][0] <= 0.5):
            self.reset(source)
        if not valid_matrix(matrix):
            self.reset()
            return False
        if self.samples and timestamp-self.samples[-1][0] > 0.15:
            self.samples.clear()
        self.samples.append((timestamp, matrix))
        while self.samples and timestamp-self.samples[0][0] > 1.0:
            self.samples.popleft()
        return True

    def ready(self, now):
        read_times = {t for t, _ in self.samples if 0 <= now-t <= 1.0}
        return (len(read_times) >= 5 and 0 <= now-self.samples[-1][0] < 0.5
                and self.samples[-1][0] - min(read_times) >= 0.65)

    def capture(self, now, session, version, profile=None):
        if version != self.version or not self.ready(now):
            raise ValueError("Luồng FSR đã đổi hoặc thiếu mẫu mới. Giữ chân nhấc ổn định rồi thử lại.")
        matrices = [m for t, m in self.samples if 0 <= now-t <= 1.0]
        if profile:
            if profile["side"] != self.side:
                raise ValueError("Hồ sơ không phù hợp với luồng lót hiện tại.")
            matrices = [apply_cell_calibration(m, self.side, profile) for m in matrices]
        fit = summarize_zero_round(matrices)
        if not fit["accepted"]:
            raise ValueError("Chân chưa ổn định. Giữ chân nhấc khỏi sàn rồi lấy lại zero.")
        # Peaks in different cells can occur in different frames of the lift.
        baseline = [
            [max(frame[row][column] for frame in matrices) for column in range(4)]
            for row in range(12)
        ]
        self.version = uuid.uuid4().hex
        self.tare = dict(session=session, profile=profile, baseline=baseline, noise=fit["noise"])

    def apply(self, matrix, context, recording_session=None):
        tare = self.tare
        if not tare or (recording_session is not None and tare["session"] != recording_session):
            return None
        profile = tare["profile"]
        if profile:
            matrix = apply_cell_calibration(matrix, self.side, profile)
            context.update(calibrationId=profile["id"], calibrationStatus=profile.get("status"),
                           calibratedCells=[4*r+c+1 for r,row in enumerate(profile["cells"])
                                            for c,cell in enumerate(row) if cell is not None])
        context.update(zeroApplied=True, zeroCollecting=False, zeroMethod=LIFT_MAX_METHOD,
                       zeroRevision=self.version, zeroSessionId=tare["session"],
                       zeroNoise=tare["noise"], zeroBaseline=tare["baseline"])
        return [[v-b if v-b > n else 0.0 for v,b,n in zip(row,base,noise)]
                for row,base,noise in zip(matrix,tare["baseline"],tare["noise"])]
