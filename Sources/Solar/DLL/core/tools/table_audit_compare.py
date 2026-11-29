"""table_audit_compare.py OLD.json NEW.json [NEWSRC] -- cross-build semantic checks of the whole symbol table."""
import json, sys, re, collections
o = json.load(open(sys.argv[1])); n = json.load(open(sys.argv[2]))
AUTO = re.compile(r'^(sub_|loc_|nullsub|j_|unk_|def_|dword_|byte_|word_|off_|flt_|dbl_|asc_|stru_|gvar_|tbyte_|a[A-Z]|g[A-Z]|d[A-Z]|[a-z]?var_)')
probs = collections.defaultdict(list)
def named(x): return bool(x) and not AUTO.match(x)
for k, v in n.items():
    ov = o.get(k)
    if ov is None: probs['NOT_IN_OLD'].append(k); continue
    if ov['kind'] != v['kind']: probs['KIND'].append((k, ov['kind'], v['kind']))
    kind = v['kind']
    if kind in ('func',):
        if named(ov['idaname']) and named(v['idaname']) and ov['idaname'] != v['idaname']:
            probs['FUNC_NAME_DIFF'].append((k, ov['idaname'], v['idaname']))
        if not v.get('isfunc_start'): probs['FUNC_NOT_START'].append((k, hex(v['ea']), v['func']))
    if kind == 'site':
        if ov['func'] != v['func'] and named(ov['func']) and named(v['func']):
            probs['SITE_FUNC_DIFF'].append((k, ov['func'], v['func']))
        if not v['func']: probs['SITE_OUTSIDE_FUNC'].append((k, hex(v['ea'])))
    if kind == 'global':
        a, b = set(ov.get('users', [])), set(v.get('users', []))
        if a and b and len(a & b) / len(a | b) < 0.5: probs['GLOBAL_USERS_DIFF'].append((k, sorted(a)[:3], sorted(b)[:3]))
        if a and not b: probs['GLOBAL_NO_USERS_NEW'].append((k, hex(v['ea']), sorted(a)[:3]))
        if named(ov['idaname']) and named(v['idaname']) and ov['idaname'] != v['idaname']: probs['GLOBAL_NAME_DIFF'].append((k, ov['idaname'], v['idaname']))
    if kind in ('vslot', 'vfunc'):
        a, b = ov.get('slotvalname', ''), v.get('slotvalname', '')
        if named(a) and named(b) and a != b: probs['SLOT_VALUE_NAME_DIFF'].append((k, a, b))
# several symbols at one address (different names): ok for aliases, suspicious otherwise
byea = collections.defaultdict(list)
for k, v in n.items(): byea[(v['kind'], v['ea'])].append(k)
for (kind, ea), names in byea.items():
    if len(names) > 1 and kind in ('func', 'global', 'vmt'):
        probs['SAME_ADDRESS_' + kind].append((hex(ea), names))
tot = 0
for t, lst in sorted(probs.items()):
    print('== %s: %d' % (t, len(lst)))
    for x in lst[:60]: print('   ', x)
    tot += len(lst)
print('TOTAL', tot, 'symbols', len(n))
