"""独立编译本次源，运行双进程正例、故障注入及恢复。只在临时目录交换合成结果。"""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile

base = Path(__file__).resolve().parent
core = base.parents[1] / 'Sources/ControllerCore'
if not __debug__:
    raise SystemExit('assertions required')
with tempfile.TemporaryDirectory(prefix="controller-") as tmp:
    root = Path(tmp)
    for name in ('verify.py', 'negative.py', 'receiver.py'):
        shutil.copyfile(base / name, root / name)
    obj = root / ('core.obj' if os.name == 'nt' else 'core.o')
    exe = root / ('sender.exe' if os.name == 'nt' else 'sender')
    subprocess.run(['swiftc', '-wmo', '-parse-as-library', '-module-name', 'ControllerCore',
                    '-emit-module', '-emit-module-path', root / 'ControllerCore.swiftmodule',
                    '-emit-object', *sorted(core.glob('*.swift')), '-o', obj], check=True, timeout=90)
    subprocess.run(['swiftc', base / 'sender.swift', '-I', root, obj, '-o', exe], check=True, timeout=90)
    for scenario in ('eof', 'mismatch', 'badvalue', 'timeout', 'normal'):
        subprocess.run([sys.executable, '-I', root / 'receiver.py', scenario], check=True, timeout=12)
    subprocess.run([sys.executable, '-E', '-B', root / 'negative.py'], check=True, timeout=8)
    print('recovery after interruption passed')
