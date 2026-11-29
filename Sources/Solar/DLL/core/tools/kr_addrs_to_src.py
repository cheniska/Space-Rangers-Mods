"""Converts the legacy kr_addrs.pas address tables into the symbol SOURCE list (names + addresses)
that gen_gsym.py (IDA side) turns into a SolSymbols table.

    py -3.14 kr_addrs_to_src.py  [out_dir]

Output (default: ..\\tables):
    symbols.src          kind|name|address|extra   (the list the generator reads)
    symbols.review.txt   constants that could not be classified automatically
Kinds: func (function entry), site (an E8 call site: the symbol IS the site address),
       global (a data address referenced from code), vmt (Delphi VMT), vslot (slot inside a VMT),
       alias (function + constant offset).
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC_ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
OUT_DIR = sys.argv[1] if len(sys.argv) > 1 else os.path.normpath(os.path.join(HERE, '..', 'tables'))

SOURCES = [
    ('galaxy_gen', os.path.join(SRC_ROOT, 'core', 'tables', 'legacy', 'kr_addrs_galaxy_gen.pas')),
    ('nextday_engine', os.path.join(SRC_ROOT, 'core', 'tables', 'legacy', 'kr_addrs_nextday_engine.pas')),
]

LO, HI = 0x401000, 0x8F0000          # plausible VA range of this build's image

ASSIGN = re.compile(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?:PtrUInt\()?\$([0-9A-Fa-f]{6,8})\)?\s*;')

PREFIX_KIND = [
    ('F_', 'func'), ('ADDR_', 'func'),
    ('SITE_', 'site'),
    ('P_', 'global'), ('PP_', 'global'), ('G_', 'global'), ('BLK_', 'global'),
    ('CR_', 'global'),      # class-reference variables (metaclass pointers)
    ('K_', 'global'),       # constants living in the image (tbyte etc.), referenced from code
    ('D_', 'global'),       # data / string addresses
    ('ADR_', 'global'),
    ('CUSTOM_', 'site'), ('TAGGED_', 'site'),     # arbitrary code addresses (resume points)
    ('VMTSLOT_', 'vslot'), ('VMT_', 'vmt'),
]

SKIP_PREFIX = ('EXE_',)     # sizes/ranges, not game addresses
ALIAS_COMMENT = re.compile(r'=\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(\s*\$[0-9A-Fa-f]+\s*\)\s*\+\s*0x([0-9A-Fa-f]+)')


def classify(name, comment):
    low = (comment or '').lower()
    if name.startswith(SKIP_PREFIX):
        return 'skip'
    if name.startswith('VMT_') and name.endswith('_SLOT'):      # a slot address inside a VMT
        return 'vslot'
    if name.startswith('VMT_') and name.endswith('_ORIG'):      # the original function of a slot
        return 'func'
    for pre, kind in PREFIX_KIND:
        if name.startswith(pre):
            return kind
    if 'call site' in low or 'callsite' in low or name.endswith('_AT'):
        return 'site'
    return None


def parse(path):
    items = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            found = list(ASSIGN.finditer(line))
            if not found:
                continue
            comment = ''
            if '//' in line:
                comment = line.split('//', 1)[1].strip()
            for m in found:
                va = int(m.group(2), 16)
                if not (LO <= va < HI):
                    continue            # byte constants, offsets, sizes ...
                items.append((m.group(1), va, comment if len(found) == 1 else ''))
    return items


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    target = os.path.join(OUT_DIR, 'symbols.src')
    if os.path.exists(target) and '--force' not in sys.argv:
        # symbols.src is maintained BY HAND after the first conversion (new entities add their own
        # symbols to it); regenerating it would silently drop those additions.
        print('symbols.src already exists -- it is hand-maintained now. Use --force to overwrite.')
        return
    by_addr = {}      # (kind, va) -> record
    by_name = {}
    review = []
    conflicts = []
    for proj, path in SOURCES:
        for name, va, comment in parse(path):
            kind = classify(name, comment)
            if kind == 'skip':
                continue
            if kind is None:
                review.append((proj, name, va, comment))
                continue
            key = (kind, va)
            if key in by_addr:
                by_addr[key]['also'].append('%s:%s' % (proj, name))
                continue
            if name in by_name and by_name[name]['va'] != va:
                conflicts.append((name, by_name[name]['va'], va, proj))
                name = '%s__%s' % (name, proj)
            rec = {'kind': kind, 'name': name, 'va': va, 'proj': proj, 'comment': comment, 'also': []}
            by_addr[key] = rec
            by_name[name] = rec

    recs = sorted(by_addr.values(), key=lambda r: (r['kind'], r['va']))

    # *_Cont style names = function + constant offset: turn them into aliases
    funcs = {r['va']: r for r in recs if r['kind'] == 'func'}
    for r in recs:
        if r['kind'] == 'func' and r['name'].endswith('_Cont'):
            base = r['name'][:-5]
            b = by_name.get(base)
            if b and b['kind'] == 'func' and 0 < r['va'] - b['va'] < 0x40:
                r['kind'] = 'alias'
                r['extra'] = '%s|%X' % (base, r['va'] - b['va'])

    # "X = BASE($addr) + 0xN" in a comment = alias of another symbol
    for r in recs:
        m = ALIAS_COMMENT.search(r['comment'])
        if m and m.group(1) in by_name and r['kind'] in ('global', 'func') and 'extra' not in r:
            b = by_name[m.group(1)]
            if 0 < r['va'] - b['va'] < 0x400:
                r['kind'] = 'alias'
                r['extra'] = '%s|%X' % (b['name'], r['va'] - b['va'])

    with open(os.path.join(OUT_DIR, 'symbols.src'), 'w', encoding='utf-8', newline='\n') as f:
        f.write('# Symbol SOURCE list: kind|name|address|extra   (names + addresses of the CURRENT build)\n')
        f.write('# Generated once from kr_addrs.pas by tools\\kr_addrs_to_src.py; maintained by hand afterwards.\n')
        f.write('# gen_gsym.py (IDA) turns it into tables\\SolSymbols.<TDS>.gsym. Addresses here are only the\n')
        f.write('# generator\'s starting point; the game never reads this file.\n')
        for kind in ('func', 'alias', 'site', 'global', 'vmt', 'vslot'):
            f.write('\n# ---- %s\n' % kind)
            for r in recs:
                if r['kind'] != kind:
                    continue
                extra = r.get('extra', '')
                note = r['comment'].replace('|', '/')[:90]
                if r['also']:
                    note = (note + ' [also ' + ', '.join(r['also']) + ']').strip()
                f.write('%s|%s|%06X|%s|%s\n' % (kind, r['name'], r['va'], extra, note))

    with open(os.path.join(OUT_DIR, 'symbols.review.txt'), 'w', encoding='utf-8', newline='\n') as f:
        f.write('# constants that look like addresses but could not be classified\n')
        for proj, name, va, comment in review:
            f.write('%s  %s = %06X  // %s\n' % (proj, name, va, comment))
        if conflicts:
            f.write('\n# same name, different address (renamed with a __project suffix)\n')
            for c in conflicts:
                f.write('%s: %06X vs %06X (%s)\n' % c)

    counts = {}
    for r in recs:
        counts[r['kind']] = counts.get(r['kind'], 0) + 1
    print('symbols:', sum(counts.values()), counts)
    print('to review:', len(review), ' name conflicts:', len(conflicts))


main()
