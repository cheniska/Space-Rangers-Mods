"""layout_verify.py -- struct offsets: the engine's hand-written expectations vs the decomp's `@offset` annotations (and a skeleton generator).

    py -3.14 layout_verify.py [--rev origin/main] [--decomp "E:\\mods\\space rangers\\GAMESOURCE\\SpaceRangersHD_decomp"] [--root E:\\disasm2500_dev\\DLL\\engine] < /dev/null
    py -3.14 layout_verify.py --gen TShip [--from 0x3B0 --to 0x420]                                             # Pascal skeleton from the decomp

What is compared (class + field name, case-insensitive; engine classes TGgXxx map to the decomp TXxx):
  * every  Ck(Off(@TX(nil).Field), $HEX)  /  Chk('..', Off(@TX(nil).Field), $HEX)  of the fail-closed self-check (nd_layout.pas, gg_*)
  * every  `Field: Type;  // +HEX`  declaration comment of the engine's own class/record blocks (nd_core.pas, gg_types.pas, ...)
Verdicts: OK / MISMATCH (the engine disagrees with the decomp -- fix one of them, the decomp wins until the IDB says otherwise) /
NODECOMP (class or field not in the decomp: unverified). Exit code 1 on any MISMATCH.
The decomp revision matters only for functions' @addr; field offsets did not change between the two builds (checked with --rev on both).
"""
import argparse, os, re, subprocess, sys

DEF_DECOMP = r'E:\mods\space rangers\GAMESOURCE\SpaceRangersHD_decomp'
CLS_RX = re.compile(r'^\s*(\w+)\s*=\s*(?:packed\s+)?(?:class|record|object)\b')
FLD_RX = re.compile(r'^\s*(\w+(?:\s*,\s*\w+)*)\s*:\s*[^;]+;\s*//\s*@offset\s+\$?(?:0x)?([0-9A-Fa-f]+)')
END_RX = re.compile(r'^\s*end\s*;')
SIZE_RX = re.compile(r'@size\s+\$?(?:0x)?([0-9A-Fa-f]+)')


def decomp_classes(repo, rev):
    files = subprocess.run(['git', 'ls-tree', '-r', '--name-only', rev, 'source'], cwd=repo, capture_output=True, text=True).stdout.split('\n')
    classes, sizes = {}, {}
    for f in files:
        if not f.endswith('.pas'): continue
        t = subprocess.run(['git', 'show', '%s:%s' % (rev, f)], cwd=repo, capture_output=True).stdout.decode('cp1251', 'replace')
        cur = None
        for ln in t.splitlines():
            m = CLS_RX.match(ln)
            if m and 'class;' not in ln.replace(' ', '').lower():
                cur = m.group(1)
                classes.setdefault(cur, {})
                s = SIZE_RX.search(ln)
                if s: sizes[cur] = int(s.group(1), 16)
                continue
            if cur:
                m = FLD_RX.match(ln)
                if m:
                    for nm in re.split(r'\s*,\s*', m.group(1)): classes[cur][nm.lower()] = int(m.group(2), 16)
                elif re.match(r'^\s*(procedure|function|constructor|destructor|class\s+(procedure|function))\b', ln):
                    pass
    return classes, sizes


# engine names a SUB-FIELD of a decomp record: (class, field) -> (decomp field, offset inside it); the claim is checked as record + inner
INNER = {('TGgPlanet', 'orbit'): ('orbit', 8)}   # TPolarPoint: angle +0, radius +8


def alias(cls):
    return [cls, re.sub(r'^TGg', 'T', cls)]


CK_RX = re.compile(r"Off\(@(\w+)\(nil\)\.(\w+)\)\s*,\s*\$([0-9A-Fa-f]+)")
BLK_RX = re.compile(r'^\s*(\w+)\s*=\s*(?:packed\s+)?(?:class|record|object)\b')
DECL_RX = re.compile(r'(?:^|;)\s*(\w+)\s*:\s*[^;]+;\s*//\s*\+([0-9A-Fa-f]+)')


def engine_claims(root):
    claims = []        # (file, class, field, offset, how)
    for d, ds, fs in os.walk(root):
        ds[:] = [x for x in ds if x not in ('backups', 'out', 'selftest', '__pycache__')]
        for f in fs:
            if not f.endswith('.pas'): continue
            p = os.path.join(d, f)
            cur = None
            for ln in open(p, encoding='utf-8', errors='replace'):
                for m in CK_RX.finditer(ln):
                    claims.append((f, m.group(1), m.group(2), int(m.group(3), 16), 'Ck'))
                m = BLK_RX.match(ln)
                if m: cur = m.group(1)
                elif cur:
                    if END_RX.match(ln): cur = None; continue
                    m = DECL_RX.search(ln)
                    if m and not m.group(1).startswith('_g'): claims.append((f, cur, m.group(1), int(m.group(2), 16), 'decl'))
    return claims


def gen(classes, sizes, cls, lo, hi):
    c = classes.get(cls)
    if not c: sys.exit('no class %s in the decomp' % cls)
    items = sorted((o, n) for n, o in c.items() if lo <= o < hi)
    print('{ generated from the decomp @offset annotations of %s (size %s) -- check every line against the IDB before use }' % (cls, hex(sizes[cls]) if cls in sizes else '?'))
    pos = lo
    for o, n in items:
        if o > pos: print('    _g%X: array[0..$%02X] of Byte;' % (pos, o - pos - 1))
        print('    %s: <type?>;   // +%X' % (n, o))
        pos = o + 4
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--decomp', default=DEF_DECOMP)
    ap.add_argument('--rev', default='origin/main')
    ap.add_argument('--root', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'engine'))
    ap.add_argument('--gen')
    ap.add_argument('--from', dest='lo', type=lambda x: int(x, 0), default=0)
    ap.add_argument('--to', dest='hi', type=lambda x: int(x, 0), default=0x10000)
    ap.add_argument('--quiet', action='store_true')
    a = ap.parse_args()
    classes, sizes = decomp_classes(a.decomp, a.rev)
    print('decomp %s: %d classes/records, %d fields' % (a.rev, len(classes), sum(len(v) for v in classes.values())))
    if a.gen: sys.exit(gen(classes, sizes, a.gen, a.lo, a.hi))
    cnt = {'OK': 0, 'MISMATCH': 0, 'NODECOMP': 0}
    seen = set()
    for f, cls, fld, off, how in engine_claims(a.root):
        key = (cls, fld.lower(), off)
        if key in seen: continue
        seen.add(key)
        dec = None
        for c in alias(cls):
            if c in classes and fld.lower() in classes[c]: dec = (c, classes[c][fld.lower()]); break
        if dec is None: cnt['NODECOMP'] += 1; continue
        if (cls, fld.lower()) in INNER and dec[1] + INNER[(cls, fld.lower())][1] == off: cnt['OK'] += 1
        elif dec[1] == off: cnt['OK'] += 1
        else:
            cnt['MISMATCH'] += 1
            print('MISMATCH %s.%s: engine %X (%s, %s) decomp %X (%s)' % (cls, fld, off, how, f, dec[1], dec[0]))
    print('SUMMARY', cnt)
    sys.exit(1 if cnt['MISMATCH'] else 0)


main()
