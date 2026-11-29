"""site_view.py -- run INSIDE IDA. Dumps a disassembly window around symbols of symbols.src, so a hook
trampoline can be compared against the code of two builds side by side (used by every migration).

Usage (IDA, either IDB):
    g = {}; exec(open(r'...\\site_view.py').read(), g)
    g['dump'](r'...\\symbols.src', ['SITE_CANLAND_CLICK_ADDR', 'CANLAND_CLICK_LAND'], r'...\\out.txt', before=8, after=14)
The window is cut at the function boundaries; every line shows the address, the bytes and the IDA text."""
import idc, idautils, ida_funcs, ida_bytes, idaapi


def load(src):
    d = {}
    for ln in open(src, encoding='utf-8'):
        ln = ln.rstrip('\n')
        if not ln.strip() or ln.startswith('#'):
            continue
        p = ln.split('|')
        try:
            d[p[1]] = int(p[2], 16)
        except (ValueError, IndexError):
            pass
    return d


def window(ea, before, after):
    f = ida_funcs.get_func(ea)
    lo = f.start_ea if f else ea
    hi = f.end_ea if f else ea + 64
    heads = []
    cur = ea
    for _ in range(before):
        p = idc.prev_head(cur, lo)
        if p == idaapi.BADADDR or p >= cur:
            break
        heads.append(p)
        cur = p
    heads.reverse()
    heads.append(ea)
    cur = ea
    for _ in range(after):
        n = idc.next_head(cur, hi)
        if n == idaapi.BADADDR or n >= hi:
            break
        heads.append(n)
        cur = n
    return heads, f


def dump(src, names, out, before=8, after=14):
    sy = load(src)
    lines = []
    for nm in names:
        if nm not in sy:
            lines.append('=== %s: not in %s' % (nm, src))
            continue
        ea = sy[nm]
        heads, f = window(ea, before, after)
        lines.append('=== %s @%X  in %s' % (nm, ea, idc.get_name(f.start_ea) if f else '?'))
        for h in heads:
            b = ida_bytes.get_bytes(h, idc.get_item_size(h)) or b''
            lines.append('%s %06X  %-22s %s' % ('>>' if h == ea else '  ', h, b.hex(' ')[:21], idc.GetDisasm(h)))
        lines.append('')
    open(out, 'w', encoding='utf-8').write('\n'.join(lines))
    return len(names)
