from pathlib import Path
import json,re
r=Path(__file__).parent/'isolated'
def read(name):return [json.loads(x) for x in (r/name).read_text().splitlines()]
source=read('controller.jsonl')
target=read('receiver.jsonl')
def verify(source,target):
    assert len(source)==12 and len(target)==6
    byID={m['id']:m for m in target}
    assert len(byID)==6
    paths={p+'-'+x for p in ('mac','windows') for x in ('remote','local','stale')}
    paths.update('caps-'+s+'-'+t for s in ('true','false') for t in ('1','2'))
    paths.update(['lost-true','lost-false'])
    seen=[]
    for record in source:
        key=record['id']
        path=re.sub(r'-g\d+-n\d+$','',key)
        assert path in paths
        paths.remove(path)
        packet=byID.get(key)
        expected=path.endswith('remote') or path.startswith('caps-')
        assert bool(packet)==expected and record['sent']==int(expected)
        assert record['local']==int(path.endswith('local'))
        assert record['replyAccepted']==path.startswith('caps-')
        must_generate=expected or path.endswith('stale')
        assert bool(re.fullmatch(r'.+-g[1-9]\d*-n[1-9]\d*',key))==must_generate
        if must_generate:assert record.get('replayRejected') is True
        else:assert 'replayRejected' not in record
        if path.startswith(('caps-','lost-')):
            assert record['action']=='input'
            assert record['before']==record['after']==('true' in path)
        else:assert record['action']=='switch'
        if packet:
            assert record['action']==packet['action']
            if record['action']=='switch':
                assert packet['after']==packet['before']+1
            else:
                assert (packet['before'],packet['after'])==(('A','B') if path.endswith('-1') else ('B','A'))
            seen.append(key)
    assert not paths and seen==[x['id'] for x in target]
verify(source,target)
for case,fixture in [('missing',target[:-1]),('duplicate',[target[0],*target[:-1]]),('wrong action',[dict(target[0],action='input'),*target[1:]]),('no effect',[dict(target[0],after=target[0]['before']),*target[1:]])]:
    try:verify(source,fixture)
    except AssertionError: print('rejected',case)
    else:raise RuntimeError('false pass '+case)
print('12 paired scenarios, 6 separate-process simulated effects, 4 negative controls passed')
