"""fndrift.py -- compare two behaviour fingerprints (fn_fingerprint.py dumps of the OLD and the NEW build) and list the functions
whose RULES may have changed: a callee added / removed, a constant that appears on one side only, a string literal that differs.
Register allocation, frame size and instruction order do not matter (that is what an O-/O+ rebuild changes).

    py -3.14 fndrift.py fp_old.json fp_new.json [--only NAME_SUBSTR ...]
The verdict per function: SAME (identical sets), MINOR/CONSTS (only constants differ: an O-/O+ rebuild lowers `case` and folds constants
differently; --consts lists them), CHANGED (the set of the game's own named callees differs: a call was added or removed) -- CHANGED is what
to read in the decomp source (semdiff.py shows the text diff). String literals are not part of the verdict: the two IDBs
recognise them differently.
"""
import collections, json, sys


def multiset(a):
    return collections.Counter(a)


def main():
    old = json.load(open(sys.argv[1])); new = json.load(open(sys.argv[2]))
    only = [x for i, x in enumerate(sys.argv) if i > 3 and sys.argv[i - 1] == '--only'] if '--only' in sys.argv else []
    rows = []
    for name, a in old.items():
        b = new.get(name)
        if b is None:
            rows.append(('MISSING', name, ['not in the new dump'])); continue
        why = []
        # RTL helpers (@WStrClr vs @WStrArrayClr ...) and unnamed callees depend on the compiler and on how much of the IDB is named:
        # only the GAME's own named callees decide
        ca = {c for c in a['calls'] if not c.startswith('@') and c != 'sub'}
        cb = {c for c in b['calls'] if not c.startswith('@') and c != 'sub'}
        if ca != cb:
            why.append('calls -%s +%s' % (sorted(ca - cb)[:4], sorted(cb - ca)[:4]))
        sa, sb = set(a['strs']), set(b['strs'])       # informational: the two IDBs recognise string literals differently
        sdiff = sa != sb
        ma, mb = multiset(a['imms']), multiset(b['imms'])
        da, db = ma - mb, mb - ma
        nconst = sum(da.values()) + sum(db.values())
        if nconst:
            why.append('consts -%s +%s' % (sorted(da)[:6], sorted(db)[:6]))
        fa, fb = set(a['flts']), set(b['flts'])
        if fa != fb:
            why.append('floats differ (%d vs %d)' % (len(fa), len(fb)))
        if not why:
            rows.append(('SAME', name, []))
        elif ca != cb:
            rows.append(('CHANGED', name, why))
        elif nconst >= 3 or fa != fb:
            rows.append(('CONSTS', name, why))
        else:
            rows.append(('MINOR', name, why))
    cnt = collections.Counter(r[0] for r in rows)
    for v, n, w in rows:
        if v in ('CHANGED', 'MISSING', 'CONSTS' if '--consts' in sys.argv else 'MISSING') and (not only or any(o in n for o in only)):
            print('%-8s %-52s %s' % (v, n, ' | '.join(w)))
    print('FNDRIFT: %d functions: %s' % (len(rows), dict(cnt)))


main()
