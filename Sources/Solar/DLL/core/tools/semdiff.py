"""semdiff.py -- did the LOGIC of the functions we hook / transcribe change between two builds?

The address-level checks (hook_audit, gsym_check) prove that a hook lands on the right instruction; they cannot see that the game's
own rule inside the function was edited. The decompilation project (pakompom/SpaceRangersHD_decomp) keeps the Pascal source of every
build, with a `{ @routine $ADDR Name }` marker in front of every routine. This tool

  1. takes the symbols we depend on (kinds func / site / vslot / body of symbols.src of the OLD build; a site belongs to the routine
     whose marker is the last one at or before it),
  2. finds those routines in the OLD and in the NEW revision of the decomp (paired by routine name -- the names survive a rebuild),
  3. normalizes the text (comments, case, whitespace, redundant parentheses) and compares,
  4. prints the changed ones, most changed first, with a short diff; routines changed by the commits given in --known (the
     "intentional fix" commits the decomp author isolates) are tagged KNOWN.

Usage:
    py -3.14 semdiff.py --repo <decomp checkout> --old <rev> --new <rev> --old-src tables\\symbols.6A7AFC5C.src [--known 198c4c8] [--all] [--diff N]
Exit code 0 always (it is a review aid); the last line is a summary.
"""
import argparse, collections, difflib, re, subprocess, sys

MARK = re.compile(r'^\{\s*@routine\s+\$([0-9A-Fa-f]+)\s+(\S+)\s*\}', re.M)


def git(repo, *a, text=True):
    r = subprocess.run(['git', '-C', repo] + list(a), capture_output=True)
    if r.returncode != 0:
        raise SystemExit('git %s failed: %s' % (' '.join(a), r.stderr.decode('utf-8', 'replace')[:300]))
    return r.stdout.decode('cp1251', 'replace') if text else r.stdout


def read_tree(repo, rev):
    """{path: text} of source/**/*.pas at a revision, through ONE git process"""
    paths = [p for p in git(repo, 'ls-tree', '-r', '--name-only', rev, 'source').split('\n') if p.endswith('.pas')]
    inp = ''.join('%s:%s\n' % (rev, p) for p in paths).encode('utf-8')
    r = subprocess.run(['git', '-C', repo, 'cat-file', '--batch'], input=inp, capture_output=True)
    out, pos, files = r.stdout, 0, {}
    for p in paths:
        nl = out.index(b'\n', pos)
        hdr = out[pos:nl].split()
        size = int(hdr[2])
        files[p] = out[nl + 1: nl + 1 + size].decode('cp1251', 'replace')
        pos = nl + 1 + size + 1
    return files


def routines(files):
    """{name: (path, addr, text)}"""
    res = {}
    for path, t in files.items():
        ms = list(MARK.finditer(t))
        for i, m in enumerate(ms):
            end = ms[i + 1].start() if i + 1 < len(ms) else len(t)
            res[m.group(2)] = (path, int(m.group(1), 16), t[m.end():end])
    return res


def normalize(body):
    s = re.sub(r'\(\*.*?\*\)', ' ', body, flags=re.S)
    s = re.sub(r'\{[^}]*\}', ' ', s)
    s = re.sub(r'//[^\n]*', ' ', s)
    s = s.lower()
    s = re.sub(r"'(?:[^']|'')*'", "'s'", s)          # string literals: only their presence matters
    s = re.sub(r'\$([0-9a-f]+)', lambda m: str(int(m.group(1), 16)), s)   # hex -> decimal
    s = re.sub(r'\s+', ' ', s)
    s = re.sub(r'\s*([:;,()=<>+\-*/\[\]])\s*', r'\1', s)
    return s.strip()


def tokens(s):
    return re.findall(r"[a-z_][a-z0-9_.]*|\d+|[^\sa-z0-9_]", s)


def load_symbols(path):
    out = []
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 3:
            continue
        try:
            out.append((p[0], p[1], int(p[2], 16)))
        except ValueError:
            pass
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', required=True)
    ap.add_argument('--old', required=True)
    ap.add_argument('--new', required=True)
    ap.add_argument('--old-src', required=True, help='symbols.src of the OLD build (addresses of the old revision)')
    ap.add_argument('--known', action='append', default=[], help='commit whose changed routines are intentional (repeatable)')
    ap.add_argument('--all', action='store_true', help='also list routines that did not change')
    ap.add_argument('--diff', type=int, default=6, help='diff lines to show per changed routine (0 = none)')
    ap.add_argument('--min', type=float, default=0.0, help='only routines whose token change ratio is >= this')
    a = ap.parse_args()

    ro = routines(read_tree(a.repo, a.old))
    rn = routines(read_tree(a.repo, a.new))
    by_addr = sorted((v[1], k) for k, v in ro.items())
    addrs = [x[0] for x in by_addr]
    import bisect

    def routine_at(ea, exact):
        i = bisect.bisect_right(addrs, ea) - 1
        if i < 0:
            return None
        if exact and addrs[i] != ea:
            return None
        return by_addr[i][1]

    deps = collections.OrderedDict()           # routine -> [symbols]
    for kind, name, ea in load_symbols(a.old_src):
        if kind in ('func', 'body'):
            r = routine_at(ea, True)
        elif kind in ('site', 'vslot'):
            r = routine_at(ea, False) if kind == 'site' else None
        else:
            r = None
        if r:
            deps.setdefault(r, []).append(name)

    known = set()
    for c in a.known:
        try:
            before = routines(read_tree(a.repo, c + '^'))
            after = routines(read_tree(a.repo, c))
        except SystemExit:
            continue
        for k in after:
            if k in before and normalize(before[k][2]) != normalize(after[k][2]):
                known.add(k)

    rows, same, missing = [], 0, []
    for r, syms in deps.items():
        if r not in rn:
            missing.append((r, syms))
            continue
        na, nb = normalize(ro[r][2]), normalize(rn[r][2])
        if na == nb:
            same += 1
            if a.all:
                rows.append((0.0, r, syms, None))
            continue
        ta, tb = tokens(na), tokens(nb)
        sm = difflib.SequenceMatcher(None, ta, tb, autojunk=False)
        rows.append((1.0 - sm.ratio(), r, syms, (ta, tb, sm)))
    rows.sort(key=lambda x: -x[0])

    shown = 0
    for ratio, r, syms, d in rows:
        if ratio < a.min:
            continue
        tag = 'KNOWN ' if r in known else ''
        print('%s%-52s changed %5.1f%%   symbols: %s' % (tag, r, ratio * 100, ', '.join(syms[:3]) + (' ...' if len(syms) > 3 else '')))
        if d and a.diff:
            ta, tb, sm = d
            n = 0
            for op, i1, i2, j1, j2 in sm.get_opcodes():
                if op == 'equal':
                    continue
                print('      - %s' % ' '.join(ta[max(0, i1 - 2):i2 + 2])[:150])
                print('      + %s' % ' '.join(tb[max(0, j1 - 2):j2 + 2])[:150])
                n += 1
                if n >= a.diff:
                    break
        shown += 1
    for r, syms in missing:
        print('MISSING in the new revision: %s (%s)' % (r, ', '.join(syms[:3])))
    print('SEMDIFF: %d routines checked, %d unchanged, %d changed (%d of them KNOWN), %d missing in the new revision' % (
        len(deps), same, len([x for x in rows if x[0] > 0]), len([x for x in rows if x[0] > 0 and x[1] in known]), len(missing)))


main()
