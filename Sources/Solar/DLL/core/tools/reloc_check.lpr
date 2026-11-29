program reloc_check;
{ Offline version of SolHook's GH_F_RELOC feasibility test (same decoder, same rules as gh_core.RelocTrampoline):
  reloc_check <Rangers.exe> <hexaddr> [<hexaddr> ...]
  prints one line per address:  <addr> OK <dlen> <len len len ...> [branches]   |   <addr> FAIL <reason> <bytes>
  Used by hook_audit.py; exit code 0 always (the caller parses the lines). }
{$mode objfpc}{$H+}
uses SysUtils, Classes, gh_x86;

var
  exe: TMemoryStream;
  base, nt, so: LongWord;
  nsec, opt: Word;
  secVA, secSize, secRaw: array[0..31] of LongWord;
  i: Integer;

function Locate(va: LongWord; out p: PByte; out avail: Integer): Boolean;
var j: Integer; off: LongWord;
begin
  Result := False;
  for j := 0 to nsec - 1 do
    if (va >= base + secVA[j]) and (va < base + secVA[j] + secSize[j]) then
    begin
      off := secRaw[j] + (va - base - secVA[j]);
      p := PByte(exe.Memory) + off;
      avail := Integer(secSize[j] - (va - base - secVA[j]));
      if avail > 32 then avail := 32;
      Exit(True);
    end;
end;

function Bytes(p: PByte; n: Integer): string;
var k: Integer;
begin
  Result := '';
  for k := 0 to n - 1 do Result := Result + IntToHex(p[k], 2) + ' ';
end;

{ gate mode: [pre instructions] ; jcc, at least 5 bytes, no branch before the jcc, no esp-addressed operand }
procedure CheckGate(addr: LongWord);
var p: PByte; av, total, n, k: Integer; ins: TX86Insn; s: string; jcc: Boolean; tgt: LongInt;
begin
  if not Locate(addr, p, av) then begin WriteLn(IntToHex(addr, 8), ' FAIL not-in-image'); Exit; end;
  total := 0; n := 0; s := ''; jcc := False;
  while (n < 6) and not jcc do
  begin
    if not X86Decode(p + total, av - total, ins) then begin WriteLn(IntToHex(addr, 8), ' FAIL undecodable-at+', total, ' ', Bytes(p, 12)); Exit; end;
    s := s + IntToStr(ins.len) + '(base ' + IntToStr(ins.baseReg) + ') ';
    if ins.branch in [xbJcc8, xbJcc32] then
    begin
      jcc := True; tgt := total + ins.len + ins.rel;
      Inc(total, ins.len);
      if total < 5 then begin WriteLn(IntToHex(addr, 8), ' FAIL pair-shorter-than-5 ', s); Exit; end;
      if n = 0 then begin WriteLn(IntToHex(addr, 8), ' FAIL no-instruction-before-jcc'); Exit; end;
      WriteLn(IntToHex(addr, 8), ' OK gate ', total, ' ', s, '[jcc ', ins.cc, ' -> ', IntToHex(addr + LongWord(tgt), 8), '] | ', Bytes(p, total));
      Exit;
    end;
    if ins.branch <> xbNone then begin WriteLn(IntToHex(addr, 8), ' FAIL branch-before-jcc ', s); Exit; end;
    if ins.usesEsp then begin WriteLn(IntToHex(addr, 8), ' FAIL esp-operand-before-jcc ', s); Exit; end;
    Inc(total, ins.len); Inc(n);
  end;
  WriteLn(IntToHex(addr, 8), ' FAIL no-jcc-within-6 ', s);
end;

procedure Check(addr: LongWord);
var p: PByte; av, total, n, k: Integer; ins: array[0..15] of TX86Insn; offs: array[0..15] of Integer; s: string; tgt: LongInt; bad: Boolean;
begin
  if not Locate(addr, p, av) then begin WriteLn(IntToHex(addr, 8), ' FAIL not-in-image'); Exit; end;
  total := 0; n := 0; s := '';
  while total < 5 do
  begin
    if (n > 15) or not X86Decode(p + total, av - total, ins[n]) then
    begin WriteLn(IntToHex(addr, 8), ' FAIL undecodable-at+', total, ' ', Bytes(p, 12)); Exit; end;
    offs[n] := total; Inc(total, ins[n].len); s := s + IntToStr(ins[n].len) + ' '; Inc(n);
  end;
  bad := False;
  for k := 0 to n - 1 do
    if ins[k].branch <> xbNone then
    begin
      tgt := offs[k] + ins[k].len + ins[k].rel;
      s := s + '[br->' + IntToStr(tgt) + ']';
      if (tgt >= 0) and (tgt < total) then bad := True;
    end;
  if bad then WriteLn(IntToHex(addr, 8), ' FAIL branch-into-displaced ', s, ' ', Bytes(p, total))
  else WriteLn(IntToHex(addr, 8), ' OK ', total, ' ', s, ' | ', Bytes(p, total));
end;

begin
  exe := TMemoryStream.Create; exe.LoadFromFile(ParamStr(1));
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
  for i := 2 to ParamCount do
    if (Length(ParamStr(i)) > 0) and (ParamStr(i)[1] = 'g') then CheckGate(LongWord(StrToInt('$' + Copy(ParamStr(i), 2, 20))))
    else Check(LongWord(StrToInt('$' + ParamStr(i))));
end.
