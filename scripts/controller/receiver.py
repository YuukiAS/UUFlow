from pathlib import Path
import json
import os
import subprocess
import sys

root = Path(__file__).parent
mode = sys.argv[1]
out = root / ('isolated' if mode == 'normal' else mode)
out.mkdir()
state = {'input': 'A', 'switch': 0}
exe = root / ('sender.exe' if os.name == 'nt' else 'sender')
with subprocess.Popen([exe, out], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
    try:
        with (out / 'receiver.jsonl').open('x') as f:
            for line in p.stdout:
                msg = json.loads(line)
                if set(msg) != {'id', 'action'}:
                    raise ValueError('unknown schema')
                if mode == 'eof':
                    p.stdin.close()
                    break
                if mode == 'mismatch':
                    print('{"id":"stale","value":"switched"}', file=p.stdin, flush=True)
                    break
                if mode == 'timeout':
                    try:
                        p.wait(timeout=0.25)
                    except subprocess.TimeoutExpired:
                        p.kill()
                        p.wait(timeout=2)
                        break
                    raise RuntimeError('did not wait for acknowledgement')
                action = msg['action']
                before = state[action]
                if action == 'input':
                    state[action] = 'B' if before == 'A' else 'A'
                    value = state[action]
                elif action == 'switch':
                    state[action] += 1
                    value = 'switched'
                else:
                    raise ValueError(action)
                print(json.dumps(dict(id=msg['id'], action=action, before=before, after=state[action])),
                      file=f, flush=True)
                if mode == 'badvalue' and action == 'input':
                    value = 'C'
                print(json.dumps(dict(id=msg['id'], value=value)), file=p.stdin, flush=True)
        result = p.wait(timeout=4)
        if mode == 'normal':
            assert result == 0 and state == {'input': 'A', 'switch': 2}
        else:
            assert result == {'eof': 10, 'mismatch': 11, 'badvalue': 12}.get(mode, result) and result != 0
            assert not (out / 'controller.jsonl').exists()
        print(mode, state)
    finally:
        if p.poll() is None:
            p.kill()
