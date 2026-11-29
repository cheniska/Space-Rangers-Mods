"""Read-only comparison of complete automatic v4 fixed-save load benchmarks."""
import argparse,json,re,statistics
from pathlib import Path
FEATURES=('CopyFromFast','CopyFrom','ArraySort','ArrayCreate','LinkAllLookup','ScalarLogic','ShipBinding')

def fields(line):return dict(re.findall(r'(\w+)=([^\s]+)',line))
def read_run(text):
    lines=text.splitlines()
    starts=[i for i,line in enumerate(lines) if 'SCRIPT_BENCH BEGIN version=4 ' in line]
    if not starts:raise ValueError('No fixed-save v4 BEGIN')
    tail=lines[starts[-1]:];begin=fields(tail[0]);cfg=None;end=None;complete=None;rows={}
    for line in tail[1:]:
        if 'SCRIPT_BENCH INVALID' in line or 'SCRIPT_BENCH ASSERT_FAIL' in line:raise ValueError('Benchmark assertion or configuration failure')
        if 'SCRIPT_BENCH CONFIG ' in line:
            if cfg is not None:raise ValueError('Duplicate CONFIG')
            cfg=fields(line)
        elif 'SCRIPT_BENCH ROW ' in line:
            row=fields(line);key=(row['feature'],int(row['sample']))
            if key in rows:raise ValueError('Duplicate sample')
            rows[key]=row
        elif 'SCRIPT_BENCH COMPLETE ' in line:complete=fields(line)
        elif 'SCRIPT_BENCH END ' in line:end=fields(line)
    if not cfg or not complete or not end:raise ValueError('Incomplete run')
    if begin.get('payload') is None or begin.get('run')!=end.get('run'):raise ValueError('Missing payload identity or mismatched END')
    if begin.get('trigger')!='load' or not re.fullmatch('[0-9a-f]{64}',begin.get('world','')):raise ValueError('Missing fixed-save identity/load trigger')
    if end.get('errors')!='0' or complete.get('errors')!='0':raise ValueError('Nonzero errors')
    if cfg.get('smoke')!='0' or complete.get('warmup')!='1':raise ValueError('Smoke run or missing warmup')
    if complete.get('clock')!='GetTickCount':raise ValueError('Unknown clock')
    repeats=int(cfg['repeats']);modes=[int(x) for x in cfg['modes'].split(',')]
    if repeats<3 or int(complete['samples'])!=repeats:raise ValueError('At least three complete samples required')
    if len(modes)!=7 or any(x not in(0,1)for x in modes):raise ValueError('Only native modes 0/1 may be timed')
    if set(rows)!={(f,n)for f in FEATURES for n in range(1,repeats+1)}:raise ValueError('Missing/extra feature samples')
    for f,mode in zip(FEATURES,modes):
        invariant=None
        for n in range(1,repeats+1):
            row=rows[f,n]
            if row.get('errors')!='0' or row['checksum']!=row['expected'] or int(row['mode'])!=mode:raise ValueError('Invalid sample '+f)
            if int(row['ops'])<=0 or int(row['ms'])<0:raise ValueError('Invalid count/time')
            current=(row['ops'],row['checksum'],row['expected'])
            if invariant is not None and invariant!=current:raise ValueError('Workload changed between samples')
            invariant=current
    return dict(begin=begin,config=cfg,modes=modes,rows=rows,repeats=repeats)

def compare(before,after):
    if before['begin']['payload']!=after['begin']['payload']:raise ValueError('Different benchmark payloads')
    if before['begin']['world']!=after['begin']['world'] or before['begin'].get('turn')!=after['begin'].get('turn'):raise ValueError('Different reference save/turn')
    if before['config']!={**after['config'],'modes':before['config']['modes']}:raise ValueError('Different workload configurations')
    if any(before['modes']) or not any(after['modes']):raise ValueError('Expected baseline all 0, candidate with enabled optimizations')
    enabled=[f for f,m in zip(FEATURES,after['modes'])if m]
    result=[]
    for f in FEATURES:
        a=[int(before['rows'][f,n]['ms'])for n in range(1,before['repeats']+1)]
        b=[int(after['rows'][f,n]['ms'])for n in range(1,after['repeats']+1)]
        ra=before['rows'][f,1];rb=after['rows'][f,1]
        if any(ra[k]!=rb[k]for k in('ops','checksum','expected')):raise ValueError('Different operation counts or results: '+f)
        ma=statistics.median(a);mb=statistics.median(b);usable=min(a+b)>=100
        result.append(dict(feature=f,before_ms=ma,after_ms=mb,operations=int(ra['ops']),
                           speedup=ma/mb if usable else None,quality='OK'if usable else'SHORT',before_samples=a,after_samples=b))
    return dict(status='PASS',comparison='isolated'if len(enabled)==1 else'combined',enabled=enabled,rows=result)

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--before',type=Path,required=True);p.add_argument('--after',type=Path,required=True);p.add_argument('--json',action='store_true');args=p.parse_args()
    try:result=compare(*(read_run(path.read_text('utf-8-sig',errors='replace'))for path in(args.before,args.after)))
    except (ValueError,KeyError)as e:print('NOT_COMPARABLE:',e);return 2
    if args.json:print(json.dumps(result,ensure_ascii=False,indent=2))
    else:
        print('Comparison:',result['comparison'],'enabled:',', '.join(result['enabled']))
        print('| Workload | Original ms | Candidate ms | Speedup |')
        print('|---|---:|---:|---:|')
        for r in result['rows']:
            ratio=f"{r['speedup']:.2f}x"if r['speedup']is not None else'SHORT: insufficient timer resolution'
            print(f"| {r['feature']} | {r['before_ms']} | {r['after_ms']} | {ratio} |")
    return 0
if __name__=='__main__':raise SystemExit(main())
