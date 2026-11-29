"""Link the verified machine stage markers to their original Pascal source lines."""
from pathlib import Path
import json
import re

HERE = Path(__file__).resolve().parent
SOURCE = Path('E:/Mods/Space rangers/GAMESOURCE/SpaceRangersHD_decomp/source/game/aGalaxy.pas')
sites = json.loads((HERE / 'stage_sites.json').read_text(encoding='utf-8'))['sites']
lines = SOURCE.read_text(encoding='utf-8', errors='replace').splitlines()
found = {}
for line_number in range(11218, 13900):
    match = re.search(r'\bStage\s*:=\s*(\d+)\s*;', lines[line_number - 1])
    if not match:
        continue
    stage = int(match[1])
    context = ''
    for candidate in lines[line_number:line_number + 8]:
        candidate = candidate.strip()
        if candidate and candidate not in {'begin', 'end;', ';'} and not candidate.startswith('//'):
            context = candidate[:140]
            break
    if stage in found:
        raise RuntimeError(f'duplicate stage {stage}: {found[stage]["source_line"]}, {line_number}')
    found[stage] = dict(source_line=line_number, context=context)

def group(stage):
    if stage == 0:return 'initialization'
    if 30 <= stage <= 44:return 'day completion'
    if stage < 8:return 'day setup'
    if stage < 16:return 'ships and movement setup'
    if stage < 29:return 'objects and trajectories'
    if stage < 2900:return 'simulation loop setup'
    if 29090 <= stage <= 29098:return 'missile impacts'
    if stage == 29300:return 'weapon fire'
    if 29731 <= stage <= 29735:return 'ship simulation'
    if stage == 29999:return 'simulation cleanup'
    if stage < 2910:return 'missile impacts'
    if stage < 2930:return 'asteroids and collisions'
    if stage < 2940:return 'weapon fire'
    if stage < 2950:return 'moving drops'
    if stage < 2960:return 'item scripts'
    if stage < 2970:return 'item updates'
    if stage < 2980:return 'ship simulation'
    if stage < 3000:return 'simulation cleanup'
    return 'day completion'

wanted = {0} | {s['stage'] for s in sites}
missing = wanted - found.keys()
assert not missing, f'missing source stages: {sorted(missing)}'
catalog = {str(stage): dict(group=group(stage), **found[stage]) for stage in sorted(wanted)}
catalog['3'].update(group='ship daily update', context='Ship.RefreshCurrentStanding; Ship.NextDay for every ship')
catalog['4'].update(group='item scripts', context='Self.ProcessItemScripts(0)')
catalog['2901'].update(group='missile guidance', context='Missile.StepDay and hit target dispatch')
catalog['29095'].update(group='missile hit', context='Ship.ApplyMissileHit')
catalog['2933'].update(group='weapon fire', context='Ship.FireWeaponAtShip')
catalog['29999'].update(group='item scripts', context='Self.ProcessItemScripts(11)')
(HERE / 'stage_catalog.json').write_text(json.dumps(catalog, ensure_ascii=False, indent=2), encoding='utf-8')
print(f'PASS {len(catalog)} stage labels linked to {SOURCE.name}')
