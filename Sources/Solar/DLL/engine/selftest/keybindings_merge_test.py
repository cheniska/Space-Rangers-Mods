"""Check the SolUtilities settings overlay against the current game Main.dat."""
from pathlib import Path
from collections import Counter
import sys

sys.path.insert(0, r'E:\Mods\Space rangers\Tools\ranger-tools-master')
from rangers.dat import DAT, DATItem


def blocks(node, name):
    return [x for x in node.childs if x.type == DATItem.BLOCK and x.name == name]


def par(node, name):
    return next(x.value for x in node.childs if x.type == DATItem.PAR and x.name == name)


def path(node, *names):
    for name in names:
        node = blocks(node, name)[0]
    return node


def merge(dest, source):
    seen = Counter()
    for item in source.childs:
        if item.type == DATItem.PAR:
            dest.childs[:] = [x for x in dest.childs if not (x.type == DATItem.PAR and x.name == item.name)]
            dest.childs.append(item.copy())
        else:
            index = seen[item.name]
            seen[item.name] += 1
            matches = blocks(dest, item.name)
            if index < len(matches):
                merge(matches[index], item)
            else:
                dest.childs.append(item.copy())


def run(mod_dat):
    base = DAT.from_dat(Path(r'E:\disasm2500\CFG\Main.dat'), fmt='HDMain').root
    mod = DAT.from_dat(Path(mod_dat), fmt='HDMain').root
    merge(base, mod)
    ml = blocks(base, 'ML')[0]
    settings = blocks(ml, 'CfgSettings')[0]
    root = blocks(settings, 'Panel')[0]
    assert par(root, 'Name') == 'MainPanel'
    panel = blocks(root, 'Panel')[0]
    buttons = {par(x, 'Name'): x for x in blocks(panel, 'GraphButton')}
    assert all(x in buttons for x in ('ButGroup0', 'ButGroup1', 'ButGroup2', 'ButGroup3', 'ButSolKeys'))
    tabs = [buttons[f'ButGroup{i}'] for i in range(4)] + [buttons['ButSolKeys']]
    positions = [tuple(map(int, par(x, 'Pos').split(','))) for x in tabs]
    assert [p[1] for p in positions] == [159, 199, 239, 279, 279], positions
    for key in ('Font', 'Kind', 'KindHit', 'Size', 'CaptionSme',
                'ImageNormal', 'ImageNormalA', 'ImageDown', 'Style',
                'CaptionColorNormal', 'CaptionColorNormalA', 'CaptionColorDown',
                'CaptionColorDownA'):
        assert par(tabs[-1], key) == par(tabs[-2], key), key
    for i in range(4):
        code = path(buttons[f'ButGroup{i}'], 'OnPressCode', 'SolKeysClose')
        assert "UICheckElement('CfgSettings','ButSolKeys','IsDown',0)" in par(code, '00')
    open_block = path(buttons['ButSolKeys'], 'OnPressCode', 'SolKeys')
    open_code = [x.value for x in open_block.childs if x.type == DATItem.PAR]
    assert "InterfaceState('CfgSettings','PanelSet',0)" not in ' '.join(open_code)
    assert "InterfaceState('CfgSettings','SolKeysPanel',1);" in open_code
    assert all(f"SolKeys.Templates.Category{i}" in ' '.join(open_code) for i in range(6))
    for i in range(4):
        assert f"UICheckElement('CfgSettings','ButGroup{i}','IsDown',0);" in open_code
    names = [par(x, 'Name') for x in blocks(panel, 'Panel')]
    assert names[:2] == ['ModeLeftPanel', 'ModeRightPanel'], names
    assert 'SolKeysPanel' in names, names
    keys = next(x for x in blocks(panel, 'Panel') if par(x, 'Name') == 'SolKeysPanel')
    assert par(keys, 'Pos') == '48,330,-4'
    sidebar_width, sidebar_height = map(int, par(keys, 'Size').split(','))
    assert not blocks(keys, 'PanelScrollBar')
    assert not any(par(x, 'Name').startswith('SolKeyPage') for x in blocks(keys, 'GraphButton'))
    category_buttons = {par(x, 'Name'): x for x in blocks(keys, 'GraphButton')}
    labels = {par(x, 'Name'): x for x in blocks(keys, 'Label')}
    assert par(labels['SolKeyCategoryTitle'], 'Pos') == '22,0,-4'
    assert par(labels['SolKeyCategoryTitle'], 'Text') == 'SolKeys.CategoryTitle'
    assert par(labels['SolKeyCategoryTitle'], 'AlignX') == 'Center'
    assert par(labels['SolKeyCategory'], 'Pos') == '0,35,-4'
    assert par(labels['SolKeyCategory'], 'AlignX') == 'Center'
    for name, x, image in (('SolKeyCategoryPrev', 0, 'Sub'),
                           ('SolKeyCategoryNext', 148, 'Add')):
        control = category_buttons[name]
        assert par(control, 'Pos') == f'{x},2,0'
        assert par(control, 'Size') == '21,21'
        assert 0 <= x and x + 21 <= sidebar_width
        assert 0 <= 2 and 2 + 21 <= sidebar_height
        for state, suffix in (('ImageNormal', 'N'), ('ImageNormalA', 'A'),
                              ('ImageDown', 'D'), ('ImageDisable', 'H')):
            assert par(control, state) == f'GI,Bm.FormCount2.2{image}{suffix}'
            assert not any(x.type == DATItem.PAR and x.name == state + '_Pos'
                           for x in control.childs)
    reset = category_buttons['SolKeyReset']
    assert par(reset, 'Font') == 'Font.2Ranger'
    assert par(reset, 'Caption') == 'SolKeys.Reset'
    assert par(reset, 'Pos') == '21,200,-4'
    counts = [40, 34, 30, 29, 15, 25]
    templates = blocks(blocks(base, 'SolKeys')[0], 'Templates')[0]
    for category, count in enumerate(counts):
        source = blocks(templates, f'Category{category}')[0]
        assert len(blocks(source, 'Panel')) == 1
        content = blocks(source, 'Panel')[0]
        assert par(content, 'Pos') == '0,0,-1,w'
        assert par(content, 'Size') == f'360,{30*count}'
        content_width = int(par(content, 'Size').split(',')[0])
        labels = blocks(content, 'Label')
        assert len(labels) == count*2
        assert all(par(x, 'Font') == 'Font.2Normal' and par(x, 'AlignX') == 'Left' for x in labels)
        rows = blocks(content, 'GraphButton')
        assert len(rows) == count
        for i, row in enumerate(rows):
            assert par(row, 'Name') == f'SolKeyRow{category}_{i}'
            assert par(row, 'Pos') == f'334,{2+30*i},0'
            assert par(row, 'Size') == '21,21'
            assert 334 + 21 <= content_width
            assert 2 + 30*i + 21 <= 30*count
            for state, suffix in (('ImageNormal', 'N'), ('ImageNormalA', 'A'),
                                  ('ImageDown', 'D'), ('ImageDisable', 'H')):
                assert par(row, state) == 'GI,Bm.FormCount2.2Add' + suffix
                assert not any(x.type == DATItem.PAR and x.name == state + '_Pos'
                               for x in row.childs)
    print('PASS settings merge: vanilla scrollbar, six content templates, 173 add buttons and compact reset')


if __name__ == '__main__':
    run(sys.argv[1])
