"""只经匿名管道传入控制端样例。验证拒绝和退出后的原值，既不采集键盘也不改输入法。"""
from pathlib import Path
import subprocess
import sys

tree = Path(sys.argv[1]).resolve()
contract = Path(__file__).resolve().parents[2] / 'Tests' / 'ControllerContract' / 'frames.txt'
sender = tree / 'callbacks'
host = tree / 'UUFlowHost'
if sys.platform == 'win32':
    sender = sender.with_suffix('.exe')
    host = host.with_suffix('.exe')
first = subprocess.check_output([sender, '--host-frame'], timeout=5).replace(b'\r\n', b'\n')
rows = [line.split() for line in contract.read_bytes().splitlines()]
def frame(slot):
    return next(b' '.join(row[3:]) + b' \n' for row in rows if row[:3] == [b'1234', str(slot).encode(), b'1'])

if first != frame(0):
    raise RuntimeError('controller produced unexpected frame')
one = b'slot=1 input=B\n'
two = one + b'slot=2 input=A\n'
cases = [
    (first, 0, one), (first + frame(1), 0, two), (first * 2, 6, one),
    (first + frame(2), 6, one), (frame(1), 6, b''), (b'', 4, b''),
    (first[:-1], 5, b''), (first + b'junk', 5, one), (b'\x00' + first, 5, b''),
]
def verify(code, raw, expected, lines):
    actual = raw.replace(b'\r\n', b'\n')
    wanted = lines + b'restored=A applied=%d\n' % lines.count(b'slot=')
    if code != expected or actual != wanted:
        raise RuntimeError((code, actual, expected, wanted))

for payload, expected, lines in cases:
    result = subprocess.run([host, '--isolated'], input=payload, capture_output=True, timeout=4)
    verify(result.returncode, result.stdout, expected, lines)

for payload, lines in [(first, one), (first[:3], b'')]:
    with subprocess.Popen([host, '--isolated'], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
        try:
            child.stdin.write(payload)
            child.stdin.flush()
            child.wait(timeout=4)
            verify(child.returncode, child.stdout.read(), 8, lines)
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
print(f'{len(cases)} host pipe cases and 2 open-pipe timeouts passed')
