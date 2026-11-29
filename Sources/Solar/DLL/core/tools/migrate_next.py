"""migrate_next.py -- one-command migration to a NEW Rangers.exe build, driven by persistent anchors (no OLD IDB needed).

    py -3.14 migrate_next.py --port 13337 [--stage all|anchors|facts|gsym|check] < /dev/null

Needs: the NEW exe in the game root with its IDB open in IDA + MCP (the port), and  tables\\symbols.anchors.<anyTDS>.json  made earlier by
anchors.make in a known-good build (the newest one is used). Stages (each prints its verdict; a stage that finds work for a human stops the run):
  anchors : anchors.resolve in the IDB -> report; any DIFF/LOST/REVIEW/NEW stops the run so symbols.src can be reviewed and updated.
  facts   : verify_facts.run -> facts report (a FAIL says where the value lives now)
  gsym    : gen_gsym.py in the IDB (resumable; INCOMPLETE -> called again)
  check   : hook_audit.py + check_build.ps1 on the host
After a clean run:  anchors.make on the new IDB (keeps the anchors current), commit the new symbols.src + gsym.
"""
import argparse, glob, json, os, re, subprocess, sys, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
TABLES = os.path.normpath(os.path.join(HERE, '..', 'tables'))
TMP = os.environ.get('TEMP', '.')
EXE = r'E:\disasm2500\Rangers.exe'   # the build the IDB at --port belongs to (--exe)


def exe_tds(path):
    b = open(path, 'rb').read(0x1000)
    nt = int.from_bytes(b[0x3C:0x40], 'little')
    return '%08X' % int.from_bytes(b[nt + 8:nt + 12], 'little')


class Mcp(object):
    def __init__(self, port):
        self.url = 'http://127.0.0.1:%d/mcp' % port
        self.sid = None
        self.n = 0
        self._post({'jsonrpc': '2.0', 'id': self._id(), 'method': 'initialize',
                    'params': {'protocolVersion': '2024-11-05', 'capabilities': {}, 'clientInfo': {'name': 'migrate_next', 'version': '1'}}})
        self._post({'jsonrpc': '2.0', 'method': 'notifications/initialized'}, want=False)

    def _id(self):
        self.n += 1
        return self.n

    def _post(self, msg, want=True):
        h = {'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream'}
        if self.sid: h['Mcp-Session-Id'] = self.sid
        rq = urllib.request.Request(self.url, json.dumps(msg).encode('utf-8'), h)
        with urllib.request.urlopen(rq, timeout=3600) as r:
            self.sid = r.headers.get('Mcp-Session-Id') or self.sid
            body = r.read().decode('utf-8', 'replace')
        if not want or not body.strip(): return None
        m = re.search(r'^data:\s*(\{.*\})\s*$', body, re.M)
        return json.loads(m.group(1) if m else body)

    def py(self, code):
        r = self._post({'jsonrpc': '2.0', 'id': self._id(), 'method': 'tools/call', 'params': {'name': 'py_eval', 'arguments': {'code': code}}})
        if 'error' in r: raise RuntimeError(r['error'])
        txt = ''.join(c.get('text', '') for c in r['result'].get('content', []))
        try:
            o = json.loads(txt)
            return (o.get('stdout') or '') + (('\n' + o['stderr']) if o.get('stderr') else '')
        except ValueError:
            return txt


def ida_run(mcp, script, call):
    return mcp.py("g={}; exec(open(r'%s',encoding='utf-8').read(),g)\nprint(%s)" % (os.path.join(HERE, script), call))


def stage_anchors(mcp, only=None):
    anchors = [os.path.abspath(only)] if only else sorted(glob.glob(os.path.join(TABLES, 'symbols.anchors.*.json')), key=os.path.getmtime)
    if not anchors: sys.exit('no symbols.anchors.*.json -- the first migration needs the old IDB (tools\\migrate\\README.md)')
    rep = os.path.join(TMP, 'anchors_report.txt')
    out = ida_run(mcp, 'anchors.py', "g['resolve'](r'%s', r'%s', r'%s')" % (anchors[-1], os.path.join(TABLES, 'symbols.src'), rep))
    print('anchors (%s):' % os.path.basename(anchors[-1]), out.strip())
    todo = [l for l in open(rep, encoding='utf-8') if l.split(' ')[0] in ('DIFF', 'LOST', 'REVIEW', 'NEW')]
    for l in todo: print('   ', l.rstrip())
    return not todo


def stage_facts(mcp):
    rep = os.path.join(TMP, 'facts_report.txt')
    out = ida_run(mcp, 'verify_facts.py', "g['run'](r'%s', r'%s', r'%s')" % (os.path.join(TABLES, 'facts.src'), os.path.join(TABLES, 'symbols.src'), rep))
    print('facts:', out.strip())
    for l in open(rep, encoding='utf-8'):
        if not l.startswith('PASS'): print('   ', l.rstrip())
    # the per-build table section (fact|id|ok|fail|unverified|site) -- merged into the gsym by stage gsym
    att = os.path.join(TABLES, 'attest.%s.txt' % exe_tds(EXE))   # `manual` facts a human checked for THIS build
    attest = [att] if os.path.exists(att) else []
    r = ida_run(mcp, 'verify_facts.py', "print(g['states'](r'%s', r'%s', %s, r'%s', r'%s'))" % (
        os.path.join(TABLES, 'facts.src'), os.path.join(TABLES, 'symbols.src'),
        ("r'%s'" % attest[-1]) if attest else 'None', os.path.abspath(EXE), TABLES))
    print('fact states:', r.strip())
    return out.strip().startswith('(0,')


def stage_audit(mcp):
    """semantic cross-check of the WHOLE table against the previous build's saved dump (no old IDB needed): functions that use
    each global, the function around each site, names behind functions/slots. A wrong mapping shows as a different user set."""
    tds = exe_tds(EXE)
    mine = os.path.join(TABLES, 'table_audit.%s.json' % tds)
    out = ida_run(mcp, 'table_audit.py', "print(g['dump'](r'%s', r'%s'))" % (os.path.join(TABLES, 'symbols.src'), mine))
    print('audit dump:', out.strip())
    others = [p for p in glob.glob(os.path.join(TABLES, 'table_audit.*.json')) if os.path.abspath(p) != os.path.abspath(mine)]
    if not others: print('no previous dump to compare with'); return True
    prev = max(others, key=os.path.getmtime)
    r = subprocess.run(['py', '-3.14', os.path.join(HERE, 'table_audit_compare.py'), prev, mine], stdin=subprocess.DEVNULL, capture_output=True, text=True)
    print((r.stdout or r.stderr)[-3000:])
    return r.returncode == 0 and not any(tag in r.stdout for tag in (
        'GLOBAL_USERS_DIFF', 'SITE_FUNC_DIFF', 'FUNC_NAME_DIFF', 'SLOT_VALUE_NAME_DIFF'))


def stage_gsym(mcp):
    for _ in range(20):
        out = mcp.py("g={'EXE_PATH_OVERRIDE': r'%s'}; exec(open(r'%s',encoding='utf-8').read(),g)" % (os.path.abspath(EXE), os.path.join(HERE, 'gen_gsym.py')))
        print('gsym:', out.strip()[-300:])
        if 'INCOMPLETE' not in out:
            if 'ERROR' in out: return False
            r = subprocess.run(['py', '-3.14', os.path.join(HERE, 'gsym_facts.py'), exe_tds(EXE)], stdin=subprocess.DEVNULL, capture_output=True, text=True)
            print('facts section:', r.stdout.strip() or r.stderr.strip()[-300:])
            if r.returncode != 0: return False
            # hook-group map for the start-up build check (grp| lines; fp| lines were written by gen_gsym.py)
            r = subprocess.run(['py', '-3.14', os.path.join(HERE, 'gsym_groups.py'), exe_tds(EXE), '--exe', os.path.abspath(EXE)],
                               stdin=subprocess.DEVNULL, capture_output=True, text=True)
            print('groups section:', (r.stdout.strip().splitlines() or [r.stderr.strip()[-300:]])[0])
            return r.returncode == 0
    return False


def stage_check():
    for cmd in (['py', '-3.14', os.path.join(HERE, 'hook_audit.py'), '--exe', os.path.abspath(EXE)],
                ['powershell', '-NoProfile', '-File', os.path.join(HERE, '..', '..', 'check_build.ps1'), '-Exe', os.path.abspath(EXE)]):
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True)
        print('\n'.join((r.stdout or r.stderr).splitlines()[-6:]))
        if r.returncode != 0:
            return False
    return True


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=13337)
    ap.add_argument('--stage', default='all')
    ap.add_argument('--anchors', default=None, help='anchors json (default: the newest by mtime)')
    ap.add_argument('--exe', default=EXE, help='the exe the IDB at --port was made from (default: Rangers.exe)')
    a = ap.parse_args()
    EXE = a.exe
    mcp = Mcp(a.port) if a.stage != 'check' else None
    order = [('anchors', lambda: stage_anchors(mcp, a.anchors)), ('facts', lambda: stage_facts(mcp)), ('audit', lambda: stage_audit(mcp)),
             ('gsym', lambda: stage_gsym(mcp)), ('check', stage_check)]
    for name, fn in order:
        if a.stage not in ('all', name): continue
        print('=== stage', name)
        if not fn():
            print('=== stage %s needs attention -- stopped' % name); sys.exit(1)
    print('=== done')
