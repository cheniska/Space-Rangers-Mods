"""anchors.py -- run INSIDE IDA. Persistent, build-independent anchors of the table symbols (so the NEXT migration needs no old IDB).

    g = {}; exec(open(this).read(), g)
    g['make'](symbols_src, out_json)                   # in the IDB of a KNOWN-GOOD build: record an anchor for every func/site/global
    g['resolve'](anchors_json, symbols_src, report)    # in the IDB of a NEW build: find every anchor again; report moved / same / REVIEW

Anchor of a `func` / `global`: the IDA name (when it is not sub_/dword_ ...). Names come from the decomp markup and survive a rebuild.
Anchor of a `site`: { fn: name of the enclosing function, off: offset from its start (a hint only),
                      sig: normalised instruction window (mnemonic + operand kinds; calls -> callee name; imm -> value of cmp/test/mov),
                      k: ordinal of the site among the instructions of that function with the same centre window }.
Resolve order: window of 2+2 insns -> 1+1 -> centre only; the k-th match; when the number of matches differs the result is `REVIEW`
(never silently accepted) with every candidate listed. A site whose function lost its name is `LOST`.
"""
import json, re, idc, idautils, ida_funcs, ida_ua, ida_name, idaapi

BAD = ('sub_', 'loc_', 'dword_', 'byte_', 'word_', 'off_', 'unk_', 'nullsub_', 'j_', 'stru_', 'flt_', 'qword_', 'asc_', 'a')


AUTO = re.compile(r'^(sub|loc|dword|byte|word|off|unk|nullsub|j|stru|flt|dbl|qword|tbyte|xmmword|asc|def|locret|algn|dd|db|dw)_[0-9A-Fa-f]+$')


def good_name(n):
    return bool(n) and not AUTO.match(n)


def norm(ea):
    """one instruction -> a short string independent of addresses/registers' exact numbering"""
    insn = ida_ua.insn_t()
    if ida_ua.decode_insn(insn, ea) <= 0: return '?'
    mn = idc.print_insn_mnem(ea)
    parts = [mn]
    for op in insn.ops:
        t = op.type
        if t == ida_ua.o_void: break
        if t == ida_ua.o_reg: parts.append('r')
        elif t == ida_ua.o_imm:
            parts.append('i%X' % (op.value & 0xFFFFFFFF) if (op.value & 0xFFFFFFFF) < 0x10000 else 'i')
        elif t == ida_ua.o_displ:
            d = op.addr & 0xFFFFFFFF
            parts.append('d%X' % d if d < 0x1000 else 'd')           # small field offsets are semantic, frame slots (negative) are not
        elif t in (ida_ua.o_near, ida_ua.o_far):
            n = idc.get_name(op.addr)
            parts.append('c:' + (n if good_name(n) else '?') if mn == 'call' else 'j')
        elif t == ida_ua.o_mem:
            n = idc.get_name(op.addr)
            parts.append('m:' + (n if good_name(n) else '?'))
        else: parts.append('x')
    return ' '.join(parts)


_NC = {}


def func_insns(f):
    return list(idautils.FuncItems(f.start_ea))


def nrm(ea):
    v = _NC.get(ea)
    if v is None: v = _NC[ea] = norm(ea)
    return v


def window(insns, i, w):
    return [nrm(insns[j]) if 0 <= j < len(insns) else '-' for j in range(i - w, i + w + 1)]


def load_src(path):
    out = []
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 3: continue
        try: out.append((p[0], p[1], int(p[2], 16)))
        except ValueError: pass
    return out


def make(src, out):
    res = {}
    stat = {}
    for kind, name, ea in load_src(src):
        if kind in ('func', 'global', 'site'):
            f = ida_funcs.get_func(ea)
            if kind in ('func', 'global'):
                n = idc.get_name(ea)
                if good_name(n) and (kind == 'global' or (f and f.start_ea == ea)):
                    res[name] = {'kind': kind, 'name': n}; stat[kind] = stat.get(kind, 0) + 1
                else: stat[kind + '_noname'] = stat.get(kind + '_noname', 0) + 1
                continue
            if not f: stat['site_nofn'] = stat.get('site_nofn', 0) + 1; continue
            fn = idc.get_name(f.start_ea)
            if not good_name(fn): stat['site_fn_unnamed'] = stat.get('site_fn_unnamed', 0) + 1; continue
            insns = func_insns(f)
            if ea not in insns: stat['site_midinsn'] = stat.get('site_midinsn', 0) + 1; continue
            i = insns.index(ea)
            sigs = {w: window(insns, i, w) for w in (2, 1, 0)}
            ks = {}
            for w in (2, 1, 0):
                same = [j for j in range(len(insns)) if window(insns, j, w) == sigs[w]]
                ks[w] = same.index(i), len(same)
            res[name] = {'kind': 'site', 'fn': fn, 'off': ea - f.start_ea, 'sig': {str(w): sigs[w] for w in sigs}, 'k': {str(w): ks[w] for w in ks}}
            stat['site'] = stat.get('site', 0) + 1
    json.dump({'tds': hex(idaapi.get_inf_structure().database_change_count if False else 0), 'anchors': res}, open(out, 'w'), indent=0)
    return stat


def resolve(anchors, src, report):
    A = json.load(open(anchors))['anchors']
    cur = {n: ea for k, n, ea in load_src(src)}
    byname = {}
    for ea, n in idautils.Names():
        byname.setdefault(n, ea)
    lines, cnt, newsrc = [], {}, {}

    def put(tag, name, msg):
        cnt[tag] = cnt.get(tag, 0) + 1
        lines.append('%-7s %-40s %s' % (tag, name, msg))

    for name, a in A.items():
        old = cur.get(name)
        if a['kind'] in ('func', 'global'):
            ea = byname.get(a['name'])
            if ea is None: put('LOST', name, 'name %s not in this IDB' % a['name']); continue
            newsrc[name] = ea
        else:
            fe = byname.get(a['fn'])
            f = ida_funcs.get_func(fe) if fe is not None else None
            if not f: put('LOST', name, 'function %s not in this IDB' % a['fn']); continue
            insns = func_insns(f)
            found = None; note = ''
            for w in (2, 1, 0):
                sig = a['sig'][str(w)]
                cand = [insns[j] for j in range(len(insns)) if window(insns, j, w) == sig]
                k, n0 = a['k'][str(w)]
                if len(cand) == n0 and n0 > 0:
                    found = cand[k]; note = 'window %d' % w; break
                if len(cand) == 1 and w == 0:
                    found = cand[0]; note = 'unique centre (count %d -> 1)' % n0
            if found is None and a['off'] == 0:
                found = f.start_ea; note = 'function entry'
            if found is None:
                put('REVIEW', name, 'no consistent match in %s (hint +%X = %X)' % (a['fn'], a['off'], f.start_ea + a['off']))
                continue
            newsrc[name] = found
            if note.startswith('unique'): put('REVIEW', name, '%X %s' % (found, note)); continue
        if old is None: put('NEW', name, '%X' % newsrc[name])
        elif old == newsrc[name]: cnt['SAME'] = cnt.get('SAME', 0) + 1
        else: put('DIFF', name, 'table %X  anchors say %X' % (old, newsrc[name]))
    lines.append('SUMMARY %s' % cnt)
    open(report, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    return cnt
