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
def frame(slot, action=b'1'):
    return next(b' '.join(row[3:]) + b' \n' for row in rows if row[:3] == [b'1234', str(slot).encode(), action])

if first != frame(0):
    raise RuntimeError('controller produced unexpected frame')
one = b'slot=1 input=B\n'
two = one + b'slot=2 input=A\n'
cases = [
    (first, 0, one), (first + frame(1), 0, two), (first * 2, 6, one),
    (first + frame(2), 6, one), (frame(1), 6, b''), (b'', 4, b''),
    (first[:-1], 5, b''), (first + b'junk', 5, one), (b'\x00' + first, 5, b''),
]
switch = frame(0, b'0')
second = b'slot=1 window=2\n'
workspace = [
    (switch, 0, second), (switch * 2, 6, second), (switch + first, 6, second),
    (switch + frame(1, b'0')[:12], 5, second), (first, 6, b''), (b'', 4, b''),
    (switch + frame(1), 6, second), (switch + frame(2, b'0'), 6, second),
]

def verify(code, raw, expected, lines, original):
    actual = raw.replace(b'\r\n', b'\n')
    wanted = lines + b'restored=%s applied=%d\n' % (original, lines.count(b'slot='))
    if code != expected or actual != wanted:
        raise RuntimeError((code, actual, expected, wanted))

for flag, original, samples, stalls in [
    ('--isolated', b'A', cases, [(first, one), (first[:3], b'')]),
    ('--workspace', b'1', workspace, [(switch, second), (switch + switch[:3], second)]),
]:
    for payload, expected, lines in samples:
        result = subprocess.run([host, flag], input=payload, capture_output=True, timeout=4)
        verify(result.returncode, result.stdout, expected, lines, original)
    for payload, lines in stalls:
        with subprocess.Popen([host, flag], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            try:
                child.stdin.write(payload)
                child.stdin.flush()
                child.wait(timeout=4)
                verify(child.returncode, child.stdout.read(), 8, lines, original)
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()
    print(f'{flag} {len(samples)} pipe cases and {len(stalls)} open-pipe timeouts passed')
