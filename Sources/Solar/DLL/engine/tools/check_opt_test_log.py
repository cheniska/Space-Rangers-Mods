"""Accept only the latest complete, per-run optimization test report."""
import argparse,json,re
from pathlib import Path
FEATURES=('CopyFromFast','CopyFrom','ArraySort','ArrayCreate','LinkAllLookup','ShipBinding','ScalarLogic')
def number(row,key):
 try:return int(row.get(key,'0'))
 except (TypeError,ValueError):return -1
def inspect(text):
 lines=text.splitlines();starts=[i for i,line in enumerate(lines)if 'SO_OPT_REPORT BEGIN session='in line]
 if not starts:return dict(status='NOT_RUN',reason='No test session found',features={})
 tail=lines[starts[-1]:];match=re.search(r'BEGIN session=(\d+)',tail[0])
 if not match:return dict(status='INCOMPLETE',reason='Truncated BEGIN',features={})
 session=match.group(1)
 rows={};end=None;issues=[]
 for line in tail[1:]:
  if 'SO_OPT_REPORT'not in line:continue
  if 'SO_OPT_REPORT ERROR 'in line:issues.append('Report error; no acceptance');continue
  fields=dict(re.findall(r'(\w+)=([^\s]+)',line))
  if fields.get('session')!=session:continue
  if 'ABORTED session='in line:issues.append('ABORTED')
  if 'feature'in fields:
   name=fields['feature']
   if name in rows:issues.append('Duplicate feature '+name)
   rows[name]=fields
  if 'SO_OPT_REPORT END 'in line:end=fields
 if end is None:issues.append('Missing END')
 for name in FEATURES:
  row=rows.get(name,{})
  if row.get('status')!='PASS':issues.append(name+': '+row.get('status','NOT_RUN'));continue
  if number(row,'compared')<=0 or row.get('different')!='0' or row.get('errors')!='0':issues.append(name+': invalid PASS counters')
  if name=='ScalarLogic'and(number(row,'and_compared')<=0 or number(row,'or_compared')<=0):issues.append('ScalarLogic: both operators must be compared')
 if end and(end.get('status')!='PASS'or end.get('native_pass')!='7/7'or end.get('script_errors')!='0'or end.get('marker')!='1'):
  issues.append('END is not an accepted run')
 failed=bool(end and(end.get('status')=='FAIL'or number(end,'script_errors')>0))
 failed=failed or any(row.get('status')=='FAIL'or number(row,'different')>0 or number(row,'errors')>0 for row in rows.values())
 return dict(status='FAIL'if failed else 'INCOMPLETE'if issues else 'PASS',session=session,features=rows,end=end,issues=issues)
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--log',type=Path,default=Path('E:/disasm2500/SolHook.log'));args=p.parse_args()
 if not args.log.is_file():print('NOT_RUN: log missing',args.log);return 2
 result=inspect(args.log.read_text('utf-8-sig',errors='replace'));print(json.dumps(result,ensure_ascii=False,indent=2))
 return 0 if result['status']=='PASS'else 1 if result['status']=='FAIL'else 2
if __name__=='__main__':raise SystemExit(main())
