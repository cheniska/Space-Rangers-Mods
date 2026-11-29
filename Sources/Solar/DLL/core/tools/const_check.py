"""const_check.py -- compares the CONTENT of the data symbols that are constants (K_* 80-bit floats, D_* strings, CR_* class cells'
targets are checked structurally elsewhere) between two builds: the old exe + old symbols.src vs the new exe + new symbols.src.
A symbol that points at different bytes in the new build means the migrated address is wrong (or the constant really changed).
    py -3.14 const_check.py --old-exe Rangers_old.exe --old-src tables\\symbols.6A7AFC5C.src --new-exe Rangers.exe --new-src tables\\symbols.src
"""
import argparse, os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import importlib.util
spec = importlib.util.spec_from_file_location('ha', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'hook_audit.py'))


def load_exe(path):
    d = open(path, 'rb').read()
    nt = struct.unpack_from('<I', d, 0x3C)[0]
    nsec = struct.unpack_from('<H', d, nt + 6)[0]
    opt = struct.unpack_from('<H', d, nt + 20)[0]
    base = struct.unpack_from('<I', d, nt + 24 + 28)[0]
    secs = []
    so = nt + 24 + opt
    for i in range(nsec):
        o = so + i * 40
        vs, va, rs, raw = struct.unpack_from('<IIII', d, o + 8)
        secs.append((base + va, max(vs, rs), raw, rs))
    return d, secs


def read(exe, va, n):
    d, secs = exe
    for sva, size, raw, rs in secs:
        if sva <= va and va + n <= sva + size and va - sva + n <= rs:
            return d[raw + va - sva: raw + va - sva + n]
    return None


def src(path):
    out = {}
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 3:
            continue
        try:
            out[p[1]] = (p[0], int(p[2], 16))
        except ValueError:
            pass
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--old-exe', required=True); ap.add_argument('--old-src', required=True)
    ap.add_argument('--new-exe', required=True); ap.add_argument('--new-src', required=True)
    a = ap.parse_args()
    eo, en = load_exe(a.old_exe), load_exe(a.new_exe)
    so, sn = src(a.old_src), src(a.new_src)
    bad = ok = 0
    for name, (kind, va) in so.items():
        if kind not in ('global', 'alias') or not name.startswith(('K_', 'D_', 'TRW_C')):
            continue
        if name not in sn:
            print('MISSING in new:', name); bad += 1; continue
        n = 10 if name.startswith(('K_', 'TRW_C')) else 24
        bo, bn = read(eo, va, n), read(en, sn[name][1], n)
        if bo == bn and bo is not None:
            ok += 1
        else:
            bad += 1
            print('DIFF %-30s old %X %s | new %X %s' % (name, va, bo.hex() if bo else None, sn[name][1], bn.hex() if bn else None))
    print('constants identical: %d, different: %d' % (ok, bad))
    sys.exit(1 if bad else 0)


main()
