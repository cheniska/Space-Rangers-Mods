r"""gsym_groups.py -- write the hook-group map into tables\SolSymbols.<TDS>.gsym:   grp|Group|SYMBOL

    py -3.14 gsym_groups.py 6ADF851C --exe E:\disasm2500\Rangers.exe [--src tables\symbols.src] [--root src] [--tables DIR] [--deploy DIR] < /dev/null

A hook group = the hook name up to its first dot (the unit of the [Conflicts] policy, and in practice one feature: Economy, MapZoom ...).
The line says "this group hooks the code at SYMBOL". At start SolHook checks every such symbol: if the function around it differs
from its fingerprint (`fp|` lines) or a build fact of the site is not verified, the WHOLE group is switched off BEFORE any of its
hooks is placed (a hook that replaces code in place has no safe "vanilla" path once it is installed, so a group cannot be rolled back).
The rows come from the same source scan as hook_audit.py (every SolHook{Detour,CallSite,Ptr,EntryAuto,SiteAuto,Gate} call with a
resolvable site symbol); hooks with dynamic names/sites are not listed here -- the install-time check still refuses them.
Idempotent: the old section is replaced; it sits before the facts section when there is one (gsym_facts.py cuts from its marker on).
"""
import argparse, os, re, shutil, sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import hook_audit as ha

MARK = '# ---- groups (hook group -> code symbol it hooks; see tools\\gsym_groups.py)'
FACTS_MARK = '# ---- facts'

ap = argparse.ArgumentParser()
ap.add_argument('tds')
ap.add_argument('--exe', required=True)
ap.add_argument('--src', default=os.path.join(HERE, '..', 'tables', 'symbols.src'))
ap.add_argument('--root', default=os.path.join(HERE, '..', '..'))
ap.add_argument('--tables', default=os.path.join(HERE, '..', 'tables'))
ap.add_argument('--deploy', default=None)
a = ap.parse_args()

exe = ha.load_exe(a.exe)
sy = ha.load_src(a.src)
ha.vfunc_values(a.src, sy, exe)
rows = ha.collect(a, exe, sy)

pairs = set()
skipped = 0
for rel, kind, nm, sym, status, detail in rows:
    # a hook name literal looks like Group.Name; a bare identifier in lower case is a variable (dynamic name)
    if status == 'UNRESOLVED' or not nm or not nm[0].isupper() or ' ' in nm:
        skipped += 1
        continue
    grp = nm.split('.', 1)[0]
    pairs.add((grp, sym))
def pascal_names(relative_path, array_name):
    text = (Path(a.root) / relative_path).read_text(encoding='utf-8-sig')
    pattern = rf'\b{array_name}\s*:\s*array\[[^\]]+\]\s*of\s+PAnsiChar\s*=\s*\((.*?)\)\s*;'
    match = re.search(pattern, text, re.DOTALL)
    if match is None:
        raise ValueError(f'Cannot find {array_name} in {relative_path}')
    return re.findall(r"'([^']+)'", match.group(1))

# These installers assign names and targets from arrays. A full group needs
# the same fingerprint preflight as a literal SolHook* installation.
src = 'script_engine/src/'
dynamic = {
    'SolScriptEngine': pascal_names(src + 'se_verify.pas', 'Symbols'),
    'SolScriptEngine50': pascal_names(src + 'se_live_names.inc', 'LiveNames')
        + ['SE50.InstructionFreeSlot', 'SE50.InstructionFreeOriginal'],
    'SolScriptEngineRest': sum((pascal_names(src + 'se_rest_names.inc', name)
                                for name in ('RestNames', 'RestSites', 'RestAux')), []),
    'SolScriptEngineBuffer': sum((pascal_names(src + 'se_buffer_names.inc', name)
                                  for name in ('BufferNames', 'BufferAux')), []),
    'ScriptProfile': ['SP.' + name for name in
                      pascal_names('script_profile/SolScriptProfile.lpr', 'HK_NAMES')]
        + pascal_names('script_profile/SolScriptProfile.lpr', 'SHIP_SYMBOLS'),
    'GenAbort': ['F_RandRange', 'F_TObjectCreate'],
}
for group, targets in dynamic.items():
    pairs.update((group, target) for target in targets if target in sy)

lines = ['grp|%s|%s' % p for p in sorted(pairs)]

g = os.path.join(a.tables, 'SolSymbols.%s.gsym' % a.tds.upper())
if not os.path.exists(g):
    sys.exit('missing ' + g)
t = open(g, encoding='ascii').read()
i = t.find(MARK)
if i >= 0:
    j = t.find(FACTS_MARK, i)
    t = t[:i].rstrip('\n') + '\n' + (('\n' + t[j:]) if j >= 0 else '')
block = MARK + '\n' + '\n'.join(lines) + '\n'
j = t.find(FACTS_MARK)
if j >= 0:
    t = t[:j].rstrip('\n') + '\n\n' + block + '\n' + t[j:]
else:
    t = t.rstrip('\n') + '\n\n' + block
open(g, 'w', encoding='ascii', newline='\n').write(t)
groups = sorted({p[0] for p in pairs})
print('%s: %d group lines, %d groups, %d rows skipped (dynamic / unresolved)' % (os.path.basename(g), len(lines), len(groups), skipped))
print('groups:', ' '.join(groups))
if a.deploy:
    shutil.copy2(g, os.path.join(a.deploy, os.path.basename(g)))
