from verify import source, target, verify
for stem in ('mac-stale','windows-stale'):
    invalid=[dict(id=stem,action='switch',local=0,sent=0,replyAccepted=False) if x['id'].startswith(stem) else x for x in source]
    try:verify(invalid,target)
    except AssertionError: print('rejected suppressed stale request',stem)
    else:raise RuntimeError('stale request never generated: '+stem)
