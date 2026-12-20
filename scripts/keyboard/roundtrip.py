import sys,json
from pathlib import Path
from unittest.mock import patch
from contextlib import ExitStack
root=Path(sys.argv[1])
src=Path(sys.argv[2]).resolve()
sys.path.insert(0,str(src))
import auto
assert Path(auto.__file__).resolve()==(src/'auto.py').resolve()
cases=[line.split() for line in (root/'frames.txt').read_text().splitlines()]
assert len(cases)==12
out=root/'wire'
calls=[]
state=[False,0]
def switch(mode):
    calls.append(mode)
    state[:]=[mode in ('windows','mac'),state[1]+1]
i=0
class Finished(Exception): pass
def step():
    global tag,now
    tag,_,_,stamp=cases[i]
    now=float(stamp)
    auto.UUFLOW=out/(tag+'.json')
def done(_):
    global i
    data=(out/'status.json').read_bytes()
    report=json.loads(data)
    assert 'controller_name' not in report
    assert auto.matches(report,auto.resolve_selection('TEST',now),now),tag
    mode='off' if tag=='expired' else cases[i][1]
    assert report['mode']==mode and report['applied'],tag
    assert (report['state_reason']=='held')==(tag=='held'),tag
    (out/(tag+'.report.json')).write_bytes(data)
    print(tag,report['mode'],report['state_reason'],report['selection_updated_at'])
    i+=1
    if i==len(cases):raise Finished()
    step()
with ExitStack() as stack:
    for attr,val in dict(STATE=out,SELECTION=out/'manual-state.json',UUFLOW=out/'state.json',
                         boot_identity=lambda:'TEST', boot_time=lambda:1, snapshot=lambda:tuple(state),
                         apply=switch,run=lambda *a,**kw:sys.exit('unexpected external call')).items():
        stack.enter_context(patch.object(auto,attr,val))
    step()
    # 使用原 CLI 的锁、写入与等待链。只在临时目录执行一次助手，再回读当前请求。
    with patch.object(auto.time,'time',lambda:now):
        original = auto.wait_for_applied
        def wait(choice):
            auto.keeper(once=True)
            return original(choice, timeout=1)
        with patch.object(auto, 'wait_for_applied', wait):
            for policy in ('off', 'auto', 'mobile', 'mac', 'windows', 'off', 'auto'):
                auto.command(policy)
                assert auto.read_selection(current_boot='TEST')['mode']==policy
                assert calls[-1] == ('windows' if policy=='auto' else policy)
            assert auto.resolve_selection('TEST')['source']=='uuflow'
        calls.clear()
    with patch.object(auto.time,'time',lambda:now),patch.object(auto.time,'sleep',done):
        try:auto.keeper()
        except Finished:pass
assert calls==['windows','mac','windows','off','windows','off','windows'],calls
print('switches',calls)
