"""Regression test against the real compiled Main DATs.

The merge below follows GAMESOURCE EC_BlockPar.pas TBlockParEC.MergeFrom:
same-type parameters replace all namesakes; child blocks match by occurrence
of the block name, NOT by the child's Name parameter. No game is launched.
"""
from pathlib import Path
from collections import Counter
import sys

sys.path.insert(0, r'E:\Mods\Space rangers\Tools\ranger-tools-master')
from rangers.dat import DAT, DATItem

GAME = Path(r'E:\disasm2500')

def merge(dest, source):
    seen = Counter()
    for incoming in source.childs:
        if incoming.type == DATItem.PAR:
            dest.childs[:] = [c for c in dest.childs
                             if not (c.type == incoming.type and c.name == incoming.name)]
        elif incoming.type == DATItem.BLOCK:
            occurrence = seen[incoming.name]
            seen[incoming.name] += 1
            existing = [c for c in dest.childs
                        if c.type == DATItem.BLOCK and c.name == incoming.name]
            if occurrence < len(existing):
                merge(existing[occurrence], incoming)
            else:
                dest.childs.append(incoming.copy())
    dest.childs.extend(c.copy() for c in source.childs if c.type == DATItem.PAR)

def blocks(node, name):
    return [c for c in node.childs if c.type == DATItem.BLOCK and c.name == name]

def path(node, *names):
    for name in names:
        node = blocks(node, name)[0]
    return node

def parameter(node, name):
    return next(c.value for c in node.childs if c.type == DATItem.PAR and c.name == name)

def named_button(panel, name):
    found = [b for b in blocks(panel, 'GraphButton') if parameter(b, 'Name') == name]
    assert len(found) == 1, (name, len(found))
    return found[0]

def entries(node, prefix=()):
    result = {}
    seen = Counter()
    for c in node.childs:
        key = (c.type, c.name)
        occurrence = seen[key]; seen[key] += 1
        location = prefix + ((c.type, c.name, occurrence),)
        if c.type == DATItem.PAR:
            result[location] = c.value
        elif c.type == DATItem.BLOCK:
            result.update(entries(c, location))
    return result

def main():
    base = DAT.from_dat(GAME / 'CFG/Main.dat', fmt='HDMain').root
    utilities = DAT.from_dat(GAME / 'Mods/Solar/SolUtilities/CFG/Main.dat', fmt='HDMain').root
    overlay = DAT.from_dat(GAME / 'Mods/Solar/SolGalamapFullHD/CFG/Main.dat', fmt='HDMain').root
    merge(base, utilities)
    before = path(base, 'ML', 'MainForm')
    panel = path(before, 'Panel')
    original_names = [parameter(b, 'Name') for b in blocks(panel, 'GraphButton')]
    assert original_names[:4] == ['New', 'Score', 'Achievements', 'Load']

    # Another mod's namespaced action must survive our OnPressCode merge.
    new = named_button(panel, 'New')
    onpress = blocks(new, 'OnPressCode')
    if not onpress:
        node = DATItem(); node.name = 'OnPressCode'; new.childs.append(node)
    else:
        node = onpress[0]
    other = DATItem(); other.name = 'OtherMod'; node.childs.append(other)
    par = DATItem(); par.type = DATItem.PAR; par.name = '00'; par.value = '1;'; other.childs.append(par)
    baseline = entries(before)

    merged = base.copy(); merge(merged, overlay)
    after = path(merged, 'ML', 'MainForm')
    after_panel = path(after, 'Panel')
    assert [parameter(b, 'Name') for b in blocks(after_panel, 'GraphButton')] == original_names
    result = entries(after)
    assert all(result.get(k) == v for k, v in baseline.items()), 'existing menu data changed'
    for name in ('New', 'Load'):
        code = path(named_button(after_panel, name), 'OnPressCode', 'GalamapFullHD')
        text = ''.join(c.value for c in code.childs if c.type == DATItem.PAR)
        assert "GetGameOptions('ResolutionX') < 1920" in text
        assert "GetGameOptions('ResolutionY') < 1080" in text
        assert "MessageBox(CT('GalamapFullHD.ResolutionError'), 33)" in text
    assert parameter(path(named_button(after_panel, 'New'), 'OnPressCode', 'OtherMod'), '00') == '1;'
    for name in ('Score', 'Achievements'):
        assert not blocks(named_button(after_panel, name), 'OnPressCode')

    # Negative control: reproduce the exact faulty two-button overlay.
    bad = overlay.copy(); badpanel = path(bad, 'ML', 'MainForm', 'Panel')
    badpanel.childs[:] = [c for c in badpanel.childs
                         if not (c.type == DATItem.BLOCK and c.name == 'GraphButton'
                                 and parameter(c, 'Name') in ('Score', 'Achievements'))]
    broken = base.copy(); merge(broken, bad)
    broken_names = [parameter(b, 'Name') for b in blocks(path(broken, 'ML', 'MainForm', 'Panel'), 'GraphButton')]
    assert 'Score' not in broken_names and broken_names.count('Load') == 2
    print('ALL PASSED: compiled DAT merge preserves every menu control/parameter, '
          'both guarded actions and other namespaces; old regression reproduced.')

if __name__ == '__main__':
    main()
