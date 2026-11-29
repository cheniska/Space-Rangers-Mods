r"""global_xref_audit.py -- run INSIDE IDA. For every `global|NAME|ADDR` of a symbols .src: the named functions that reference ADDR.
    g={}; exec(open(r'...\global_xref_audit.py').read(), g); g['dump'](r'...symbols.src', r'...out.json')
Run it in the IDB of each build, then compare the two jsons (tools\global_xref_compare.py): a global whose users are a different
set of functions in the new build was mapped to the WRONG variable (the 2026-10-14 ReservedMessageCounter -> ScriptTemplates slot case)."""
import json, idautils, idc, ida_funcs

AUTO = ('sub_', 'loc_', 'nullsub', 'j_', 'unk_', 'def_')


def users(ea):
    out = set()
    for a in range(ea, ea + 4):
        for x in idautils.DataRefsTo(a):
            f = ida_funcs.get_func(x)
            if not f: continue
            n = idc.get_func_name(f.start_ea)
            if n and not n.startswith(AUTO): out.add(n)
    return sorted(out)


def dump(src, out):
    res = {}
    for ln in open(src, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if len(p) >= 3 and p[0] == 'global':
            try: ea = int(p[2], 16)
            except ValueError: continue
            res[p[1]] = {'ea': ea, 'users': users(ea)}
    json.dump(res, open(out, 'w'))
    return len(res)
