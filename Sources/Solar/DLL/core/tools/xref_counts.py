"""xref_counts.py -- run INSIDE IDA. For every `func` / `vfunc`-like symbol of symbols.src: how many distinct code
locations call it (E8 / jmp) and how many data references (VTMs, tables) point at it. Comparing the two builds shows
functions the optimizer INLINED into their callers (fewer calls than before): a hook on such a function silently
misses the inlined copies, which no byte/address check can see.
    g = {}; exec(open(this).read(), g); g['run'](src, out_json)"""
import json, idautils, idc, ida_funcs, ida_ua


def run(src, out):
    res = {}
    for ln in open(src, encoding='utf-8'):
        ln = ln.rstrip('\n')
        if not ln.strip() or ln.startswith('#'):
            continue
        p = ln.split('|')
        if p[0] != 'func':
            continue
        ea = int(p[2], 16)
        f = ida_funcs.get_func(ea)
        calls = set(); data = 0
        for x in idautils.XrefsTo(ea, 0):
            if idc.is_code(idc.get_full_flags(x.frm)):
                cf = ida_funcs.get_func(x.frm)
                calls.add((cf.start_ea if cf else 0, x.frm))
            else:
                data += 1
        res[p[1]] = {'ea': ea, 'calls': len(calls), 'callers': len({c[0] for c in calls}), 'data': data,
                     'size': (f.end_ea - f.start_ea) if f and f.start_ea == ea else 0}
    json.dump(res, open(out, 'w'))
    return len(res)
