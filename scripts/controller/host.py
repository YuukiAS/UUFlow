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

# 四次后即使发送端没关管道，接收端也不应再等第五次。
for flag, original, action, line in [
    ('--isolated', b'A', b'1', b'slot=%d input=%c\n'),
    ('--workspace', b'1', b'0', b'slot=%d window=%c\n'),
]:
    payload = b''.join(frame(i, action) for i in range(4))
    lines = b''.join(line % (i, original[0] + i % 2) for i in range(1, 5))
    with subprocess.Popen([host, flag], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
        try:
            child.stdin.write(payload)
            child.stdin.flush()
            child.wait(timeout=4)
            verify(child.returncode, child.stdout.read(), 0, lines, original)
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
    print(f'{flag} 4 slots restored with sender still open')

for mode, size in [
    ('--workspace', value) for value in (
        '0x1080', '1080x0', '1x65535', '65535x1', '65536x65536', '1920X1080',
        '1920x', 'x1080', '1920x1080x', '1920xx1080', '+1x1', '1x-1', '1x 2',
        '4294967297x2', '2x18446744073709551617', '1x2\n', '',
    )
] + [('--isolated', '2560x1600')]:
    result = subprocess.run([host, mode, size], input=switch, capture_output=True, timeout=4)
    if result.returncode != 2 or result.stdout:
        raise RuntimeError((mode, size, result.returncode, result.stdout))

for size, area in [('1920x1080', b'960x540+0+50'), ('1600x2560', b'400x640+280+0'),
                   ('65535x65535', b'640x640+160+0')]:
    for payload, expected in [(switch, 0), (switch * 2, 6), (switch + switch[:3], 5)]:
        result = subprocess.run([host, '--workspace', size], input=payload, capture_output=True, timeout=4)
        verify(result.returncode, result.stdout, expected, b'area=' + area + b'\n' + second, b'1')
print('workspace sizes: 18 argument rejections, 9 first-window restorations passed')
