"""SolSymbols table generator -- runs INSIDE IDA (py_exec_file / File > Script file).

Reads  DLL\\core\\tables\\symbols.src           (kind|name|address|extra|note)
Writes DLL\\core\\tables\\SolSymbols.<TDS>.gsym (the table gh_symbols.pas resolves)
       DLL\\core\\tables\\SolSymbols.<TDS>.report.txt (what could not be generated, and why)

How a signature is built (must agree with gh_symbols.pas, which scans the PE executable sections):
  * starts at the symbol (function entry / code address) and grows instruction by instruction,
  * wildcards the bytes that change when the code is rebuilt: rel32 branch/call targets, absolute
    addresses, 32-bit displacements, imm32 that point into the image,
  * stops at the first length (>= MINSIG bytes) that matches exactly ONE place in the executable
    sections, and where that place is the symbol itself.
  * a code address or a global that is not unique going forward is retried starting a few
    instructions EARLIER (the table then stores the offset back to the symbol).
  * a global (data address) is found through a code instruction that references it
    (kind `abs`: the resolver reads the address out of the matched code).
"""
import os
import re
import time

import ida_bytes
import ida_ua
import idaapi
import idautils
import idc

SRC = globals().get('SRC_OVERRIDE') or r'E:\disasm2500_dev\DLL\core\tables\symbols.src'
OUTDIR = r'E:\disasm2500_dev\DLL\core\tables'
MAXSIG = 96          # gh_symbols.pas SIGMAX; longer records are rejected
MINSIG = 12
MAXBACK = 32         # repeated compiler/VM prologues need a wider context
MAXREFS = 128        # shared runtime roots have many similar import users

IMG_LO, IMG_HI = 0x400000, 0x900000
WILD_DISP = True     # wildcard 32-bit displacements (struct field offsets); the retry pass keeps them literal


def u32(b, o):
    return int.from_bytes(b[o:o + 4], 'little')


# ---- image view (same executable-section rule as the resolver) -------------------------------
#
# The IDB has no PE header, so the build id (TimeDateStamp) and the section layout come from the
# executable on disk, and signature uniqueness is computed on THOSE bytes -- exactly what the game
# (and gh_symbols.pas) sees. The IDB is used for instruction decoding only; before generating, its
# code bytes are compared with the file to catch IDB patches.
EXE_PATH = globals().get('EXE_PATH_OVERRIDE') or r'E:\disasm2500\Rangers.exe'   # migrate_next.py --exe passes the exe of the open IDB
BASE = idaapi.get_imagebase()
with open(EXE_PATH, 'rb') as _f:
    FILE = _f.read()
NT = u32(FILE, 0x3C)
TDS = u32(FILE, NT + 8)
NSEC = int.from_bytes(FILE[NT + 6:NT + 8], 'little')
OPTSZ = int.from_bytes(FILE[NT + 20:NT + 22], 'little')
FILE_BASE = u32(FILE, NT + 24 + 28)
SH = NT + 24 + OPTSZ
EXEC = []            # (va, bytes) -- from the FILE
for _i in range(NSEC):
    _o = SH + _i * 40
    _vs, _va, _rs, _raw, _ch = (u32(FILE, _o + 8), u32(FILE, _o + 12), u32(FILE, _o + 16),
                                u32(FILE, _o + 20), u32(FILE, _o + 36))
    if _vs == 0:
        _vs = _rs
    if _ch & 0x20000000:      # IMAGE_SCN_MEM_EXECUTE
        _b = FILE[_raw:_raw + min(_rs, _vs)]
        _b = _b + b'\x00' * (_vs - len(_b))
        EXEC.append((FILE_BASE + _va, _b))


def in_exec(ea):
    return any(va <= ea < va + len(b) for va, b in EXEC)


def fb(va, n):
    """bytes of the image (from the file); None outside the executable sections"""
    for sva, b in EXEC:
        if sva <= va and va + n <= sva + len(b):
            return b[va - sva:va - sva + n]
    return None


def idb_vs_file():
    """how many code bytes differ between the IDB and the file (IDB patches)"""
    diff, first = 0, []
    for sva, b in EXEC:
        for k in range(0, len(b), 0x10000):
            chunk = ida_bytes.get_bytes(sva + k, min(0x10000, len(b) - k))
            if chunk is None:
                continue
            fchunk = b[k:k + len(chunk)]
            if chunk != fchunk:
                for i in range(len(chunk)):
                    if chunk[i] != fchunk[i]:
                        diff += 1
                        if len(first) < 8:
                            first.append(sva + k + i)
    return diff, first


# ---- signature building -------------------------------------------------------------------------
def le32(raw, off):
    return int.from_bytes(raw[off:off + 4], 'little')


def wild_mask(insn, raw):
    n = insn.size
    wm = [False] * n

    def mark(off):
        for k in range(off, off + 4):
            wm[k] = True

    for op in insn.ops:
        t = op.type
        if t == ida_ua.o_void:
            break
        off = op.offb
        if off == 0 or n - off < 1:
            continue
        if t in (ida_ua.o_near, ida_ua.o_far):
            if n - off >= 4:
                mark(off)
        elif t == ida_ua.o_mem:
            if n - off >= 4:
                mark(off)
        elif t == ida_ua.o_displ and WILD_DISP:
            v = op.addr & 0xFFFFFFFF
            sv = v if v < 0x80000000 else v - 0x100000000
            if not (-128 <= sv <= 127) and n - off >= 4 and le32(raw, off) == v:
                mark(off)
        elif t == ida_ua.o_imm:
            v = op.value & 0xFFFFFFFF
            if IMG_LO <= v < IMG_HI and n - off >= 4 and le32(raw, off) == v:
                mark(off)
    return wm


def find_all(tokens):
    """all VAs where the token list (None = wildcard) matches in the executable sections.
    Candidates come from the longest literal run (bytes.find is C speed), then the rest is verified."""
    n = len(tokens)
    best_s = best_l = cs = cl = 0
    for i, t in enumerate(tokens + [None]):
        if t is not None:
            if cl == 0:
                cs = i
            cl += 1
        else:
            if cl > best_l:
                best_s, best_l = cs, cl
            cl = 0
    out = []
    if best_l < 3:
        pat = b''.join(b'.' if t is None else re.escape(bytes([t])) for t in tokens)
        rx = re.compile(b'(?=' + pat + b')', re.DOTALL)
        for va, buf in EXEC:
            for m in rx.finditer(buf):
                out.append(va + m.start())
        return out
    run = bytes(tokens[best_s:best_s + best_l])
    for va, buf in EXEC:
        pos = 0
        while True:
            idx = buf.find(run, pos)
            if idx < 0:
                break
            st = idx - best_s
            pos = idx + 1
            if st < 0 or st + n > len(buf):
                continue
            ok = True
            for i in range(n):
                t = tokens[i]
                if t is not None and buf[st + i] != t:
                    ok = False
                    break
            if ok:
                out.append(va + st)
    return out


def matches_at(va, tokens, frm):
    n = len(tokens) - frm
    raw = fb(va + frm, n)
    if raw is None:
        return False
    for i in range(n):
        t = tokens[frm + i]
        if t is not None and raw[i] != t:
            return False
    return True


def insn_len(ea):
    insn = ida_ua.insn_t()
    n = ida_ua.decode_insn(insn, ea)
    return n


def build_sig(start, need_end):
    """grow a signature from `start` until it is unique and covers [start, need_end);
    returns (tokens, match_va) or (None, reason)"""
    tokens = []
    cur = start
    cands = None
    while True:
        insn = ida_ua.insn_t()
        n = ida_ua.decode_insn(insn, cur)
        if n <= 0:
            return None, 'cannot decode at %X' % cur
        if len(tokens) + n > MAXSIG:
            return None, 'not unique within %d bytes' % MAXSIG
        raw = fb(cur, n)
        if raw is None:
            return None, 'address %X is outside the executable sections' % cur
        wm = wild_mask(insn, raw)
        old = len(tokens)
        for i in range(n):
            tokens.append(None if wm[i] else raw[i])
        cur += n
        if cur < need_end or len(tokens) < MINSIG:
            continue
        if cands is None:
            cands = find_all(tokens)
        else:
            cands = [c for c in cands if matches_at(c, tokens, old)]
        if len(cands) == 1:
            if cands[0] != start:
                return None, 'unique match is not the symbol (%X vs %X): image bytes differ from the IDB?' % (cands[0], start)
            return tokens, start
        if len(cands) == 0:
            return None, 'signature matches nowhere (IDB bytes differ from the image?)'


def prev_starts(ea, minea, count):
    out = [ea]
    cur = ea
    for _ in range(count):
        p = idc.prev_head(cur, minea)
        if p == idaapi.BADADDR or p >= cur or not idc.is_code(idc.get_full_flags(p)):
            break
        out.append(p)
        cur = p
    return out


def func_start(ea):
    f = idaapi.get_func(ea)
    return f.start_ea if f else max(BASE, ea - 0x40)


def sig_text(tokens):
    return ' '.join('??' if t is None else '%02X' % t for t in tokens)


def sig_for_address(ea, forward_only=False):
    """(tokens, start, reason) for a code address; tries earlier starts when not unique"""
    n = insn_len(ea)
    if n <= 0:
        return None, 0, 'cannot decode at %X' % ea
    starts = [ea] if forward_only else prev_starts(ea, func_start(ea), MAXBACK)
    last = ''
    for s in starts:
        tokens, res = build_sig(s, ea + n)
        if tokens is not None:
            return tokens, s, ''
        last = res
    return None, 0, last


# ---- per kind -------------------------------------------------------------------------------------
def with_literal_disp(fn, *args):
    """run fn with displacements kept literal (more specific; used when the wildcarded form is ambiguous)"""
    global WILD_DISP
    WILD_DISP = False
    try:
        return fn(*args)
    finally:
        WILD_DISP = True


def gen_via_call(name, f):
    """a function that is not unique by its own bytes: find it through a unique CALL to it"""
    best, refs = None, 0
    for xr in idautils.XrefsTo(f, 0):
        x = xr.frm
        if not in_exec(x):
            continue
        b = fb(x, 5)
        if b is None or b[0] != 0xE8:
            continue
        if (x + 5 + int.from_bytes(b[1:5], 'little', signed=True)) & 0xFFFFFFFF != f:
            continue
        refs += 1
        if refs > 12:
            break
        for s in prev_starts(x, func_start(x), MAXBACK):
            tokens, res = build_sig(s, x + 5)
            if tokens is not None:
                cand = (len(tokens) + 4 * (x - s), tokens, s, x - s)
                if best is None or cand[0] < best[0]:
                    best = cand
                break
    if best is None:
        return None
    _, tokens, s, at = best
    return 'call|%s|%s|%X|%X|%X' % (name, sig_text(tokens), at, s, f)


FUNC_BY_ADDR = {}     # address -> symbol name, filled in main()
VMT_BY_ADDR = {}      # VMT address -> symbol name (from the source list), filled in main()
PENDING_EXTRA = []    # extra table records a symbol needs (synthesized VMT entries)


def vmt_name_for(v):
    """symbol name of the VMT at v; synthesizes VMT_<Class> (and the record for it) when the source
    list has none"""
    if v in VMT_BY_ADDR:
        return VMT_BY_ADDR[v]
    cls = class_name_at(v)
    vname = 'VMT_%s' % cls
    PENDING_EXTRA.append('vmt|%s|%s|||%X' % (vname, cls, v))
    return vname


def gen_via_vmt(name, f):
    """a virtual method: the function is the pointer stored in a slot of its class's VMT"""
    for xr in idautils.XrefsTo(f, 0):
        d = xr.frm
        if not (BASE <= d < IMG_HI) or ida_bytes.get_dword(d) != f:
            continue
        v = find_vmt_for_slot(d)
        if v is None or d - v >= 0x400:
            continue
        return 'vfunc|%s|%s|%X||%X' % (name, vmt_name_for(v), d - v, f)
    return None


def gen_func(name, ea):
    # Import thunks are shorter than MINSIG and need their exact import-cell
    # operand to be unique. This is a signature for this TDS, not portable
    # across builds; the next table is generated from its own executable.
    raw = fb(ea, 8)
    if raw is not None and raw[:2] == b'\xff\x25' and find_all(list(raw)) == [ea]:
        return 'func|%s|%s|0|%X|%X' % (name, sig_text(list(raw)), ea, ea), ''
    tokens, start, why = sig_for_address(ea, forward_only=True)
    if tokens is None:
        tokens, start, why2 = with_literal_disp(sig_for_address, ea, True)
    if tokens is not None:
        return 'func|%s|%s|0|%X|%X' % (name, sig_text(tokens), start, ea), ''
    rec = gen_via_vmt(name, ea)          # virtual methods: robust, found by class name
    if rec is not None:
        return rec, ''
    rec = gen_via_call(name, ea)
    if rec is not None:
        return rec, ''
    # Identical VM arithmetic prologues may exceed SIGMAX. A unique interior
    # instruction still identifies the entry through a signed bias.
    fn = idaapi.get_func(ea)
    if fn is not None and fn.start_ea == ea:
        for anchor in list(idautils.FuncItems(ea))[1:]:
            if not idc.is_code(idc.get_full_flags(anchor)):
                continue
            inside, start, _ = sig_for_address(anchor, forward_only=True)
            if inside is not None:
                return 'func|%s|%s|%X|%X|%X' % (name, sig_text(inside), (ea-start)&0xFFFFFFFF, start, ea), ''
    return None, why + ' (also no VMT slot / unique call reference)'


def gen_site(name, ea):
    tokens, start, why = sig_for_address(ea)
    if tokens is None:
        tokens, start, why2 = with_literal_disp(sig_for_address, ea)
    if tokens is not None:
        return 'func|%s|%s|%X|%X|%X' % (name, sig_text(tokens), ea - start, start, ea), ''
    f = func_start(ea)
    if f in FUNC_BY_ADDR and 0 <= ea - f < 0x1000:
        return 'alias|%s|%s|%X||%X' % (name, FUNC_BY_ADDR[f], ea - f, ea), ''
    # A repeated site may have no standalone source symbol for its owner.
    # Keep an exact-build unique owner prefix, as the accepted site helpers
    # did; the whole owner is also covered by the generated fingerprint.
    fn = idaapi.get_func(ea)
    if fn is not None:
        for length in range(MINSIG, min(MAXSIG, fn.end_ea-f)+1, 4):
            raw = fb(f, length)
            if raw is not None and find_all(list(raw)) == [f]:
                return 'func|%s|%s|%X|%X|%X' % (name, sig_text(list(raw)), ea-f, f, ea), ''
    return None, why


def operand_for_global(x, g):
    insn = ida_ua.insn_t()
    n = ida_ua.decode_insn(insn, x)
    if n <= 0:
        return None
    raw = fb(x, n)
    if raw is None:
        return None
    for op in insn.ops:
        if op.type == ida_ua.o_void:
            break
        if op.type in (ida_ua.o_mem, ida_ua.o_imm, ida_ua.o_displ) and op.offb and n - op.offb >= 4:
            if le32(raw, op.offb) == g:
                return op.offb, n
    return None


def gen_global(name, g):
    best = None
    refs = 0
    for xr in idautils.XrefsTo(g, 0):
        x = xr.frm
        if not in_exec(x) or not idc.is_code(idc.get_full_flags(x)):
            continue
        opn = operand_for_global(x, g)
        if opn is None:
            continue
        refs += 1
        if refs > MAXREFS:
            break
        offb, n = opn
        for s in prev_starts(x, func_start(x), MAXBACK):
            tokens, res = build_sig(s, x + n)
            if tokens is not None:
                cand = (len(tokens) + 4 * (x - s), tokens, s, (x - s) + offb)
                if best is None or cand[0] < best[0]:
                    best = cand
                break
        if best is not None and best[0] <= 24:
            break
    if best is None:
        return None, ('no usable code reference' if refs == 0 else 'no unique signature around %d code references' % refs)
    _, tokens, s, at = best
    return 'abs|%s|%s|%X|%X|%X' % (name, sig_text(tokens), at, s, g), ''


def class_name_at(vmt):
    sp = ida_bytes.get_dword(vmt - 0x2C)
    if sp < IMG_LO or sp >= IMG_HI:
        return None
    ln = ida_bytes.get_byte(sp)
    raw = ida_bytes.get_bytes(sp + 1, ln)
    if not raw or ln == 0:
        return None
    try:
        s = raw.decode('ascii')
    except Exception:
        return None
    return s if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', s) else None


def gen_vmt(name, va):
    if ida_bytes.get_dword(va - 0x4C) != va:
        return None, 'vmtSelfPtr check failed (not a Delphi VMT start?)'
    cls = class_name_at(va)
    if not cls:
        return None, 'cannot read the class name'
    return 'vmt|%s|%s|||%X' % (name, cls, va), ''


def find_vmt_for_slot(slot):
    v = slot - (slot % 4)
    for _ in range(0x400 // 4):
        if ida_bytes.get_dword(v - 0x4C) == v and class_name_at(v):
            return v
        v -= 4
    return None


# ---- main ---------------------------------------------------------------------------------------------
# Resumable: the MCP call has a time limit, so the run works for TIME_BUDGET seconds, stores every
# finished symbol in gen_cache.json and stops; call it again until it reports COMPLETE (then the
# table and the report are written). Delete gen_cache.json to start over (after changing this
# script's logic -- bump CACHE_VER -- or the IDB).
TIME_BUDGET = 35
CACHE = os.path.join(OUTDIR, 'gen_cache.json')
CACHE_VER = 5


def compute(kind, name, ea, ex):
    """-> (record or None, reason, [extra records])"""
    del PENDING_EXTRA[:]
    try:
        if kind == 'func':
            rec, why = gen_func(name, ea)
        elif kind == 'site':
            rec, why = gen_site(name, ea)
        elif kind == 'global':
            rec, why = gen_global(name, ea)
        elif kind == 'vmt':
            rec, why = gen_vmt(name, ea)
        elif kind == 'alias':
            rec, why = 'alias|%s|%s|%s||%X' % (name, ex[0], ex[1], ea), ''
        elif kind == 'body':
            # `body|<name>|<function address>|<base symbol>`: fingerprint of the function's bytes (see gh_symbols.pas)
            fn = idaapi.get_func(ea)
            if fn is None or fn.start_ea != ea:
                rec, why = None, 'no function starts at %X' % ea
            else:
                ln = fn.end_ea - fn.start_ea
                raw = fb(ea, ln)
                if raw is None:
                    rec, why = None, 'function bytes are outside the executable sections'
                else:
                    h = 0x811C9DC5
                    for c in raw:
                        h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF
                    rec, why = 'body|%s|%s|%X||%X' % (name, ex[0], ln, h), ''
        elif kind == 'vslot':
            # RTL virtual slots may precede their VMT (-8 FreeInstance).
            # An explicit source anchor avoids selecting a previous class.
            explicit = [(va, nm) for va, nm in VMT_BY_ADDR.items() if ex and nm == ex[0]]
            if explicit:
                assert len(explicit) == 1 and len(ex) >= 2
                v = explicit[0][0]
                offset = int(ex[1], 16) & 0xFFFFFFFF
                assert ((v + offset) & 0xFFFFFFFF) == ea
            else:
                v = find_vmt_for_slot(ea)
            if v is None:
                rec, why = None, 'no VMT found below the slot'
            else:
                vname = vmt_name_for(v)
                rec, why = 'vslot|%s|%s|%X||%X' % (name, vname, (ea - v) & 0xFFFFFFFF, ea), ''
        elif kind == 'vfunc':
            # a virtual method named by its VMT SLOT address: the function is whatever the slot stores (the table
            # keeps the slot, so an inherited base stub or an override is followed without a code signature)
            v = find_vmt_for_slot(ea)
            if v is None:
                rec, why = None, 'no VMT found below the slot'
            else:
                rec, why = 'vfunc|%s|%s|%X||%X' % (name, vmt_name_for(v), ea - v, ida_bytes.get_dword(ea)), ''
        else:
            rec, why = None, 'unknown kind %s' % kind
    except Exception as e:      # one bad symbol must not stop the run
        rec, why = None, 'exception: %r' % (e,)
    return rec, why, list(PENDING_EXTRA)


def main():
    import json
    t0 = time.time()
    items = []
    with open(SRC, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if not line.strip() or line.startswith('#'):
                continue
            p = line.split('|')
            items.append((p[0], p[1], int(p[2], 16), p[3:]))

    cache = {}
    if os.path.exists(CACHE):
        with open(CACHE, encoding='utf-8') as f:
            c = json.load(f)
        if c.get('ver') == CACHE_VER and c.get('tds') == TDS:
            cache = c['items']

    if not cache:
        ndiff, first = idb_vs_file()
        print('IDB vs file: %d differing code bytes %s' % (ndiff, ['%X' % a for a in first]))

    for kind, name, ea, ex in items:
        if kind == 'vmt':
            VMT_BY_ADDR[ea] = name
        if kind == 'func':
            FUNC_BY_ADDR[ea] = name

    done_now = 0
    for kind, name, ea, ex in items:
        key = '%s|%s|%X' % (kind, name, ea)
        if key in cache:
            continue
        if time.time() - t0 > TIME_BUDGET:
            break
        rec, why, extra = compute(kind, name, ea, ex)
        cache[key] = {'rec': rec, 'why': why, 'extra': extra}
        done_now += 1

    with open(CACHE, 'w', encoding='utf-8') as f:
        json.dump({'ver': CACHE_VER, 'tds': TDS, 'items': cache}, f)

    remaining = sum(1 for kind, name, ea, ex in items if '%s|%s|%X' % (kind, name, ea) not in cache)
    if remaining:
        print('INCOMPLETE: %d of %d done (+%d this call, %.1f s) -- call again' % (
            len(items) - remaining, len(items), done_now, time.time() - t0))
        return

    lines, fails, extra_vmts, counts = [], [], set(), {}
    for kind, name, ea, ex in items:
        r = cache['%s|%s|%X' % (kind, name, ea)]
        if r['rec'] is None:
            fails.append((kind, name, ea, r['why']))
        else:
            lines.append((kind, r['rec']))
            counts[kind] = counts.get(kind, 0) + 1
            for e in r['extra']:
                extra_vmts.add(e)

    # ---- fingerprints: every function that holds a code symbol (entry, site, alias, body, virtual-slot target) ----
    # `fp|VA|length|FNV-1a|name` -- the game checks the live bytes of the whole function against it BEFORE any hook is placed
    # (the table is only used for the exact build it was made from, so absolute VA and plain bytes are right).
    import ida_funcs
    fps = {}
    for kind, name, ea, ex in items:
        if kind not in ('func', 'site', 'alias', 'body', 'vfunc') or ('%s|%s|%X' % (kind, name, ea)) not in cache \
                or cache['%s|%s|%X' % (kind, name, ea)]['rec'] is None:
            continue
        a = ea
        if kind == 'vfunc':
            a = ida_bytes.get_dword(ea)           # the slot stores the virtual method
        fn = ida_funcs.get_func(a)
        if fn is None or fn.start_ea in fps:
            continue
        data = fb(fn.start_ea, fn.end_ea - fn.start_ea)
        if data is None or not data:
            continue
        h = 0x811C9DC5
        for b in data:
            h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
        fps[fn.start_ea] = (len(data), h, (idc.get_func_name(fn.start_ea) or ('sub_%X' % fn.start_ea))[:63])

    out_tbl = os.path.join(OUTDIR, 'SolSymbols.%08X.gsym' % TDS)
    # Group membership and build facts are maintained in the existing table.
    # Keep them when regenerating signatures for the same TDS.
    metadata = []
    if os.path.isfile(out_tbl):
        with open(out_tbl, 'r', encoding='ascii') as old:
            metadata = [line.rstrip('\n') for line in old
                        if line.startswith(('grp|', 'fact|', 'const|'))]
    with open(out_tbl, 'w', encoding='ascii', newline='\n') as f:
        f.write('# SolSymbols table, build TDS %08X, image %s\n' % (TDS, EXE_PATH))
        f.write('# GENERATED by tools\\gen_gsym.py from tables\\symbols.src -- do not hand-edit.\n')
        f.write('# Columns: kind|name|arg1|arg2|match_va|expect_va   (see DLL\\core\\gh_symbols.pas)\n')
        f.write('SOLSYM|1|build=%08X\n' % TDS)
        for rec in sorted(extra_vmts):
            f.write(rec + '\n')
        for tkind in ('vmt', 'vslot', 'vfunc', 'alias', 'func', 'call', 'abs', 'body'):
            f.write('\n# ---- %s\n' % tkind)
            for k, rec in lines:
                if rec.split('|', 1)[0] == tkind:
                    f.write(rec + '\n')
        f.write('\n# ---- fp  (fp|VA|length|FNV-1a|function)\n')
        for va in sorted(fps):
            ln, h, nm = fps[va]
            f.write('fp|%X|%d|%08X|%s\n' % (va, ln, h, nm.replace('|', '_')))
        if metadata:
            f.write('\n# ---- retained group and build facts\n')
            for line in metadata:
                f.write(line + '\n')

    out_rep = os.path.join(OUTDIR, 'SolSymbols.%08X.report.txt' % TDS)
    with open(out_rep, 'w', encoding='utf-8', newline='\n') as f:
        f.write('# generated %s, %d symbols in, %d ok, %d failed\n' % (
            time.strftime('%Y-%m-%d %H:%M:%S'), len(items), len(lines), len(fails)))
        for kind, name, ea, why in fails:
            f.write('%-7s %-48s %06X  %s\n' % (kind, name, ea, why))

    print('COMPLETE. TDS %08X: %d symbols, %d ok %s, %d failed' % (TDS, len(items), len(lines), counts, len(fails)))
    for kind, name, ea, why in fails[:40]:
        print('  FAIL %-6s %-44s %06X %s' % (kind, name, ea, why))
    print('table:', out_tbl)


main()
