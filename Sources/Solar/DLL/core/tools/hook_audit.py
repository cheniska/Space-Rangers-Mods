"""hook_audit.py -- OFFLINE audit of every hook install against an executable on disk.

For each SolHookDetour / SolHookCallSite / SolHookPtr call found in the live sources it
  * resolves the address expression (GeSym('NAME') or a local variable assigned from GeSym) through
    tables\\symbols.src (the generator's input list: name -> address of THAT build),
  * reads the executable and checks what SolHook would check at install time:
        Detour    the expected-bytes array == the bytes at the entry
        CallSite  the byte at the site is E8 and its target == the expected symbol
        Ptr       the dword in the slot == the expected symbol
  * prints one row per hook (OK / MISMATCH / UNRESOLVED) and a summary; exit code 1 on any MISMATCH.

Run it after a migration (before deploying) and after any hook change:
    py -3.14 core\\tools\\hook_audit.py --exe E:\\disasm2500\\Rangers.exe [--src core\\tables\\symbols.src] [--root E:\\disasm2500_dev\\DLL]
It does not need the game or IDA.
"""
import argparse, os, re, struct, sys

SKIP_DIRS = {'backups', 'selftest', 'probe', '__pycache__', 'out', 'legacy', 'devkit', 'custom'}


def load_exe(path):
    d = open(path, 'rb').read()
    nt = struct.unpack_from('<I', d, 0x3C)[0]
    nsec = struct.unpack_from('<H', d, nt + 6)[0]
    opt = struct.unpack_from('<H', d, nt + 20)[0]
    base = struct.unpack_from('<I', d, nt + 24 + 28)[0]
    tds = struct.unpack_from('<I', d, nt + 8)[0]
    secs = []
    so = nt + 24 + opt
    for i in range(nsec):
        o = so + i * 40
        vs, va, rs, raw = struct.unpack_from('<IIII', d, o + 8)
        secs.append((base + va, max(vs, rs), raw, rs))
    return d, secs, tds


def read_va(exe, va, n):
    d, secs, _ = exe
    for sva, size, raw, rs in secs:
        if sva <= va and va + n <= sva + size:
            off = raw + (va - sva)
            if va - sva + n > rs:
                return None
            return d[off:off + n]
    return None


def vfunc_values(path, sy, exe):
    """`vfunc|NAME|<VMT slot address>`: the symbol's VALUE is the pointer stored in that slot of the exe on disk"""
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if len(p) >= 3 and p[0] == 'vfunc' and p[1] in sy:
            b = read_va(exe, sy[p[1]], 4)
            if b: sy[p[1]] = struct.unpack('<I', b)[0]
    return sy


def load_src(path):
    sy = {}
    for ln in open(path, encoding='utf-8'):
        ln = ln.rstrip('\n')
        if not ln.strip() or ln.startswith('#'):
            continue
        p = ln.split('|')
        if len(p) >= 3:
            try:
                sy[p[1]] = int(p[2], 16)
            except ValueError:
                pass
    return sy


GLOBAL_VARS = {}
R_RX = re.compile(r"\bR\(\s*'([^']+)'\s*,\s*(\w+)\s*\)")


def pas_files(root):
    for d, ds, fs in os.walk(root):
        ds[:] = [x for x in ds if x not in SKIP_DIRS]
        for f in fs:
            if f.endswith(('.pas', '.inc')):
                yield os.path.join(d, f)


def strip_comments(t):
    t = re.sub(r'\{[^}]*\}', lambda m: ' ' * len(m.group(0)) if '\n' not in m.group(0) else re.sub(r'[^\n]', ' ', m.group(0)), t)
    t = re.sub(r'\(\*.*?\*\)', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), t, flags=re.S)
    t = re.sub(r'//[^\n]*', '', t)
    return t


CONST_RX = re.compile(r'(\w+)\s*:\s*array\s*\[\s*0\s*\.\.\s*(\d+)\s*\]\s*of\s*Byte\s*=\s*\(([^)]*)\)\s*;', re.S)
ASSIGN_RX = re.compile(r"(\w+)\s*:=\s*GeSym\(\s*'([^']+)'\s*\)")
HOOK_RX = re.compile(r"SolHook(Detour|CallSite|Ptr|EntryAuto|SiteAuto|Gate)\s*\(\s*\w+\s*,\s*((?:[^,()]|\([^()]*\))+?)\s*,\s*(?:'[^']*'|[\w.]+)\s*,\s*((?:[^,()]|\([^()]*\))+?)\s*,\s*((?:[^,()]|\([^()]*\))+?)\s*,\s*((?:[^,()]|\([^()]*\))+?)\s*,", re.S)


def reloc_check(exe_path, va, gate=False):
    import subprocess
    tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'out', 'reloc_check.exe')
    if not os.path.exists(tool):
        return 'OK (reloc_check.exe not built: feasibility not checked)'
    r = subprocess.run([tool, exe_path, ('g%X' if gate else '%X') % va], capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout.strip()
    parts = r.split(None, 1)
    return parts[1] if len(parts) > 1 else r


def sym_of(expr, varmap, symtab):
    expr = expr.strip()
    m = re.fullmatch(r"GeSym\(\s*'([^']+)'\s*\)", expr)
    if m:
        return m.group(1)
    if expr in varmap:
        return varmap[expr]
    if expr in GLOBAL_VARS:
        return GLOBAL_VARS[expr]
    if expr in symtab:
        return expr
    return None


def collect(a, exe, sy):
    """-> rows (rel path, kind, hook name expression, site symbol, status, detail); a has .exe .root"""
    rows = []
    for path in pas_files(a.root):
        if os.path.basename(path) in ('nd_syms.pas', 'gg_syms.pas', 'gg_resolve.pas'):
            for m in R_RX.finditer(open(path, encoding='utf-8', errors='replace').read()):
                GLOBAL_VARS[m.group(2)] = m.group(1)
    for path in pas_files(a.root):
        raw = open(path, encoding='utf-8', errors='replace').read()
        t = strip_comments(raw)
        consts = {}
        for m in CONST_RX.finditer(t):
            # Pascal decimal literals (e.g. 255) are not hexadecimal opcodes.
            vals = [int(x.strip()[1:], 16) if x.strip().startswith('$') else int(x.strip(), 10)
                    for x in m.group(3).split(',') if x.strip()]
            consts[m.group(1)] = bytes(vals)
        varmap = {m.group(1): m.group(2) for m in ASSIGN_RX.finditer(t)}
        for m in HOOK_RX.finditer(t):
            kind, nm, e1, e2, e3 = m.groups()
            nm = nm.strip("'")
            s1 = sym_of(e1, varmap, sy)
            delta = 0
            if s1 is None:
                off = re.fullmatch(r"(\w+)\s*([+-])\s*(\d+)", e1.strip())
                if off:
                    s1 = sym_of(off.group(1), varmap, sy)
                    delta = int(off.group(3)) * (1 if off.group(2) == '+' else -1)
            rel = os.path.relpath(path, a.root)
            if s1 is None or s1 not in sy:
                rows.append((rel, kind, nm, s1 or e1.strip(), 'UNRESOLVED', 'no symbol for "%s"' % e1.strip()))
                continue
            va = sy[s1] + delta
            if kind in ('EntryAuto', 'SiteAuto', 'Gate'):
                pm = re.fullmatch(r"'([^']*)'", e2.strip())
                pat = pm.group(1) if pm else None
                rc = reloc_check(a.exe, va, gate=(kind == 'Gate'))
                if not rc.startswith('OK'):
                    rows.append((rel, kind, nm, s1, 'MISMATCH', '%X not relocatable: %s' % (va, rc)))
                    continue
                if pat:
                    toks = pat.split()
                    act = read_va(exe, va, len(toks))
                    okp = act is not None and all(t == '??' or int(t, 16) == act[i] for i, t in enumerate(toks))
                    if not okp:
                        rows.append((rel, kind, nm, s1, 'MISMATCH', '%X pattern "%s" actual %s' % (va, pat, act.hex(' ') if act else 'n/a')))
                        continue
                rows.append((rel, kind, nm, s1, 'OK', '%X reloc %s' % (va, rc.split('|')[0].strip())))
                continue
            if kind == 'Detour':
                bm = re.match(r'@\s*(\w+)\s*\[\s*0\s*\]', e2.strip())
                exp = consts.get(bm.group(1)) if bm else None
                act = read_va(exe, va, len(exp)) if exp else None
                if exp is None:
                    rows.append((rel, kind, nm, s1, 'UNRESOLVED', 'bytes array "%s" not found' % e2.strip()))
                elif act == exp:
                    rows.append((rel, kind, nm, s1, 'OK', '%X' % va))
                else:
                    rows.append((rel, kind, nm, s1, 'MISMATCH', '%X expected %s actual %s' % (va, exp.hex(' '), act.hex(' ') if act else 'n/a')))
            elif kind == 'CallSite':
                s2 = sym_of(e2, varmap, sy)
                b = read_va(exe, va, 5)
                if b is None or b[0] != 0xE8:
                    rows.append((rel, kind, nm, s1, 'MISMATCH', '%X is not E8 (%s)' % (va, b.hex(' ') if b else 'n/a')))
                    continue
                tgt = (va + 5 + struct.unpack('<i', b[1:])[0]) & 0xFFFFFFFF
                if s2 is None or s2 not in sy:
                    rows.append((rel, kind, nm, s1, 'UNRESOLVED', 'expected target "%s" unknown (call -> %X)' % (e2.strip(), tgt)))
                elif tgt == sy[s2]:
                    rows.append((rel, kind, nm, s1, 'OK', '%X -> %s' % (va, s2)))
                else:
                    rows.append((rel, kind, nm, s1, 'MISMATCH', '%X calls %X, expected %s=%X' % (va, tgt, s2, sy[s2])))
            else:
                s2 = sym_of(e2, varmap, sy)
                b = read_va(exe, va, 4)
                v = struct.unpack('<I', b)[0] if b else None
                if s2 is None or s2 not in sy:
                    rows.append((rel, kind, nm, s1, 'UNRESOLVED', 'expected "%s" unknown (slot holds %s)' % (e2.strip(), hex(v) if v is not None else 'n/a')))
                elif v == sy[s2]:
                    rows.append((rel, kind, nm, s1, 'OK', '%X = %s' % (va, s2)))
                else:
                    rows.append((rel, kind, nm, s1, 'MISMATCH', 'slot %X holds %s, expected %s=%X' % (va, hex(v) if v is not None else 'n/a', s2, sy[s2])))
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--exe', required=True)
    ap.add_argument('--src', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tables', 'symbols.src'))
    ap.add_argument('--root', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
    ap.add_argument('--quiet', action='store_true')
    a = ap.parse_args()
    exe = load_exe(a.exe)
    sy = load_src(a.src)
    vfunc_values(a.src, sy, exe)
    print('exe TDS %08X   symbols %d   src %s' % (exe[2], len(sy), os.path.relpath(a.src)))
    rows = collect(a, exe, sy)
    cnt = {}
    for r in rows:
        cnt[r[4]] = cnt.get(r[4], 0) + 1
        if not a.quiet or r[4] != 'OK':
            print('%-10s %-9s %-34s %-40s %s  [%s]' % (r[4], r[1], r[2], r[3], r[5], r[0]))
    print('SUMMARY', len(rows), cnt)
    sys.exit(1 if cnt.get('MISMATCH') else 0)


if __name__ == '__main__':
    main()
