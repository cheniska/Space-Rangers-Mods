program x86len_check;
{ Verifies gh_x86.pas against instruction boundaries exported from IDA (tools\x86len_export.py).
  Usage: x86len_check <Rangers.exe> <x86len.bin>      exit code 0 = no mismatches }
{$mode objfpc}{$H+}
uses SysUtils, Classes, gh_x86;

var
  exe, lst: TMemoryStream;
  base, nt, so: LongWord;
  nsec, opt: Word;
  secVA, secSize, secRaw: array[0..31] of LongWord;
  i, total, bad, unknown: Integer;
  ea, sz: LongWord;
  buf: array[0..15] of Byte;
  d: TX86Insn;
  k: Integer;
  hist: array[0..511] of Integer;
  s: string;

function ReadVA(va: LongWord; out p: PByte; out avail: Integer): Boolean;
var j: Integer; off: LongWord;
begin
  Result := False;
  for j := 0 to nsec - 1 do
    if (va >= base + secVA[j]) and (va < base + secVA[j] + secSize[j]) then
    begin
      off := secRaw[j] + (va - base - secVA[j]);
      p := PByte(exe.Memory) + off;
      avail := Integer(secSize[j] - (va - base - secVA[j]));
      if avail > 15 then avail := 15;
      Exit(True);
    end;
end;

var pp: PByte; av: Integer;
begin
  exe := TMemoryStream.Create; exe.LoadFromFile(ParamStr(1));
  lst := TMemoryStream.Create; lst.LoadFromFile(ParamStr(2));
  nt := PLongWord(PByte(exe.Memory) + $3C)^;
  nsec := PWord(PByte(exe.Memory) + nt + 6)^;
  opt := PWord(PByte(exe.Memory) + nt + 20)^;
  base := PLongWord(PByte(exe.Memory) + nt + 24 + 28)^;
  so := nt + 24 + opt;
  for i := 0 to nsec - 1 do
  begin
    secSize[i] := PLongWord(PByte(exe.Memory) + so + i * 40 + 8)^;
    secVA[i] := PLongWord(PByte(exe.Memory) + so + i * 40 + 12)^;
    if PLongWord(PByte(exe.Memory) + so + i * 40 + 16)^ < secSize[i] then secSize[i] := PLongWord(PByte(exe.Memory) + so + i * 40 + 16)^;
    secRaw[i] := PLongWord(PByte(exe.Memory) + so + i * 40 + 20)^;
  end;
  total := 0; bad := 0; unknown := 0;
  FillChar(hist, SizeOf(hist), 0);
  for i := 0 to lst.Size div 8 - 1 do
  begin
    ea := PLongWord(PByte(lst.Memory) + i * 8)^; sz := PLongWord(PByte(lst.Memory) + i * 8 + 4)^;
    if not ReadVA(ea, pp, av) then Continue;
    Inc(total);
    if not X86Decode(pp, av, d) then
    begin
      Inc(unknown); if unknown <= 25 then begin s := ''; for k := 0 to 7 do s := s + IntToHex(pp[k], 2) + ' '; WriteLn('UNKNOWN @', IntToHex(ea, 8), ' ida=', sz, ': ', s); end;
      Continue;
    end;
    { IDA fuses FWAIT (9B) with the x87 instruction behind it; that is the same bytes, two decoder steps }
    if (pp[0] = $9B) and (d.len = 1) and (sz > 1) and (av > 1) then
    begin
      if X86Decode(pp + 1, av - 1, d) and (LongWord(d.len + 1) = sz) then Continue;
      d.len := 1;
    end;
    if LongWord(d.len) <> sz then
    begin
      Inc(bad);
      if bad <= 25 then begin s := ''; for k := 0 to 7 do s := s + IntToHex(pp[k], 2) + ' '; WriteLn('MISMATCH @', IntToHex(ea, 8), ' ida=', sz, ' mine=', d.len, ': ', s); end;
    end;
  end;
  WriteLn('checked ', total, ' instructions: mismatches ', bad, ', unknown ', unknown);
  if (bad = 0) and (unknown = 0) then Halt(0) else Halt(1);
end.
