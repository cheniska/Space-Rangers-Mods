"""x86len_export.py -- run INSIDE IDA. Writes (ea, size) of every code instruction of every function
to <out> as little-endian uint32 pairs, for tools\\x86len_check.lpr (verifies gh_x86.pas against IDA).
Usage in IDA:  OUT = r'...\\x86len.bin'; exec(open(this).read())"""
import struct, idautils, idc, ida_funcs

OUT = globals().get('OUT', r'E:\disasm2500_dev\DLL\research\migration\x86len.bin')
n = 0
with open(OUT, 'wb') as f:
    for fe in idautils.Functions():
        fn = ida_funcs.get_func(fe)
        for h in idautils.Heads(fn.start_ea, fn.end_ea):
            if idc.is_code(idc.get_full_flags(h)):
                f.write(struct.pack('<II', h, idc.get_item_size(h)))
                n += 1
print('instructions', n, OUT)
