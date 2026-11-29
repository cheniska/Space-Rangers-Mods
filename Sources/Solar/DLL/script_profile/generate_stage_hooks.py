"""Generate checked, passive TStar.NextDay stage probes for this Rangers.exe build."""
from pathlib import Path
import hashlib
import json
import pefile

HERE = Path(__file__).resolve().parent
DLL = HERE.parent
TABLES = DLL / 'core/tables'
IMAGES = (
    (Path('E:/disasm2500/Rangers.exe'), 'symbols.src',
     'C98A65BB9A9C4A629CBEB854AA8BB52C61A2D0062DE468DAC9B0384FABC62F2D'),
    (DLL / 'builds/Rangers_2026-10-06.exe', 'symbols.6AC53B97.src',
     'E43A4B15503C705EEBE2D8CE5778C2A2FB090DB515A3FD86D319E5C5AA692EBF'),
)
sites = json.loads((HERE / 'stage_sites.json').read_text(encoding='utf-8'))
assert len(sites['sites']) == 96
for exe, source, expected_sha256 in IMAGES:
    assert hashlib.sha256(exe.read_bytes()).hexdigest().upper() == expected_sha256, exe
    address, = (int(line.split('|')[2], 16)
                for line in (TABLES / source).read_text(encoding='utf-8').splitlines()
                if line.startswith('func|ADDR_TStar_NextDay|'))
    if source == 'symbols.src':
        assert address == sites['base']
    pe = pefile.PE(str(exe), fast_load=True)
    for site in sites['sites']:
        raw = bytes.fromhex(site['bytes'])
        assert raw == b'\xc7\x85\xac\xfe\xff\xff' + site['stage'].to_bytes(4, 'little')
        rva = address + site['offset'] - pe.OPTIONAL_HEADER.ImageBase
        assert pe.get_data(rva, len(raw)) == raw, (exe, site['stage'])

# These tiny adjacent stores execute once per ship per movement step. Timing
# each one adds millions of callbacks to a turn; the surrounding markers still
# partition the entire ship loop as one measured stage.
GROUPED_STAGES = {2930, 2971, 2972, 29731, 29732, 29733, 29734,
                  29735, 2974, 2975, 2976, 2977, 2978}
selected = [s for s in sites['sites'] if s['stage'] not in GROUPED_STAGES]

def pascal_array(name, values, element_type):
    return f'  {name}:array[0..{len(values)-1}]of {element_type}=('+','.join(values)+');\n'

constants = f'const\n  STAGE_SITE_COUNT={len(selected)};\n'
constants += pascal_array('StageOffsets', [f'${s["offset"]:X}' for s in selected], 'LongWord')
constants += pascal_array('StageValues', ['0']+[str(s['stage']) for s in selected], 'LongInt')
constants += pascal_array('StagePatterns', ["'"+' '.join(s['bytes'][i:i+2].upper() for i in range(0,20,2))+"'" for s in selected], 'PAnsiChar')
(HERE / 'stage_sites.inc').write_text(constants, encoding='utf-8')

wrappers = []
for i in range(len(selected)):
    wrappers.append(f'''procedure WrapStage{i}; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword {i+1}
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+{4*i}]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+{4*i}]
end;
''')
wrappers.append('const StageWrappers:array[0..STAGE_SITE_COUNT-1]of Pointer=('+','.join(f'@WrapStage{i}' for i in range(len(selected)))+');\n')
(HERE / 'stage_wrappers.inc').write_text('\n'.join(wrappers), encoding='utf-8')
print(f'PASS {len(sites["sites"])} verified sites, {len(selected)} timed boundaries; both EXE files and stage offsets match')
