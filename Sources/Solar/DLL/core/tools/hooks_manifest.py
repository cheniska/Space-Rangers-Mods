"""hooks_manifest.py -- ONE table of every hook: what it is, where it is, what it relies on, whether it is installed, how often it fired.

    py -3.14 hooks_manifest.py [--exe E:\\disasm2500\\Rangers.exe] [--log E:\\disasm2500\\SolHook.log] [--out DLL\\engine\\HOOKS_MANIFEST.md] < /dev/null

Sources of the columns
  source   every SolHook{Detour,CallSite,Ptr,EntryAuto,SiteAuto,Gate} call in src\\ (file, kind, name, site symbol)     <- hook_audit.collect
  offline  hook_audit verdict for the exe on disk (bytes / target / relocatability)                                     <- the exe
  facts    tables\\facts.src ids attached to the hook's site symbol (the registers/slots it depends on)                  <- facts.src
  runtime  SolHook.log of a real/test run: installed / skipped (+reason), `hits name +N (total M)` lines, FAULT lines    <- the log (optional)
  switch   `[Conflicts] <name>=Off` in SolHook.XenoPlugin.ini turns the hook off by name (a group = the name up to its first dot)

Checks (exit code 1 on any ERROR):
  ERROR  a hook of the log that has no call in the sources (and is not a dynamically named one)       -- the log shows something undeclared
  ERROR  offline MISMATCH
  WARN   BUILD-SPECIFIC FACT comment in a file, but no fact in facts.src names that file                 -- a fact nobody verifies
  WARN   installed hook that never fired in the log (only meaningful for a log of a played session)
"""
import argparse, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import hook_audit as ha


def load_facts(path):
    facts = []
    for ln in open(path, encoding='utf-8'):
        p = ln.rstrip('\n').split('|')
        if ln.startswith('#') or len(p) < 4 or p[0] not in ('fact', 'manual'): continue
        if p[0] == 'manual': facts.append({'id': p[1], 'site': p[2], 'loc': 'manual', 'exp': '', 'note': p[3]})
        else: facts.append({'id': p[1], 'site': p[2], 'loc': p[3], 'exp': p[4], 'note': p[5] if len(p) > 5 else ''})
    return facts


LOG_RX = re.compile(r'\[(?P<owner>[^\]]+)\] (?P<name>\S+) @\$(?P<addr>[0-9A-Fa-f]{8}) (?P<st>installed|skipped)(?P<rest>.*)')
HIT_RX = re.compile(r'\[SolHook\] hits (?P<name>\S+) \+(?P<d>\d+) \(total (?P<t>\d+)\)(?P<off> OFF)?')
FAULT_RX = re.compile(r'\[SolHook\] FAULT .*hook "(?P<name>[^"]+)"')


def load_log(path):
    reg, hits, faults = {}, {}, []
    if not path or not os.path.exists(path): return None
    for ln in open(path, encoding='utf-8', errors='replace'):
        m = LOG_RX.search(ln)
        if m and ' hits ' not in ln[:40]:
            reg[m.group('name')] = (m.group('st'), m.group('rest').strip())
            continue
        m = HIT_RX.search(ln)
        if m: hits[m.group('name')] = int(m.group('t'))
        m = FAULT_RX.search(ln)
        if m: faults.append(m.group('name'))
    return reg, hits, faults


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--exe', default=os.path.join(HERE, '..', '..', '..', 'Rangers.exe'))
    ap.add_argument('--src', default=os.path.join(HERE, '..', 'tables', 'symbols.src'))
    ap.add_argument('--facts', default=os.path.join(HERE, '..', 'tables', 'facts.src'))
    ap.add_argument('--root', default=os.path.join(HERE, '..', '..'))
    ap.add_argument('--log', default=os.path.join(HERE, '..', '..', '..', 'SolHook.log'))
    ap.add_argument('--out', default=os.path.join(HERE, '..', '..', 'engine', 'HOOKS_MANIFEST.md'))
    a = ap.parse_args()
    exe = ha.load_exe(a.exe)
    sy = ha.load_src(a.src)
    ha.vfunc_values(a.src, sy, exe)
    for path in ha.pas_files(a.root):
        if os.path.basename(path) in ('nd_syms.pas', 'gg_syms.pas', 'gg_resolve.pas'):
            for m in ha.R_RX.finditer(open(path, encoding='utf-8', errors='replace').read()):
                ha.GLOBAL_VARS[m.group(2)] = m.group(1)
    rows = ha.collect(a, exe, sy)
    facts = load_facts(a.facts) if os.path.exists(a.facts) else []
    by_site = {}
    for f in facts: by_site.setdefault(f['site'], []).append(f['id'])
    log = load_log(a.log)
    lits = set()
    for path in ha.pas_files(a.root):
        lits.update(x for x in re.findall(r"'([A-Za-z][\w.#]{4,})'", open(path, encoding='utf-8', errors='replace').read()))
    errors, warns = [], []

    # files with BUILD-SPECIFIC FACT comments vs facts naming them
    fact_files = {}
    for path in ha.pas_files(a.root):
        t = open(path, encoding='utf-8', errors='replace').read()
        n = t.count('BUILD-SPECIFIC FACT')
        if n: fact_files[os.path.basename(path)] = n
    noted = ' '.join(f['note'] for f in facts)
    for fn, n in sorted(fact_files.items()):
        if fn not in noted and fn.replace('.pas', '') not in noted:
            warns.append('%s: %d BUILD-SPECIFIC FACT comment(s), no fact in facts.src names this file' % (fn, n))

    bound = set(r[3] for r in rows)
    for f in facts:
        if f['site'] not in bound:
            warns.append('fact %s: no hook of the sources has the site symbol %s -- the table gate (fact|id|state|site) cannot act on it' % (f['id'], f['site']))

    out = ['# Hook manifest', '',
           'Generated by `core\\tools\\hooks_manifest.py` (exe `%s`, %s). Do not edit by hand.' % (os.path.basename(a.exe),
                                                                                            'runtime log: ' + os.path.basename(a.log) if log else 'no runtime log'), '',
           '| hook | file | kind | site symbol | offline | facts | runtime | hits |', '|---|---|---|---|---|---|---|---|']
    known = set()
    for rel, kind, nm, site, st, detail in sorted(rows, key=lambda r: (r[0], r[2])):
        known.add(nm)
        rt, hits = '', ''
        if log:
            e = log[0].get(nm)
            if e:
                rt = e[0] + ('' if e[0] == 'installed' else ' ' + e[1][:60])
                hits = str(log[1].get(nm, 0)) if e[0] == 'installed' else ''
                if nm in log[2]: rt += ' FAULT'
            elif re.fullmatch(r"[\w.]+", nm) and ("'" not in nm) and not nm[0].isupper():
                rt = '(dynamic name)'
            else:
                rt = 'not in the log'
        if st == 'MISMATCH': errors.append('%s %s: %s' % (rel, nm, detail))
        out.append('| %s | %s | %s | %s | %s | %s | %s | %s |' % (nm, rel.replace('\\', '/'), kind, site, st, ', '.join(by_site.get(site, [])) or '-', rt or '-', hits or '-'))
    if log:
        for nm, (st, rest) in log[0].items():
            if nm not in known and not any(nm.startswith(k.rstrip('#')) or k.startswith(nm) for k in known if len(k) > 4):
                src_lit = [l for l in lits if nm.startswith(l) or l.startswith(nm)]
                if src_lit: warns.append('runtime hook "%s": name built at run time (source literal "%s")' % (nm, max(src_lit, key=len)))
                else: errors.append('runtime hook "%s" has no call and no name literal in the sources' % nm)
        for nm, (st, rest) in log[0].items():
            if st == 'installed' and log[1] and log[1].get(nm, 0) == 0 and nm in known:
                warns.append('installed hook "%s" never fired in this log' % nm)
        for nm in log[2]: errors.append('hook "%s" FAULTED in the log' % nm)
    out += ['', '## Checks', '']
    out += ['- ERROR: ' + e for e in errors] or ['- no errors']
    out += ['- WARN: ' + w for w in warns]
    open(a.out, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print('manifest: %d hooks, %d facts, %d errors, %d warnings -> %s' % (len(rows), len(facts), len(errors), len(warns), os.path.relpath(a.out)))
    for e in errors: print('ERROR', e)
    for w in warns[:40]: print('WARN ', w)
    sys.exit(1 if errors else 0)


main()
