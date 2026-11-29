"""global_xref_compare.py OLD.json NEW.json -- globals whose referencing (named) functions differ between builds."""
import json, sys
o = json.load(open(sys.argv[1])); n = json.load(open(sys.argv[2]))
bad = []
for k, v in n.items():
    ov = o.get(k)
    if not ov: continue
    a, b = set(ov['users']), set(v['users'])
    if not a and not b: continue
    j = len(a & b) / max(1, len(a | b))
    if j < 0.5: bad.append((j, k, ov['ea'], v['ea'], sorted(a)[:4], sorted(b)[:4]))
for j, k, oe, ne, a, b in sorted(bad):
    print('%.2f %-34s old %X new %X\n     old users %s\n     new users %s' % (j, k, oe, ne, a, b))
print('SUSPECT', len(bad), 'of', len(n))
