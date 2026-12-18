"""Install the shared Windows RTMPose runtime and the Scan model weights."""

import hashlib
from importlib.metadata import distributions
from pathlib import Path
import subprocess
import sys
from tempfile import NamedTemporaryFile
from urllib.request import urlopen


CACHE = Path(__file__).resolve().parents[1] / '.tmp'
BASE_URL = 'https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/'
ARCHIVES = {
    'detector': ('yolox_m_8xb8-300e_humanart-c2c7a14a.zip',
                 'a000224fd8ba283202bc62d4a5fcdfe353adb9f468777dbac1ea2ada2093adde'),
    'pose-x': ('rtmpose-x_simcc-body7_pt-body7-halpe26_700e-384x288-7fb6e239_20230606.zip',
               '0c33d9ba030e7011686e6a7f48fd85df383378216f2f5765ae389c1828685e68'),
}


def install():
    runtime = CACHE / 'camera-pose-gpu'
    installed = {d.metadata['Name'].lower(): d.version for d in distributions(path=[str(runtime)])}
    pip = [sys.executable, '-m', 'pip', 'install', '--upgrade', '--target', str(runtime)]
    if installed.get('onnxruntime-directml') != '1.23.0' or installed.get('tqdm') != '4.67.1':
        subprocess.run([*pip, 'onnxruntime-directml==1.23.0', 'tqdm==4.67.1'], check=True)
    if installed.get('rtmlib') != '0.0.15':
        subprocess.run([*pip, '--no-deps', 'rtmlib==0.0.15'], check=True)
    directory = CACHE / 'camera-pose-models'
    directory.mkdir(parents=True, exist_ok=True)
    for name, (filename, digest) in ARCHIVES.items():
        archive = directory / (name + '.zip')
        if (directory / (name + '.onnx')).is_file():
            continue
        if archive.is_file():
            with archive.open('rb') as src:
                checksum = hashlib.sha256()
                for chunk in iter(lambda: src.read(1024 * 1024), b''):
                    checksum.update(chunk)
            if checksum.hexdigest() == digest:
                continue
        with NamedTemporaryFile(dir=directory, delete=False) as tmp:
            path = Path(tmp.name)
        try:
            print(f'Downloading {filename}', flush=True)
            with urlopen(BASE_URL + filename, timeout=120) as src, path.open('wb') as dst:
                checksum = hashlib.sha256()
                for chunk in iter(lambda: src.read(1024 * 1024), b''):
                    dst.write(chunk)
                    checksum.update(chunk)
            if checksum.hexdigest() != digest:
                raise ValueError(f'Unexpected SHA-256 for {filename}')
            path.replace(archive)
        finally:
            path.unlink(missing_ok=True)
    print('RTMPose-x ready.')


if __name__ == '__main__':
    install()
