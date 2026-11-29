"""fn_fingerprint.py -- run INSIDE IDA (any build). Writes a behaviour fingerprint of every function symbol of a symbols.src:
the callee NAMES, the "interesting" immediate constants (compares / arithmetic / stores, not frame arithmetic), the string literals,
the float constants referenced. Two builds of the same source give (almost) the same fingerprint per function whatever the
register allocation; a changed rule (a new threshold, a new call, a new message) shows up as a difference. fndrift.py compares two dumps.

    g = {}; exec(open(this).read(), g); g['run'](r'...\\symbols.src', r'...\\fp_<build>.json')
"""
import json, idautils, idc, ida_funcs, ida_ua, ida_bytes, ida_name

DEFAULT = ('sub_', 'loc_', 'nullsub', 'j_', 'unknown_libname', 'def_', 'SEH_', 'jpt_', 'algn_', 'byte_', 'word_', 'dword_', 'off_',
           'flt_', 'dbl_', 'asc_', 'unk_', 'stru_', 'xmmword_', 'tbyte_', 'qword_', 'a')
SKIP_MN = ('push', 'pop', 'lea', 'jmp', 'call', 'retn', 'nop', 'int3')
IMG_LO, IMG_HI = 0x400000, 0x900000


def callee_name(ea):
    n = idc.get_name(ea)
    if not n or n.startswith(DEFAULT[:-1]):
        return None
    return n


def fingerprint(fe):
    f = ida_funcs.get_func(fe)
    if not f or f.start_ea != fe:
        return None
    calls, imms, strs, flts = set(), [], set(), set()
    for h in idautils.Heads(f.start_ea, f.end_ea):
        mn = idc.print_insn_mnem(h)
        insn = ida_ua.insn_t()
        if ida_ua.decode_insn(insn, h) <= 0:
            continue
        for x in idautils.CodeRefsFrom(h, 0):
            if not (f.start_ea <= x < f.end_ea):
                tf = ida_funcs.get_func(x)
                if tf and tf.start_ea == x:
                    nm = callee_name(x)
                    calls.add(nm if nm else 'sub')
        for x in idautils.DataRefsFrom(h):
            t = idc.get_str_type(x)
            if t is not None:
                s = idc.get_strlit_contents(x, -1, t)
                if s:
                    strs.add(s.decode('cp1251', 'replace')[:60])
            elif IMG_LO <= x < IMG_HI and idc.get_item_size(x) in (4, 8, 10) and mn.startswith('f'):
                b = ida_bytes.get_bytes(x, idc.get_item_size(x))
                if b:
                    flts.add(b.hex())
        if mn in SKIP_MN:
            continue
        if mn in ('add', 'sub') and insn.ops[0].type == ida_ua.o_reg and insn.ops[0].reg in (4, 5):
            continue                                          # stack frame arithmetic
        for op in insn.ops:
            if op.type == ida_ua.o_void:
                break
            if op.type == ida_ua.o_imm:
                v = op.value & 0xFFFFFFFF
                if IMG_LO <= v < IMG_HI:
                    continue                                  # an address
                if v in (0, 1, 0xFFFFFFFF):
                    continue                                  # loop / flag noise
                imms.append(v)
    return {'size': f.end_ea - f.start_ea, 'calls': sorted(calls), 'imms': sorted(imms), 'strs': sorted(strs), 'flts': sorted(flts)}


def run(src, out):
    res = {}
    for ln in open(src, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 3 or p[0] != 'func':
            continue
        fp = fingerprint(int(p[2], 16))
        if fp:
            res[p[1]] = fp
    json.dump(res, open(out, 'w'))
    return len(res)
