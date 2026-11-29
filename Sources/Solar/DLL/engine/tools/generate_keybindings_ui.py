"""Install the SolUtilities keybinding catalog and CfgSettings layout.

The source files are UTF-16LE with BOM. Run after changing
key_bindings_catalog.tsv; the generated blocks are delimited by stable comments
outside the DAT grammar only in this script, so an existing install is replaced
by looking for its unique top-level block / Main form block.
"""
from pathlib import Path

ROOT = Path('E:/disasm2500')
ENGINE = Path('E:/disasm2500_dev/DLL/engine')
MOD = ROOT / 'Mods/Solar/SolUtilities/CFG'


def catalog():
    result = []
    seen = set()
    for lineno, line in enumerate((ENGINE / 'key_bindings_catalog.tsv').read_text(encoding='utf-8').splitlines(), 1):
        if not line or line.startswith('#'):
            continue
        fields = line.split('|')
        if len(fields) != 6:
            raise ValueError(f'catalog line {lineno}: expected six fields')
        ident, category, key, mods, ru, en = fields
        category, key, mods = int(category), int(key), int(mods)
        if not 0 <= category <= 5 or not 1 <= key <= 255 or not 0 <= mods <= 7:
            raise ValueError(f'catalog line {lineno}: invalid numeric field')
        if ident in seen:
            raise ValueError(f'catalog line {lineno}: duplicate id {ident}')
        seen.add(ident)
        result.append((ident, category, key, mods, ru, en))
    if len(result) > 192:
        raise ValueError('native binding table capacity exceeded')
    return result


def lang_block(rows, language):
    ru = language == 'Rus'
    categories = (
        ('Космос', 'Space'), ('Корабль', 'Ship'),
        ('Планета и станция', 'Planet and station'), ('Аркадный бой', 'Arcade battle'),
        ('Меню', 'Menus'), ('Диалоги и интерфейс', 'Dialogs and interface'),
    )
    strings = {
        'Tab': ('Управление', 'Controls'),
        'Change': ('Изменить', 'Change'),
        'Previous': ('Назад', 'Previous'),
        'Next': ('Далее', 'Next'),
        'Reset': ('Сброс', 'Reset'),
        'PressKey': ('Нажмите новую клавишу (Esc — отмена)', 'Press a new key (Esc cancels)'),
        'Conflict': ('Клавиша уже назначена действию: ', 'Key already assigned to: '),
        'Invalid': ('Эта клавиша недоступна или требует другие модификаторы.',
                    'This key is unavailable or requires different modifiers.'),
    }
    strings['CategoryTitle'] = ('Категория', 'Category')
    out = ['SolKeys ^{']
    out.extend(f'    {name}={value[int(not ru)]}' for name, value in strings.items())
    out.append('    Category ^{')
    out.extend(f'        {i}={pair[int(not ru)]}' for i, pair in enumerate(categories))
    out.extend(('    }', '    Bindings ^{'))
    for ident, category, key, mods, ru_caption, en_caption in rows:
        caption = ru_caption if ru else en_caption
        out.extend((f'        {ident} ^{{', f'            Category={category}',
                    f'            Key={key}', f'            Modifiers={mods}',
                    f'            Caption={caption}', '        }'))
    out.extend(('    }', '}'))
    return '\r\n'.join(out) + '\r\n'


def button(name, x, y, width, caption, code, indent=16, tab=False, font=None):
    sp = ' ' * indent
    out = [f'{sp}GraphButton ^{{', f'{sp}    Name={name}', f'{sp}    Caption={caption}',
           f'{sp}    Pos={x},{y},{-3 if tab else -4}', f'{sp}    Size={width},25',
           f'{sp}    Kind={"Fix" if tab else "Normal"}', f'{sp}    KindHit=Rect',
           f'{sp}    ImageNormal=GI,Bm.FormOptions2.2PageN',
           f'{sp}    ImageNormalA=GI,Bm.FormOptions2.2PageA',
           f'{sp}    ImageDown=GI,Bm.FormOptions2.2PageD',
           f'{sp}    Font=Font.{font or ("2Ranger" if tab else "2Normal")}',
           f'{sp}    CaptionColorNormal=88,229,255',
           f'{sp}    CaptionColorNormalA=88,229,255',
           f'{sp}    CaptionColorDown=0,0,0', f'{sp}    CaptionColorDownA=0,0,0',
           f'{sp}    Style=Style.GB.SoundNormal', f'{sp}    OnPressCode ^{{',
           f'{sp}        SolKeys ^{{']
    for index, statement in enumerate(code if isinstance(code, list) else [code]):
        out.append(f'{sp}            {index:03}={statement}')
    out.extend((f'{sp}        }}', f'{sp}    }}', f'{sp}}}'))
    if tab or font == '2Ranger':
        out.insert(6, f'{sp}    CaptionSme=0,-2,0,-2')
    return '\n'.join(out)


def plus_button(name, x, y, code, indent=20, minus=False):
    """Use the same 21x21 add/sub controls as SolChoosePortraits.Header."""
    sp = ' ' * indent
    image = 'Sub' if minus else 'Add'
    out = [f'{sp}GraphButton ^{{', f'{sp}    Name={name}',
           f'{sp}    Pos={x},{y},0', f'{sp}    Size=21,21',
           f'{sp}    Auto=None', f'{sp}    Kind=Normal', f'{sp}    KindHit=Rect',
           f'{sp}    ImageNormal=GI,Bm.FormCount2.2{image}N',
           f'{sp}    ImageNormalA=GI,Bm.FormCount2.2{image}A',
           f'{sp}    ImageDown=GI,Bm.FormCount2.2{image}D',
           f'{sp}    ImageDisable=GI,Bm.FormCount2.2{image}H',
           f'{sp}    Style=Style.GB.SoundNormal', f'{sp}    OnPressCode ^{{',
           f'{sp}        SolKeys ^{{', f'{sp}            00={code}',
           f'{sp}        }}', f'{sp}    }}', f'{sp}}}']
    return '\n'.join(out)


def label(name, x, y, width, height=25, indent=16, wrap=False,
          text_key=None, align_x='Left', align_y=None):
    sp = ' ' * indent
    out = [f'{sp}Label ^{{', f'{sp}    Name={name}', f'{sp}    AlignX={align_x}',
           f'{sp}    Pos={x},{y},-4', f'{sp}    Size={width},{height}',
           f'{sp}    Font=Font.2Normal',
           f'{sp}    AlignY={align_y or ("Top" if wrap else "CenterEx")}',
           f'{sp}    TextColor=205,205,205']
    if wrap:
        out.append(f'{sp}    WordWrap=True')
    if text_key:
        out.append(f'{sp}    Text={text_key}')
    out.append(f'{sp}}}')
    return '\n'.join(out)


def main_block():
    out = ['    CfgSettings ^{', '        Panel ^{', '            Name=MainPanel',
           '            OnKey ^{', '                SolKeys ^{',
           '                    00=int solKeyResult=SolKeysResult();',
           "                    01=if(solKeyResult>=0) MessageBox(CT('SolKeys.Conflict')+SolKeysName(solKeyResult),33);",
           "                    02=if(solKeyResult==-3) MessageBox(CT('SolKeys.Invalid'),33);",
           '                }', '            }', '            Panel ^{']
    close_code = "SolKeysView(2,0); InterfaceState('CfgSettings','SolKeysPanel',0); InterfaceState('CfgSettings','Warning',1); InterfaceState('CfgSettings','WarningMod',1); UICheckElement('CfgSettings','ButSolKeys','IsDown',0);"
    for _ in range(4):
        out.extend(('                GraphButton ^{', '                    OnPressCode ^{',
                    '                        SolKeysClose ^{', f'                            00={close_code}',
                    '                        }', '                    }', '                }'))
    open_code = ["InterfaceState('CfgSettings','Warning',0);",
                 "InterfaceState('CfgSettings','WarningMod',0);",
                 "InterfaceState('CfgSettings','SolKeysPanel',1);"]
    open_code += [f"SolUiTemplate('CfgSettings','PanelSet','SolKeys.Templates.Category{i}');"
                  for i in range(6)]
    open_code += [f"UICheckElement('CfgSettings','ButGroup{i}','IsDown',0);"
                  for i in range(4)]
    open_code += ["UICheckElement('CfgSettings','ButSolKeys','IsDown',1);",
                  "SolKeysRefresh();"]
    out.append(button('ButSolKeys', 69, 279, 124, 'SolKeys.Tab',
                      open_code, 16, tab=True))
    # The base child panel contains ModeLeftPanel and ModeRightPanel before our canvas.
    out.extend(('                Panel ^{', '                }', '                Panel ^{',
                '                }', '                Panel ^{', '                    Active=False',
                '                    Name=SolKeysPanel', '                    Pos=48,330,-4',
                '                    Size=169,300', '                    MouseBlocking=False'))
    out.append(plus_button('SolKeyCategoryPrev', 0, 2, 'SolKeysView(0,-1);', minus=True))
    out.append(label('SolKeyCategoryTitle', 22, 0, 125, 25, indent=20,
                     text_key='SolKeys.CategoryTitle', align_x='Center'))
    out.append(plus_button('SolKeyCategoryNext', 148, 2, 'SolKeysView(0,1);'))
    out.append(label('SolKeyCategory', 0, 35, 169, 65, indent=20,
                     wrap=True, align_x='Center', align_y='CenterEx'))
    out.append(label('SolKeyStatus', 21, 120, 124, 70, indent=20, wrap=True))
    out.append(button('SolKeyReset', 21, 200, 124, 'SolKeys.Reset', 'SolKeysReset();', 20,
                      font='2Ranger'))
    out.extend(('                }', '            }', '        }', '    }'))
    return '\n'.join(out) + '\n'


def templates_block():
    rows = catalog()
    out = ['SolKeys ^{', '    Templates ^{']
    for category in range(6):
        group = [row for row in rows if row[1] == category]
        out.extend((f'        Category{category} ^{{', '            Panel ^{',
                    f'                Name=SolKeyContent{category}',
                    '                Pos=0,0,-1,w',
                    f'                Size=360,{len(group)*30}',
                    '                Active=False'))
        for i, _ in enumerate(group):
            y = i * 30
            out.append(label(f'SolKeyName{category}_{i}', 0, y, 220, indent=20))
            out.append(label(f'SolKeyValue{category}_{i}', 222, y, 102, indent=20))
            out.append(plus_button(f'SolKeyRow{category}_{i}', 334, y + 2,
                                   f'SolKeysSelect({i});'))
        out.extend(('            }', '        }'))
    out.extend(('    }', '}'))
    return '\n'.join(out) + '\n'


def install():
    rows = catalog()
    for language in ('Rus', 'Eng'):
        path = MOD / language / 'Lang.txt'
        text = path.read_text(encoding='utf-16')
        if '\nSolKeys ^{' in text:
            raise ValueError(f'{path}: SolKeys already present')
        text = text.replace('DLLSettings ^{', 'DLLSettings ^{\n    KeyBindings ^{\n        Enable=1\n    }', 1)
        text += '\n' + lang_block(rows, language)
        path.write_text(text, encoding='utf-16')
    path = MOD / 'Main.txt'
    text = path.read_text(encoding='utf-16')
    if 'Name=SolKeysPanel' in text:
        raise ValueError('Main already has keybindings UI')
    needle = '    ModsManager ^{'
    if needle not in text:
        raise ValueError('ModsManager insertion anchor not found')
    text = text.replace(needle, main_block() + needle, 1)
    text += '\n' + templates_block()
    path.write_text(text, encoding='utf-16')
    print(f'Generated {len(rows)} bindings in Rus/Eng Lang and CfgSettings Main')


def refresh_existing(mod_dir=MOD):
    """Regenerate the installed controls without replacing binding translations."""
    path = mod_dir / 'Main.txt'
    text = path.read_text(encoding='utf-16')
    start = text.index('    CfgSettings ^{')
    end = text.index('    ModsManager ^{', start)
    text = text[:start] + main_block() + text[end:]
    start = text.index('\nSolKeys ^{')
    text = text[:start] + '\n' + templates_block()
    path.write_text(text, encoding='utf-16')
    for language, caption in (('Rus', 'Категория'), ('Eng', 'Category')):
        path = mod_dir / language / 'Lang.txt'
        text = path.read_text(encoding='utf-16')
        if '    CategoryTitle=' not in text:
            anchor = 'SolKeys ^{\n'
            assert text.count(anchor) == 1
            text = text.replace(anchor, anchor + f'    CategoryTitle={caption}\n', 1)
            path.write_text(text, encoding='utf-16')


if __name__ == '__main__':
    install()
