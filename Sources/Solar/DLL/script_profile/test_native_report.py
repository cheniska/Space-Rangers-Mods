from pathlib import Path
from report_v2 import parse_log
text=(Path(__file__).resolve().parent/'out/native_report_test.log').read_text(encoding='utf-8-sig')
days,windows=parse_log(text)
assert len(windows)==1 and windows[0].get('complete')
kinds={r['kind'] for r in windows[0]['rows']}
assert {'FindName','Evaluate','TurnJob'}<=kinds,kinds
assert all(r['inclusive_ms']>=r['own_ms']>=0 for r in windows[0]['rows'])
assert windows[0]['jobs']
assert all({'start_turn','end_turn','start_qpc','end_qpc','thread'}<=job.keys() for job in windows[0]['jobs'])
stars=[r for r in windows[0]['rows'] if r['kind']=='Star']
assert len(stars)==2,stars
outside=next(r for r in stars if r['label'].startswith('outside: '))
inside=next(r for r in stars if r['label'].startswith('turn: '))
assert (outside['ships'],outside['missiles'])==(5,2),stars
assert inside['script_calls']==1 and inside['script_own_ms']>0,stars
assert inside['stage_markers']==1 and inside['stage_covered_ms']>=0,stars
assert {r['stage'] for r in windows[0]['stages']}=={0,1},windows[0]['stages']
assert any(r['kind']=='ShipNextDay' and 'SyntheticStar | Ship.ShipNextDay' in r['label'] for r in windows[0]['rows'])
assert any(r['kind']=='StarScript' and 'Script.Mod_Test' in r['label'] for r in windows[0]['rows'])
print('PASS real native log -> report parser, all intervals valid')
