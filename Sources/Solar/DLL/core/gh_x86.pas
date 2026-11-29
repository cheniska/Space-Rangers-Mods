unit gh_x86;
{ ============================================================================
  Minimal 32-bit x86 instruction LENGTH decoder + relative-branch classifier, used by SolHook to
  copy displaced instructions into a trampoline (GH_F_RELOC). Not a disassembler: it only answers
  "how long is the instruction at p" and "is it a relative branch, and where does it go".

  Covers what Delphi/FPC-generated 32-bit code and the x87/MMX/SSE subset of it uses. Anything it
  does not know returns 0 (unknown) and the caller refuses to hook (fail-closed). 16-bit addressing
  (0x67 prefix) is not supported (never emitted by the game's compiler).

  Verified against IDA's instruction boundaries over the whole .text of Rangers.exe
  (core\tools\x86len_check: tools\x86len_export.py -> x86len_check.lpr).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

type
  TX86Branch = (xbNone, xbJcc8, xbJmp8, xbJcc32, xbJmp32, xbCall32, xbLoop8);

  TX86Insn = record
    len: Integer;          { 0 = unknown / undecodable }
    branch: TX86Branch;    { relative branch kind }
    rel: LongInt;          { signed displacement of the branch }
    opOff: Integer;        { offset of the first opcode byte (after prefixes) }
    cc: Byte;              { condition code (0..15) for Jcc }
    op: Byte;              { opcode byte for xbLoop8 (E0..E3) }
    modrm: Integer;        { offset of the ModRM byte, -1 = none }
    baseReg: Integer;      { 0..7 (eax..edi): the register of a memory operand's base, or the rm register when mod = 3; -1 = none / absolute }
    usesEsp: Boolean;      { ESP is a base or an index of the memory operand (a push/pop around it changes the address) }
  end;

function X86Decode(p: PByte; avail: Integer; out insn: TX86Insn): Boolean;
function X86Len(p: PByte): Integer;

implementation

const
  { one-byte opcode flags: 1 = ModRM, 2 = imm8, 4 = imm32 (imm16 with 0x66), 8 = special (see code) }
  F_M = 1; F_I8 = 2; F_IZ = 4; F_SP = 8;

var
  OneTab: array[0..255] of Byte;
  TwoTab: array[0..255] of Byte;
  Ready: Boolean = False;

procedure InitTabs;
var i: Integer;
begin
  FillChar(OneTab, SizeOf(OneTab), 0);
  FillChar(TwoTab, SizeOf(TwoTab), 0);
  { 00..3F ALU blocks }
  for i := 0 to $3F do
    case i and 7 of
      0..3: OneTab[i] := F_M;
      4: OneTab[i] := F_I8;
      5: OneTab[i] := F_IZ;
    end;
  OneTab[$62] := F_M; OneTab[$63] := F_M;
  OneTab[$68] := F_IZ; OneTab[$69] := F_M or F_IZ; OneTab[$6A] := F_I8; OneTab[$6B] := F_M or F_I8;
  for i := $70 to $7F do OneTab[i] := F_I8;                       { jcc rel8 }
  OneTab[$80] := F_M or F_I8; OneTab[$81] := F_M or F_IZ; OneTab[$82] := F_M or F_I8; OneTab[$83] := F_M or F_I8;
  for i := $84 to $8F do OneTab[i] := F_M;
  OneTab[$9A] := F_SP;                                           { call far }
  for i := $A0 to $A3 do OneTab[i] := F_SP;                      { mov al/eax <-> moffs }
  OneTab[$A8] := F_I8; OneTab[$A9] := F_IZ;
  for i := $B0 to $B7 do OneTab[i] := F_I8;
  for i := $B8 to $BF do OneTab[i] := F_IZ;
  OneTab[$C0] := F_M or F_I8; OneTab[$C1] := F_M or F_I8;
  OneTab[$C2] := F_SP; OneTab[$CA] := F_SP;                      { ret imm16 }
  OneTab[$C4] := F_M; OneTab[$C5] := F_M;
  OneTab[$C6] := F_M or F_I8; OneTab[$C7] := F_M or F_IZ;
  OneTab[$C8] := F_SP;                                           { enter }
  OneTab[$CD] := F_I8; OneTab[$D4] := F_I8; OneTab[$D5] := F_I8;
  for i := $D0 to $D3 do OneTab[i] := F_M;
  for i := $D8 to $DF do OneTab[i] := F_M;
  for i := $E0 to $E7 do OneTab[i] := F_I8;                      { loop/jecxz/in/out imm8 }
  OneTab[$E8] := F_IZ; OneTab[$E9] := F_IZ; OneTab[$EA] := F_SP; OneTab[$EB] := F_I8;
  OneTab[$F6] := F_M or F_SP; OneTab[$F7] := F_M or F_SP;        { test has an immediate }
  OneTab[$FE] := F_M; OneTab[$FF] := F_M;
  { two-byte (0F xx) }
  for i := $00 to $03 do TwoTab[i] := F_M;
  TwoTab[$0D] := F_M;
  for i := $10 to $1F do TwoTab[i] := F_M;
  for i := $20 to $23 do TwoTab[i] := F_M;
  for i := $28 to $2F do TwoTab[i] := F_M;
  for i := $40 to $6F do TwoTab[i] := F_M;
  TwoTab[$70] := F_M or F_I8; TwoTab[$71] := F_M or F_I8; TwoTab[$72] := F_M or F_I8; TwoTab[$73] := F_M or F_I8;
  for i := $74 to $76 do TwoTab[i] := F_M;
  for i := $7C to $7F do TwoTab[i] := F_M;
  for i := $80 to $8F do TwoTab[i] := F_IZ;                      { jcc rel32 (always 4 bytes in 32-bit mode) }
  for i := $90 to $9F do TwoTab[i] := F_M;
  TwoTab[$A3] := F_M; TwoTab[$A4] := F_M or F_I8; TwoTab[$A5] := F_M;
  TwoTab[$AB] := F_M; TwoTab[$AC] := F_M or F_I8; TwoTab[$AD] := F_M; TwoTab[$AE] := F_M; TwoTab[$AF] := F_M;
  for i := $B0 to $B7 do TwoTab[i] := F_M;
  TwoTab[$B8] := F_M; TwoTab[$B9] := F_M; TwoTab[$BA] := F_M or F_I8;
  for i := $BB to $BF do TwoTab[i] := F_M;
  TwoTab[$C0] := F_M; TwoTab[$C1] := F_M; TwoTab[$C2] := F_M or F_I8; TwoTab[$C3] := F_M;
  TwoTab[$C4] := F_M or F_I8; TwoTab[$C5] := F_M or F_I8; TwoTab[$C6] := F_M or F_I8; TwoTab[$C7] := F_M;
  for i := $D0 to $FF do TwoTab[i] := F_M;
  Ready := True;
end;

{ length of ModRM + SIB + displacement starting at p (32-bit addressing); 0 = does not fit }
procedure NoteModRM(var insn: TX86Insn; off: Integer; p: PByte);
var modv, rm, sib: Integer;
begin
  insn.modrm := off;
  modv := p[0] shr 6; rm := p[0] and 7;
  insn.baseReg := -1;
  if modv = 3 then begin insn.baseReg := rm; Exit; end;
  if rm = 4 then
  begin
    sib := p[1];                                       { index = 4 (ESP) means "no index"; only the base can be ESP }
    if ((sib and 7) <> 5) or (modv <> 0) then insn.baseReg := sib and 7;
    insn.usesEsp := insn.baseReg = 4;
  end
  else if not ((modv = 0) and (rm = 5)) then
    insn.baseReg := rm;
end;

function ModRMLen(p: PByte; avail: Integer): Integer;
var modv, rm, n: Integer; sibBase: Integer;
begin
  Result := 0;
  if avail < 1 then Exit;
  modv := p[0] shr 6; rm := p[0] and 7; n := 1;
  if modv = 3 then Exit(1);
  if rm = 4 then
  begin
    if avail < 2 then Exit;
    sibBase := p[1] and 7; Inc(n);
    if (modv = 0) and (sibBase = 5) then Inc(n, 4);
  end
  else if (modv = 0) and (rm = 5) then Inc(n, 4);
  if modv = 1 then Inc(n, 1) else if modv = 2 then Inc(n, 4);
  if n > avail then Exit(0);
  Result := n;
end;

function X86Decode(p: PByte; avail: Integer; out insn: TX86Insn): Boolean;
var i, fl, m, immz: Integer; op, reg: Byte; opsz16, addr16: Boolean; two: Boolean;

  function Need(n: Integer): Boolean;
  begin
    Result := i + n <= avail;
  end;

begin
  if not Ready then InitTabs;
  FillChar(insn, SizeOf(insn), 0);
  insn.modrm := -1; insn.baseReg := -1;
  Result := False;
  i := 0; opsz16 := False; addr16 := False;
  while (i < avail) and (i < 4) and (p[i] in [$66, $67, $F0, $F2, $F3, $2E, $36, $3E, $26, $64, $65]) do
  begin
    if p[i] = $66 then opsz16 := True;
    if p[i] = $67 then addr16 := True;
    Inc(i);
  end;
  if addr16 then Exit;
  if i >= avail then Exit;
  insn.opOff := i;
  op := p[i]; Inc(i);
  immz := 4; if opsz16 then immz := 2;
  two := False;
  if op = $0F then
  begin
    if not Need(1) then Exit;
    op := p[i]; Inc(i); two := True;
    if (op = $38) or (op = $3A) then
    begin
      if not Need(1) then Exit;
      Inc(i);                                   { third opcode byte }
      m := ModRMLen(@p[i], avail - i); if m = 0 then Exit;
      NoteModRM(insn, i, @p[i]);
      Inc(i, m);
      if op = $3A then begin if not Need(1) then Exit; Inc(i); end;
      insn.len := i; Exit(True);
    end;
    fl := TwoTab[op];
    { no-operand two-byte opcodes }
    if (fl = 0) and not (op in [$05, $06, $07, $08, $09, $0B, $30, $31, $32, $33, $34, $35, $37, $77, $A0, $A1, $A2, $A8, $A9, $AA, $C8..$CF]) then Exit;
  end
  else fl := OneTab[op];
  if (fl and F_SP) <> 0 then
  begin
    if not two then
      case op of
        $9A: begin if not Need(4 + 2) then Exit; Inc(i, 4 + 2); end;   { ptr16:32 (66 would make it 4: not emitted) }
        $A0..$A3: begin if not Need(4) then Exit; Inc(i, 4); end;
        $C2, $CA: begin if not Need(2) then Exit; Inc(i, 2); end;
        $C8: begin if not Need(3) then Exit; Inc(i, 3); end;
        $EA: begin if not Need(6) then Exit; Inc(i, 6); end;
        $F6, $F7:
          begin
            if not Need(1) then Exit;
            reg := (p[i] shr 3) and 7;
            m := ModRMLen(@p[i], avail - i); if m = 0 then Exit;
            NoteModRM(insn, i, @p[i]);
            Inc(i, m);
            if reg < 2 then
            begin
              if op = $F6 then begin if not Need(1) then Exit; Inc(i); end
              else begin if not Need(immz) then Exit; Inc(i, immz); end;
            end;
          end;
      end;
    insn.len := i; Exit(True);
  end;
  if (fl and F_M) <> 0 then
  begin
    m := ModRMLen(@p[i], avail - i); if m = 0 then Exit;
    NoteModRM(insn, i, @p[i]);
    Inc(i, m);
  end;
  if (fl and F_I8) <> 0 then begin if not Need(1) then Exit; Inc(i); end;
  if (fl and F_IZ) <> 0 then begin if not Need(immz) then Exit; Inc(i, immz); end;
  insn.len := i;
  { relative branches }
  if not two then
  begin
    case op of
      $70..$7F: begin insn.branch := xbJcc8; insn.cc := op and 15; insn.rel := ShortInt(p[i - 1]); end;
      $EB: begin insn.branch := xbJmp8; insn.rel := ShortInt(p[i - 1]); end;
      $E0..$E3: begin insn.branch := xbLoop8; insn.op := op; insn.rel := ShortInt(p[i - 1]); end;
      $E8: if immz = 4 then begin insn.branch := xbCall32; insn.rel := PLongInt(@p[i - 4])^; end else begin insn.len := 0; Exit(False); end;
      $E9: if immz = 4 then begin insn.branch := xbJmp32; insn.rel := PLongInt(@p[i - 4])^; end else begin insn.len := 0; Exit(False); end;
    end;
  end
  else if (op >= $80) and (op <= $8F) then
  begin
    if immz <> 4 then begin insn.len := 0; Exit(False); end;
    insn.branch := xbJcc32; insn.cc := op and 15; insn.rel := PLongInt(@p[i - 4])^;
  end;
  Result := True;
end;

function X86Len(p: PByte): Integer;
var d: TX86Insn;
begin
  if X86Decode(p, 15, d) then Result := d.len else Result := 0;
end;

end.
