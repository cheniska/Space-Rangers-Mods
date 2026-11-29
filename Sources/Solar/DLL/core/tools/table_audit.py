r"""table_audit.py -- run INSIDE IDA: facts about EVERY symbol of a symbols .src (name at the address, enclosing function, users, kind).
    g={}; exec(open(r'...\table_audit.py').read(), g); g['dump'](r'...symbols.src', r'...out.json')
Compare two builds with tools\table_audit_compare.py."""
import json, idautils, idc, ida_funcs, ida_bytes

AUTO = ('sub_', 'loc_', 'nullsub', 'j_', 'unk_', 'def_', 'dword_', 'byte_', 'word_', 'off_', 'flt_', 'dbl_', 'asc_', 'stru_', 'gvar_', 'tbyte_', 'a')


def good(n):
    return bool(n) and not n.startswith(AUTO[:-1]) and not (n.startswith('a') and len(n) > 1 and n[1].isupper() and False)


def fname(ea):
    f = ida_funcs.get_func(ea)
    return idc.get_func_name(f.start_ea) if f else ''


def users(ea):
    out = set()
    for a in range(ea, ea + 4):
        for x in idautils.DataRefsTo(a):
            n = fname(x)
            if n and not n.startswith(('sub_', 'loc_', 'nullsub', 'j_')): out.add(n)
    return sorted(out)


def dump(src, out):
    res = {}
    for ln in open(src, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if len(p) < 3 or ln.startswith('#'): continue
        try: ea = int(p[2], 16)
        except ValueError: continue
        k, n = p[0], p[1]
        r = {'kind': k, 'ea': ea, 'idaname': idc.get_name(ea) or '', 'func': fname(ea), 'fstart': (ida_funcs.get_func(ea).start_ea if ida_funcs.get_func(ea) else 0)}
        if k == 'global': r['users'] = users(ea)
        if k in ('func', 'site'):
            r['isfunc_start'] = bool(ida_funcs.get_func(ea) and ida_funcs.get_func(ea).start_ea == ea)
            r['head'] = idc.GetDisasm(ea)
        if k in ('vslot', 'vfunc'):
            v = ida_bytes.get_dword(ea)
            r['slotval'] = v
            r['slotvalname'] = idc.get_name(v) if v else ''
        res[n] = r
    json.dump(res, open(out, 'w'))
    return len(res)
