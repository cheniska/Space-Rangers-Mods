"""verify_facts.py -- run INSIDE IDA. Checks the "build-specific facts" the hooks rely on (core\\tables\\facts.src) against the IDB.

A fact says WHERE a semantic value lives at a hook site in THIS build:
    fact|<id>|<site symbol>|<location>|<expectation>|<note>
    location     reg:ebx           a register
                 slot:-0Ch         a frame slot [ebp-0Ch]   (ebp = the frame pointer of the function)
    expectation  arg0 | arg1 | arg2        the first three register arguments of the enclosing function (eax, edx, ecx at its entry)
                 ret(NAME)  ret(*)         the result of a call to NAME (any call)
                 load(<exp>,<hex disp>)    a field read through another value, e.g. load(ret(Player),1C)
                 lea(<dec offset>)         the address of a frame slot  (lea edi,[ebp-8])
                 const(N)                  an immediate

The check is an abstract interpretation of the enclosing function over its control-flow graph: registers, frame slots and the stack
are tracked as symbolic values (argument / call result / field load / address / constant); a join of two different values is "unknown".
The state is taken immediately BEFORE the site instruction. The report says PASS/FAIL, what the location really holds, and -- for a FAIL
-- where the expected value lives instead (so a migration finds the moved fact in one run). `discover` prints every known register/slot at
a site: the way to write a new fact.

    g = {}; exec(open(this).read(), g)
    g['run'](facts_path, symbols_src_path, report_path)                    # verify
    g['discover'](symbols_src_path, ['SITE_X', ...], report_path)         # list what is known at the sites
"""
import json, idautils, idc, ida_funcs, ida_ua, ida_gdl, ida_frame, idaapi

REGS = ['eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi']
TOP = ('top',)
FP = ('fp',)


def short(v):
    if v[0] == 'arg': return 'arg%d' % v[1]
    if v[0] == 'ret': return 'ret(%s)' % v[1]
    if v[0] == 'load': return 'load(%s,%X)' % (short(v[1]), v[2] & 0xFFFFFFFF)
    if v[0] == 'lea': return 'lea(%d)' % v[1]
    if v[0] == 'const': return 'const(%d)' % v[1]
    if v[0] == 'glob': return 'glob(%X)' % v[1]
    if v[0] == 'saved': return 'saved(%s)' % v[1]
    if v[0] == 'fp': return 'fp'
    return '?'


def parse_exp(s):
    s = s.strip()
    if s.startswith('arg'): return ('arg', int(s[3:]))
    if s.startswith('ret(') and s.endswith(')'): return ('ret', s[4:-1])
    if s.startswith('const(') and s.endswith(')'): return ('const', int(s[6:-1], 0))
    if s.startswith('lea(') and s.endswith(')'): return ('lea', int(s[4:-1]))
    if s.startswith('load(') and s.endswith(')'):
        inner = s[5:-1]
        i = inner.rindex(',')
        return ('load', parse_exp(inner[:i]), int(inner[i + 1:], 16))
    raise ValueError('bad expectation ' + s)


def match(exp, v):
    if exp[0] != v[0]: return False
    if exp[0] == 'ret': return exp[1] == '*' or exp[1] == v[1]
    if exp[0] == 'load': return exp[2] == (v[2] & 0xFFFFFFFF) and match(exp[1], v[1])
    return exp == v


class State(object):
    __slots__ = ('r', 'slot', 'stk')

    def __init__(self):
        self.r = [TOP] * 8
        self.slot = {}
        self.stk = {}

    def copy(self):
        s = State(); s.r = list(self.r); s.slot = dict(self.slot); s.stk = dict(self.stk); return s

    def join(self, o):
        """in place; returns True when changed"""
        ch = False
        for i in range(8):
            if self.r[i] != o.r[i] and self.r[i] != TOP:
                self.r[i] = TOP; ch = True
        for k in list(self.slot):
            if self.slot[k] != o.slot.get(k):
                del self.slot[k]; ch = True
        for k in list(self.stk):
            if self.stk[k] != o.stk.get(k):
                del self.stk[k]; ch = True
        return ch


def regidx(op):
    """dword register index of an o_reg operand, or None for sub-registers we model as 'writes the full register'"""
    r = op.reg
    if op.dtype == ida_ua.dt_dword: return r, True
    if op.dtype == ida_ua.dt_byte: return (r if r < 4 else r - 4), False
    return r, False


def spd(ea):
    try:
        return idc.get_spd(ea) or 0
    except Exception:
        return 0


def val_of(op, st):
    t = op.type
    if t == ida_ua.o_reg:
        i, full = regidx(op)
        return st.r[i] if full and i < 8 else TOP
    if t == ida_ua.o_imm: return ('const', op.value & 0xFFFFFFFF)
    if t == ida_ua.o_displ:
        base = op.reg
        d = op.addr & 0xFFFFFFFF
        if d >= 0x80000000: d -= 0x100000000
        if op.specflag1 & 0x0F or base > 7:      # SIB / index: not modelled
            return TOP
        if base == 5 and st.r[5] == FP: return st.slot.get(d, TOP)
        bv = st.r[base]
        if bv == TOP or bv[0] in ('fp',): return TOP
        return ('load', bv, d)
    if t == ida_ua.o_mem: return ('glob', op.addr)
    return TOP


def store(op, v, st):
    t = op.type
    if t == ida_ua.o_reg:
        i, full = regidx(op)
        if i < 8: st.r[i] = v if full else TOP
    elif t == ida_ua.o_displ and op.reg == 5 and st.r[5] == FP and not (op.specflag1 & 0x0F):
        d = op.addr & 0xFFFFFFFF
        if d >= 0x80000000: d -= 0x100000000
        st.slot[d] = v if op.dtype == ida_ua.dt_dword else TOP


def step(ea, st):
    insn = ida_ua.insn_t()
    if ida_ua.decode_insn(insn, ea) <= 0: return
    mn = idc.print_insn_mnem(ea)
    o = insn.ops
    d = spd(ea)
    if mn == 'mov':
        store(o[0], val_of(o[1], st), st)
        if o[0].type == ida_ua.o_reg and o[1].type == ida_ua.o_reg and regidx(o[0])[0] == 5 and o[1].reg == 4:
            st.r[5] = FP                                  # mov ebp, esp
    elif mn in ('movzx', 'movsx'):
        store(o[0], val_of(o[1], st) if o[1].dtype == ida_ua.dt_dword else TOP, st) if False else store(o[0], TOP, st)
    elif mn == 'lea':
        if o[1].type == ida_ua.o_displ and o[1].reg == 5 and st.r[5] == FP and not (o[1].specflag1 & 0x0F):
            dd = o[1].addr & 0xFFFFFFFF
            if dd >= 0x80000000: dd -= 0x100000000
            store(o[0], ('lea', dd), st)
        else: store(o[0], TOP, st)
    elif mn in ('xor', 'sub') and o[0].type == ida_ua.o_reg and o[1].type == ida_ua.o_reg and o[0].reg == o[1].reg:
        store(o[0], ('const', 0), st)
    elif mn == 'push':
        st.stk[d - 4] = val_of(o[0], st)
    elif mn == 'pop':
        store(o[0], st.stk.get(d, TOP), st)
    elif mn == 'pushf' or mn == 'pushfd':
        pass
    elif mn == 'call':
        name = '?'
        if o[0].type in (ida_ua.o_near, ida_ua.o_far):
            n = idc.get_name(o[0].addr)
            name = n if n and not n.startswith(('sub_', 'loc_')) else 'sub_%X' % o[0].addr
        st.r[0] = ('ret', name); st.r[1] = TOP; st.r[2] = TOP
    elif mn in ('cdq', 'cwd'):
        st.r[2] = TOP
    elif mn in ('cwde', 'cbw'):
        st.r[0] = TOP
    elif mn in ('mul', 'div', 'idiv') or (mn == 'imul' and o[1].type == ida_ua.o_void):
        st.r[0] = TOP; st.r[2] = TOP
    elif mn in ('movsd', 'movsb', 'movsw', 'stosd', 'stosb', 'scasb', 'scasd', 'cmpsb', 'cmpsd', 'lodsb', 'lodsd', 'rep', 'repe', 'repne'):
        for i in (0, 1, 6, 7): st.r[i] = TOP if i in (1, 6, 7) or mn.startswith(('lods', 'scas')) else st.r[i]
    elif mn == 'xchg':
        store(o[0], TOP, st); store(o[1], TOP, st)
    elif mn in ('cmp', 'test', 'jmp', 'retn', 'nop', 'wait', 'fwait') or mn.startswith('j') or mn.startswith('f'):
        pass
    elif mn.startswith('set'):
        store(o[0], TOP, st)
    elif o[0].type in (ida_ua.o_reg, ida_ua.o_displ):
        store(o[0], TOP, st)          # inc dec add sub and or shl shr sar imul neg not adc sbb cmov... : the destination changes
        if mn in ('cmovz', 'cmovnz') or mn.startswith('cmov'): pass


def analyse(fe):
    """-> {block start: entry State} for the function at fe (or None)"""
    f = ida_funcs.get_func(fe)
    if not f: return None
    fc = ida_gdl.FlowChart(f, flags=ida_gdl.FC_PREDS)
    blocks = {b.start_ea: b for b in fc}
    entry = State()
    entry.r[0] = ('arg', 0); entry.r[1] = ('arg', 2); entry.r[2] = ('arg', 1)
    entry.r[3] = ('saved', 'ebx'); entry.r[6] = ('saved', 'esi'); entry.r[7] = ('saved', 'edi'); entry.r[5] = ('saved', 'ebp')
    ins = {f.start_ea: entry}
    work = [f.start_ea]
    guard = 0
    while work and guard < 200000:
        guard += 1
        bs = work.pop(0)
        b = blocks.get(bs)
        if b is None: continue
        st = ins[bs].copy()
        ea = b.start_ea
        while ea < b.end_ea:
            step(ea, st)
            ea = idc.next_head(ea, b.end_ea)
            if ea == idaapi.BADADDR: break
        for sc in b.succs():
            if sc.start_ea not in ins:
                ins[sc.start_ea] = st.copy(); work.append(sc.start_ea)
            elif ins[sc.start_ea].join(st):
                work.append(sc.start_ea)
    return f, blocks, ins


def state_at(site, cache={}):
    f = ida_funcs.get_func(site)
    if not f: return None
    if f.start_ea not in cache:
        cache[f.start_ea] = analyse(f.start_ea)
    a = cache[f.start_ea]
    if not a: return None
    f, blocks, ins = a
    for bs, b in blocks.items():
        if b.start_ea <= site < b.end_ea:
            if bs not in ins: return None
            st = ins[bs].copy()
            ea = b.start_ea
            while ea < site:
                step(ea, st)
                ea = idc.next_head(ea, b.end_ea)
            return st
    return None


def load_src(path):
    d = {}
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 3: continue
        try: d[p[1]] = int(p[2], 16)
        except ValueError: pass
    return d


def location_value(st, loc):
    kind, _, arg = loc.partition(':')
    if kind == 'reg': return st.r[REGS.index(arg)]
    if kind == 'slot':
        neg = arg.startswith('-')
        off = int(arg.lstrip('-').rstrip('hH'), 16)                  # hex, like the frame offsets in IDA: slot:-0Ch
        return st.slot.get(-off if neg else off, TOP)
    raise ValueError('bad location ' + loc)


def run(facts, src, out):
    sy = load_src(src)
    lines, nfail = [], 0
    for ln in open(facts, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 5 or p[0] != 'fact': continue
        fid, site, loc, exp = p[1], p[2], p[3], parse_exp(p[4])
        if site not in sy:
            lines.append('FAIL  %-34s site symbol %s is not in the table' % (fid, site)); nfail += 1; continue
        st = state_at(sy[site])
        if st is None:
            lines.append('FAIL  %-34s %s @%X: no analysis (not in a function / unreachable)' % (fid, site, sy[site])); nfail += 1; continue
        try: got = location_value(st, loc)
        except ValueError as e:
            lines.append('FAIL  %-34s %s' % (fid, e)); nfail += 1; continue
        if match(exp, got):
            lines.append('PASS  %-34s %s @%X: %s holds %s' % (fid, site, sy[site], loc, short(got)))
        else:
            nfail += 1
            where = [('reg:' + REGS[i]) for i in range(8) if st.r[i] != TOP and match(exp, st.r[i])] + \
                    [('slot:%d' % k) for k, v in st.slot.items() if match(exp, v)]
            lines.append('FAIL  %-34s %s @%X: %s holds %s, expected %s%s' % (
                fid, site, sy[site], loc, short(got), p[4], ('  -> it is now in ' + ', '.join(where)) if where else '  (not found anywhere)'))
    lines.append('FACTS: %d failed' % nfail)
    open(out, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    return nfail, len(lines) - 1


def discover(src, names, out):
    sy = load_src(src)
    lines = []
    for n in names:
        if n not in sy: lines.append('== %s: not in the table' % n); continue
        st = state_at(sy[n])
        lines.append('== %s @%X  enclosing %s' % (n, sy[n], idc.get_name(ida_funcs.get_func(sy[n]).start_ea) if ida_funcs.get_func(sy[n]) else '?'))
        if st is None: lines.append('   (no analysis)'); continue
        for i in range(8):
            if i in (4,) or st.r[i] == TOP: continue
            lines.append('   reg:%s = %s' % (REGS[i], short(st.r[i])))
        for k in sorted(st.slot): lines.append('   slot:%d (%s) = %s' % (k, '-%Xh' % -k if k < 0 else '%Xh' % k, short(st.slot[k])))
    open(out, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
    return len(names)


def states(facts, src, attest, exe, outdir):
    """Per-build table section: `fact|id|ok|fail|unverified|site` for every fact/manual of facts.src, `const|..` copied.
    ok = the abstract interpreter proved it in THIS IDB, or a `manual` fact listed in `attest` (a file of ids a human
    checked for this build). Written to <outdir>/facts.TDS.part; tools/gsym_facts.py merges it into the gsym."""
    import os, tempfile
    b = open(exe, 'rb').read(0x1000)
    nt = int.from_bytes(b[0x3C:0x40], 'little')
    tds = int.from_bytes(b[nt + 8:nt + 12], 'little')
    tmp = os.path.join(tempfile.gettempdir(), 'facts_states_%08X.txt' % tds)
    run(facts, src, tmp)
    res = {}
    for ln in open(tmp, encoding='utf-8'):
        w = ln.split()
        if len(w) >= 2 and w[0] in ('PASS', 'FAIL'): res[w[1]] = w[0]
    att = set()
    if attest and os.path.exists(attest):
        att = set(x.strip().split()[0] for x in open(attest, encoding='utf-8') if x.strip() and not x.startswith('#'))
    out = ['# facts of build %08X (generated by verify_facts.states; ok = proven in the IDB or attested by a human)' % tds]
    cnt = {'ok': 0, 'fail': 0, 'unverified': 0}
    for ln in open(facts, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 4: continue
        if p[0] == 'fact':
            st = {'PASS': 'ok', 'FAIL': 'fail'}.get(res.get(p[1]), 'unverified')
            out.append('fact|%s|%s|%s' % (p[1], st, p[2])); cnt[st] += 1
        elif p[0] == 'manual':
            st = 'ok' if p[1] in att else 'unverified'
            out.append('fact|%s|%s|%s' % (p[1], st, p[2])); cnt[st] += 1
        elif p[0] == 'const':
            out.append('const|%s|%s|%s' % (p[1], p[2], p[3] if len(p) > 3 else ''))
    path = os.path.join(outdir, 'facts.%08X.part' % tds)
    open(path, 'w', encoding='ascii', newline='\n').write('\n'.join(out) + '\n')
    return tds, cnt, path
