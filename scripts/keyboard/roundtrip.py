import io,json,sys
from pathlib import Path
from unittest.mock import patch
from contextlib import ExitStack,redirect_stdout
root=Path(sys.argv[1])
src=Path(sys.argv[2]).resolve()
sys.path.insert(0,str(src))
import auto
sys.path.insert(0,str(Path(__file__).resolve().parent))
import observe
from observe import sample
assert Path(auto.__file__).resolve()==(src/'auto.py').resolve()
cases=[line.split() for line in (root/'frames.txt').read_text().splitlines()]
assert len(cases)==20
assert [row[0] for row in cases][-5:]==['resumed','tablet','phone','back','closed']
out=root/'wire'
aliases={'A':'pc','D':'tablet','E':'phone'}
calls=[]
state=[False,0]
def switch(mode, confirm=None):
    if confirm:
        assert confirm()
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
    wire=json.loads(auto.UUFLOW.read_bytes())
    assert auto.UUFLOW.name==tag+'.json'
    assert auto.STATE.name=='wire'
    assert wire['schema_version']==2 and wire['request_order']>0
    assert wire['request_order'] <= wire['heartbeat_uptime_ns'] <= auto.time.monotonic_ns()
    assert report['uuflow_schema']==2 and report['request_id']==wire['request_id']
    assert auto.matches(report,auto.resolve_selection('TEST',now),now),tag
    mode='off' if tag=='expired' else cases[i][1]
    assert report['mode']==mode and report['applied'],tag
    assert (report['state_reason']=='held')==(tag=='held'),tag
    expected={'resumed':'pc','tablet':'tablet','phone':'phone','back':'pc','closed':'ended'}
    if tag in expected or tag in ('samePC', 'afterClock'):
        assert sample(auto,aliases,'TEST',now)==(expected.get(tag,'pc'),wire['request_order']),tag
    if tag in ('samePC','sameMac','afterClock','backClock'):
        assert wire['request_order']>json.loads((out/(cases[i-1][0]+'.json')).read_bytes())['request_order']
    if tag in ('held','expired','mac'):
        assert sample(auto,aliases,'TEST',now)[0] not in ('pc','tablet','phone','ended'),tag
    if tag in ('tablet','phone'):
        assert len(calls)==12 and calls[-1]=='off',tag
    if tag=='phone':
        previous=json.loads((out/'tablet.report.json').read_bytes())
        assert previous['mode']==report['mode']=='off'
        assert previous['selection_updated_at'] < report['selection_updated_at']
        assert not auto.matches(previous,auto.resolve_selection('TEST',now),now)
        stale=dict(report,selection_updated_at=previous['selection_updated_at'])
        assert not auto.matches(stale,auto.resolve_selection('TEST',now),now)
        (out/'stale.report.json').write_text(json.dumps(stale))
        # 两次独立读到的设备相同，仍须确认助手核对的是这一条请求。
        with patch('observe.read_state',return_value=json.loads((out/'tablet.json').read_bytes())):
            assert sample(auto,aliases,'TEST',now)[0]=='changing'
        for wrong in (previous,stale,dict(report,policy_at=now-999),dict(report,applied=False),
                      dict(report,source='manual_keeper'),dict(report,checked_at=now+1),
                      dict(report,mode='windows'),dict(report,boot_id='old'),dict(report,uuflow_schema=True)):
            auto.write_status(wrong)
            assert sample(auto,aliases,'TEST',now)[0]!='phone'
        auto.write_status(report)
    (out/(tag+'.report.json')).write_bytes(data)
    print(tag,report['mode'],report['state_reason'],report['selection_updated_at'])
    i+=1
    if i==len(cases):raise Finished()
    step()
assert auto.UUFLOW.name=='uu-keyboard-state-v2.json'
with ExitStack() as stack:
    for attr,val in dict(STATE=out,SELECTION=out/'manual-state.json',UUFLOW=out/'state.json',
                         boot_identity=lambda:'TEST', boot_time=lambda:1,
                         snapshot=lambda:(state[0], ('core', 'gui'), state[1]),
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
assert calls==['windows','mac','windows','mac','windows','mac','windows','off','windows','off','windows','off','windows','off'],calls
print('switches',calls)

# 合成恢复、同档换手和乱序输入，直接核对观察程序的脱敏输出。
sequence = [('pc',13),('pc',13),('unconfirmed',None),('pc',13),('tablet',35),('phone',36),
            ('tablet',35),('pc',37),('ended',38)]
lines=io.StringIO()
with patch.object(observe,'sample',side_effect=sequence), \
     patch.object(observe,'time') as clock, redirect_stdout(lines):
    clock.monotonic.side_effect=lambda: 1801 if clock.sleep.call_count>=len(sequence) else clock.sleep.call_count
    observe.watch(auto,aliases,'TEST')
rows=[json.loads(line) for line in lines.getvalue().splitlines()]
assert all(set(row)=={'elapsed_ms','observation','request'} for row in rows)
assert [row['request'] for row in rows]==[1,None,1,2,3,None,4,5]
assert [row['observation'] for row in rows]==['pc','unconfirmed','pc','tablet','phone','out_of_order','pc','ended']
print('observer sequence and privacy fields passed')
