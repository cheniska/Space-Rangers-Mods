"""pedit.py -- EOL-aware exact text replacement for source files that may be CRLF (the Edit tool cannot
match multi-line blocks in them).  Usage from a scratch script:
    import sys; sys.path.insert(0, r'E:\\disasm2500_dev\\DLL\\core\\tools'); from pedit import rep
    rep(path, old_text_with_LF, new_text_with_LF)           # exactly one occurrence required
Raises on 0 or >1 occurrences, keeps the file's own line endings and encoding (utf-8 with or without BOM)."""
import io


def rep(path, old, new, count=1):
    raw = open(path, 'rb').read()
    bom = raw.startswith(b'\xef\xbb\xbf')
    txt = raw.decode('utf-8-sig') if bom else raw.decode('utf-8')
    crlf = '\r\n' in txt
    t = txt.replace('\r\n', '\n')
    n = t.count(old)
    if n != count:
        raise SystemExit('pedit: %s: expected %d occurrence(s), found %d of:\n%s' % (path, count, n, old[:200]))
    t = t.replace(old, new)
    if crlf:
        t = t.replace('\n', '\r\n')
    out = t.encode('utf-8')
    if bom:
        out = b'\xef\xbb\xbf' + out
    open(path, 'wb').write(out)
    return n
