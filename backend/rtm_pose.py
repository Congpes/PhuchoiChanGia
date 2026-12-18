"""RTMPose inference shared by the web backend and Camera Pose Lab."""

import ctypes as ct
import math
import shutil
import sys
from pathlib import Path
from threading import Lock
from tempfile import NamedTemporaryFile
from types import SimpleNamespace
from uuid import UUID
from zipfile import ZipFile, is_zipfile

import cv2
import numpy as np
from mediapipe.framework.formats.landmark_pb2 import NormalizedLandmarkList


LAB_CACHE = Path(__file__).resolve().parents[1] / '.tmp'
POSE_MODEL_NAME = 'RTMPose-x Halpe26'
GPU_RUNTIME = LAB_CACHE / 'camera-pose-gpu'
CUDA_RUNTIME = LAB_CACHE / 'camera-pose-runtime'
# MediaPipe-compatible Scan points. The nose is a fallback cue for facing direction.
HALPE_TO_SCAN = {0: 0, 5: 11, 6: 12, 11: 23, 12: 24, 13: 25, 14: 26,
                 15: 27, 16: 28, 24: 29, 25: 30, 20: 31, 21: 32}
HALPE_MIRROR_PAIRS = ((5, 6), (11, 12), (13, 14), (15, 16), (24, 25), (20, 21))
ANGLE_KEYPOINTS = tuple(index for pair in HALPE_MIRROR_PAIRS[:4] for index in pair)


def recover_weak_points(points, scores, mirrored, mirror_scores, width, height, box_height):
    """Use the second observation only when both passes agree on its position."""
    recovered = 0
    tolerance = .025 * box_height
    for pair in HALPE_MIRROR_PAIRS:
        for target, source in (pair, pair[::-1]):
            if not (.45 <= scores[target] < .70 <= mirror_scores[source]):
                continue
            x, y = width - 1 - mirrored[source][0], mirrored[source][1]
            if (0 <= x < width and 0 <= y < height
                    and math.dist(points[target], (x, y)) <= tolerance):
                points[target] = x, y
                scores[target] = mirror_scores[source]
                recovered += 1
    return recovered


def installed_gpu_runtime():
    return next((path for path in (GPU_RUNTIME, CUDA_RUNTIME)
                 if all((path / name / '__init__.py').is_file()
                        for name in ('onnxruntime', 'rtmlib', 'tqdm'))), None)


def scan_landmarks(points, scores, width, height):
    landmarks = NormalizedLandmarkList()
    for _ in range(33):
        landmarks.landmark.add(x=-1.0, y=-1.0, visibility=0.0)
    for source, target in HALPE_TO_SCAN.items():
        x, y = map(float, points[source])
        score = float(scores[source])
        if all(map(math.isfinite, (x, y, score))):
            point = landmarks.landmark[target]
            point.x, point.y = x / width, y / height
            point.visibility = max(0.0, min(1.0, score))
    return landmarks


def local_model(name):
    directory = LAB_CACHE / 'camera-pose-models'
    target = directory / f'{name}.onnx'
    archive_path = directory / f'{name}.zip'
    if not target.is_file() and is_zipfile(archive_path):
        with ZipFile(archive_path) as archive:
            member, = [item for item in archive.namelist() if item.endswith('/end2end.onnx')]
            with NamedTemporaryFile(dir=directory, delete=False) as temp:
                scratch = Path(temp.name)
            try:
                with archive.open(member) as src, scratch.open('wb') as dst:
                    shutil.copyfileobj(src, dst)
                scratch.replace(target)
            finally:
                scratch.unlink(missing_ok=True)
    return str(target) if target.is_file() else None


def nvidia_adapter():
    """Resolve DirectML's device index by DXGI vendor, even on hybrid laptops."""
    class AdapterDesc(ct.Structure):
        _fields_ = [('name', ct.c_wchar * 128), ('vendor', ct.c_uint),
                    ('device', ct.c_uint), ('subsystem', ct.c_uint), ('revision', ct.c_uint),
                    ('video_memory', ct.c_size_t), ('system_memory', ct.c_size_t),
                    ('shared_memory', ct.c_size_t), ('luid', ct.c_uint * 2)]

    def method(obj, slot, result, *args):
        table = ct.cast(obj, ct.POINTER(ct.POINTER(ct.c_void_p)))[0]
        return ct.WINFUNCTYPE(result, ct.c_void_p, *args)(table[slot])

    factory = ct.c_void_p()
    iid = (ct.c_ubyte * 16).from_buffer_copy(UUID('7b7166ec-21c7-44ae-b21a-c9ae321ae369').bytes_le)
    if ct.windll.dxgi.CreateDXGIFactory(iid, ct.byref(factory)) != 0:
        raise RuntimeError('Windows không mở được danh sách GPU DXGI.')
    try:
        index = 0
        while True:
            adapter = ct.c_void_p()
            # IDXGIFactory::EnumAdapters and IDXGIAdapter::GetDesc.
            if method(factory, 7, ct.c_long, ct.c_uint, ct.POINTER(ct.c_void_p))(
                    factory, index, ct.byref(adapter)) != 0:
                break
            try:
                desc = AdapterDesc()
                result = method(adapter, 8, ct.c_long, ct.POINTER(AdapterDesc))(adapter, ct.byref(desc))
                if result == 0 and desc.vendor == 0x10DE:
                    return index, desc.name
            finally:
                method(adapter, 2, ct.c_ulong)(adapter)
            index += 1
    finally:
        method(factory, 2, ct.c_ulong)(factory)
    raise RuntimeError('Không tìm thấy card NVIDIA trong Windows.')


def gpu_session_factory():
    runtime_path = installed_gpu_runtime()
    if runtime_path is None:
        raise RuntimeError('Thiếu môi trường GPU. Chạy chay_backend.bat setup-rtm.')
    runtime = str(runtime_path)
    if runtime not in sys.path:
        sys.path.append(runtime)
    import onnxruntime as ort

    options = ort.SessionOptions()
    options.log_severity_level = 3
    if runtime_path == GPU_RUNTIME:
        index, adapter_name = nvidia_adapter()
        provider = 'DmlExecutionProvider'
        provider_options = {'device_id': index}
        options.enable_mem_pattern = False
        options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        device_label = f'DirectML · {adapter_name}'
    else:
        ort.preload_dlls(directory='')
        provider = 'CUDAExecutionProvider'
        provider_options = {}
        device_label = 'CUDA · NVIDIA'
    if provider not in ort.get_available_providers():
        raise RuntimeError('ONNX Runtime chưa có trình chạy GPU. Chạy chay_backend.bat setup-rtm.')

    def open_session(model_path):
        session = ort.InferenceSession(str(model_path), options, providers=[(provider, provider_options)])
        if session.get_providers()[0] != provider:
            raise RuntimeError(f'Model chưa chạy được trên {device_label}. Kiểm tra driver và runtime.')
        session.disable_fallback()
        return session

    return open_session, device_label


class RtmPose:
    def __init__(self, variant='m'):
        if variant not in ('m', 'x'):
            raise ValueError('RTMPose variant must be m or x')
        open_session, self.device_label = gpu_session_factory()
        from rtmlib import BodyWithFeet

        pose_name, pose_size = ('pose-x', (288, 384)) if variant == 'x' else ('pose', (192, 256))
        detector_path = local_model('detector')
        pose_path = local_model(pose_name)
        if variant == 'x' and (pose_path is None or detector_path is None):
            raise RuntimeError('Thiếu trọng số RTMPose-x hoặc YOLOX. Chạy chay_backend.bat setup-rtm.')
        self.model = BodyWithFeet(mode='balanced', backend='onnxruntime', device='cpu',
                                  det=detector_path, pose=pose_path,
                                  pose_input_size=pose_size)
        self.refine_weak = variant == 'x'
        for tool in (self.model.det_model, self.model.pose_model):
            tool.session = open_session(tool.onnx_model)
        # DirectML permits only one Run at a time on a shared session.
        self.run_lock = Lock()

    def process(self, rgb):
        frame = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
        height, width = frame.shape[:2]
        recovered = 0
        with self.run_lock:
            boxes = self.model.det_model(frame)
            if not len(boxes):
                return SimpleNamespace(pose_landmarks=None)
            # The lab scans one person. Start with the largest detected subject.
            person = max(boxes, key=lambda box: (box[2]-box[0]) * (box[3]-box[1]))
            # The exported pose checkpoints normalize RGB channels; YOLOX above uses BGR.
            points, scores = self.model.pose_model(rgb, bboxes=[person])
            angle_scores = scores[0, list(ANGLE_KEYPOINTS)]
            if self.refine_weak and np.any((angle_scores >= .45) & (angle_scores < .70)):
                x0, y0, x1, y1 = person
                mirrored_box = [width - 1 - x1, y0, width - 1 - x0, y1]
                reflected, reflected_scores = self.model.pose_model(cv2.flip(rgb, 1), bboxes=[mirrored_box])
                recovered = recover_weak_points(points[0], scores[0], reflected[0], reflected_scores[0],
                                                width, height, y1 - y0)
        return SimpleNamespace(pose_landmarks=scan_landmarks(points[0], scores[0], width, height),
                               use_model_coordinates=self.refine_weak,
                               recovered_landmarks=recovered)

    def close(self):
        # Stateless GPU sessions are shared by both Scan workers until Stop.
        pass
