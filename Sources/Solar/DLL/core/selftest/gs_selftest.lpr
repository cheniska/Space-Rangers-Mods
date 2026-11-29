program gs_selftest;
{ Self-test of the SolHook symbol resolver on a synthetic PE image. Exit code 0 = all passed. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

uses Windows, gh_symbols;

const
  VBASE = $400000;
  TDS   = $11223344;

var
  img: array[0..$2FFF] of Byte;
  fails: Integer = 0;
  why: AnsiString;
  fpChecked, fpBad: LongInt;
  grpName, grpSym: AnsiString;

procedure Check(cond: Boolean; const what: string);
begin
  if cond then WriteLn('PASS  ', what) else begin WriteLn('FAIL  ', what); Inc(fails); end;
end;

{ FNV-1a of n image bytes at offset off -- an independent copy of the resolver's algorithm }
function Fnv(off, n: Integer): LongWord;
var k: Integer;
begin
  Result := $811C9DC5;
  for k := 0 to n - 1 do Result := (Result xor img[$1100 + off + k]) * $01000193;
end;

procedure Log(const who, text: AnsiString);
begin
  WriteLn('      [', who, '] ', text);
end;

procedure P32(off: Integer; v: LongWord);
begin
  PLongWord(@img[off])^ := v;
end;

procedure P16(off: Integer; v: Word);
begin
  PWord(@img[off])^ := v;
end;

procedure PB(off: Integer; const b: array of Byte);
var i: Integer;
begin
  for i := 0 to High(b) do img[off + i] := b[i];
end;

procedure Section(idx: Integer; va, size, chars: LongWord);
var o: Integer;
begin
  o := $178 + idx * 40;
  P32(o + 8, size); P32(o + 12, va); P32(o + 16, size); P32(o + 36, chars);
end;

procedure BuildImage;
begin
  FillChar(img, SizeOf(img), 0);
  P16(0, $5A4D); P32($3C, $80);
  P32($80, $00004550);
  P16($86, 2);                    { sections }
  P32($88, TDS);                  { TimeDateStamp }
  P16($94, $E0);                  { SizeOfOptionalHeader }
  P16($98, $010B);                { PE32 }
  P32($98 + 28, VBASE);           { ImageBase }
  P32($98 + 56, $3000);           { SizeOfImage }
  Section(0, $1000, $1000, $60000020);   { .text: code, executable }
  Section(1, $2000, $1000, $C0000040);   { .data }

  { F1 @0x401100: unique function }
  PB($1100, [$55,$8B,$EC,$83,$C4,$F4,$53,$56,$57,$E8,$11,$22,$33,$44,$5F,$5E,$5B,$C9,$C3]);
  { two identical byte runs: ambiguous signature }
  PB($1200, [$AA,$BB,$CC,$DD,$EE,$01,$02,$03]);
  PB($1300, [$AA,$BB,$CC,$DD,$EE,$09,$02,$03]);
  { G1 @0x401400: mov eax,[0x402050]; mov eax,[eax]; ret }
  PB($1400, [$A1,$50,$20,$40,$00,$8B,$00,$C3]);
  P32($2050, $12345678);
  { C1 @0x401500: call F1 }
  PB($1500, [$13,$37,$E8,$00,$00,$00,$00,$90,$C3]);
  P32($1503, LongWord(LongInt($401100) - LongInt($401502 + 5)));
  { Delphi class TFoo: name string @0x402100, VMT @0x402300 }
  PB($2100, [$04, Ord('T'), Ord('F'), Ord('o'), Ord('o')]);
  P32($2300 - $4C, $402300);      { vmtSelfPtr }
  P32($2300 - $2C, $402100);      { vmtClassName }
  P32($2300 + $1C, $401100);      { a slot }
end;

procedure WriteTable(const name: string; build: LongWord; extra: string);
var f: Text;
begin
  Assign(f, name);
  Rewrite(f);
  WriteLn(f, '# synthetic');
  WriteLn(f, 'SOLSYM|1|build=', HexStr(build, 8));
  WriteLn(f, 'func|F1|55 8B EC 83 C4 F4 53 56 57 E8 ?? ?? ?? ?? 5F 5E 5B C9 C3|0|401100|401100');
  WriteLn(f, 'abs|G1|A1 ?? ?? ?? ?? 8B 00 C3|1|401400|402050');
  WriteLn(f, 'call|C1|13 37 E8 ?? ?? ?? ?? 90 C3|2|401500|401100');
  WriteLn(f, 'vmt|TFoo|TFoo|||402300');
  WriteLn(f, 'vslot|TFoo.Slot|TFoo|1C||40231C');
  WriteLn(f, 'vfunc|TFoo.VMethod|TFoo|1C||401100');
  WriteLn(f, 'alias|F1.Plus6|F1|6||401106');
  WriteLn(f, 'alias|Alias.OfMissing|Missing|2||0');
  WriteLn(f, 'func|Stale|55 8B EC 83 C4 F4 53 56 57 E8 ?? ?? ?? ?? 5F 5E 5B C9 C3|0|401999|401100');
  WriteLn(f, 'func|Amb|AA BB CC DD EE ?? 02 03|0|0|0');
  WriteLn(f, 'func|Missing|DE AD BE EF 00 11 22 33|0|0|0');
  WriteLn(f, 'func|BadExpect|55 8B EC 83 C4 F4 53 56 57 E8 ?? ?? ?? ?? 5F 5E 5B C9 C3|0|401100|401234');
  Write(f, extra);
  Close(f);
end;

begin
  GsLog := @Log;
  BuildImage;
  Check(GsAttach(@img[0], VBASE), 'attach synthetic image');
  Check(GsImageTds = TDS, 'image TimeDateStamp read');

  WriteLn('--- exact build, hints correct / stale');
  WriteTable('gs_exact.gsym', TDS, '');
  Check(GsLoadTable('gs_exact.gsym', False), 'table loaded');
  Check(GsExactBuild, 'build is exact');
  Check(GsResolve('F1') = $401100, 'func via hint');
  Check(GsResolve('G1') = $402050, 'abs: dword inside the matched code');
  Check(GsResolve('C1') = $401100, 'call: target of the E8');
  Check(GsResolve('TFoo') = $402300, 'vmt via hint');
  Check(GsResolve('TFoo.Slot') = $40231C, 'vslot = vmt + 0x1C');
  Check(GsResolve('TFoo.VMethod') = $401100, 'vfunc = the pointer stored in the VMT slot');
  Check(GsResolve('F1.Plus6') = $401106, 'alias = base + offset');
  Check(GsResolve('Alias.OfMissing') = 0, 'alias of an unresolved base is unresolved');
  Check(GsResolve('Stale') = $401100, 'stale hint falls back to a scan');
  Check(GsResolve('Amb') = 0, 'ambiguous signature refused');
  Check(GsResolve('Missing') = 0, 'missing signature refused');
  Check(GsResolve('BadExpect') = 0, 'result <> expect refused');
  Check(GsResolve('NoSuchSymbol') = 0, 'unknown symbol = 0');
  Check(GsResolveAll = 4, 'GsResolveAll: 4 failures (Amb, Missing, BadExpect, Alias.OfMissing)');

  WriteLn('--- exact build, vmt WITHOUT a hint (scan by class name)');
  WriteTable('gs_vmtscan.gsym', TDS, 'vmt|TFoo2|TFoo|||0' + #13#10);
  GsLoadTable('gs_vmtscan.gsym', False);
  Check(GsResolve('TFoo2') = $402300, 'vmt found by class name scan');

  WriteLn('--- different build, not allowed');
  WriteTable('gs_other.gsym', $AAAAAAAA, '');
  Check(GsLoadTable('gs_other.gsym', False), 'table loaded');
  Check(not GsExactBuild, 'build is NOT exact');
  Check(GsResolve('F1') = 0, 'gated: resolves nothing (vanilla)');

  WriteLn('--- different build, migration mode');
  GsLoadTable('gs_other.gsym', True);
  Check(GsResolve('F1') = $401100, 'migration: func by scan');
  Check(GsResolve('G1') = $402050, 'migration: abs by scan');
  Check(GsResolve('C1') = $401100, 'migration: call by scan');
  Check(GsResolve('TFoo') = $402300, 'migration: vmt by class name');
  Check(GsResolve('TFoo.Slot') = $40231C, 'migration: vslot');
  Check(GsResolve('BadExpect') = $401100, 'migration: expect is not enforced on another build');

  WriteLn;
  WriteLn('--- build facts gate + constants');
  WriteTable('gs_facts.gsym', TDS,
    'fact|A.ok|ok|F1' + #13#10 +
    'fact|B.fail|fail|G1' + #13#10 +
    'fact|C.unv|unverified|TFoo' + #13#10 +
    'fact|D.ok2|ok|F1.Plus6' + #13#10 +
    'const|Slot.Index|-0C|a negative hex value' + #13#10 +
    'const|Stack.Size|40|plain hex' + #13#10);
  Check(GsLoadTable('gs_facts.gsym', False), 'table with facts loaded');
  Check(GsFactCount = 4, 'four facts parsed');
  Check(not GsFactBlocks($401100, why), 'site of an ok fact is not blocked');
  Check(GsFactBlocks($402050, why) and (Pos('B.fail', why) > 0), 'site of a failed fact is blocked: ' + why);
  Check(GsFactBlocks($402300, why) and (Pos('not verified', why) > 0), 'unverified fact blocks too: ' + why);
  Check(not GsFactBlocks($401106, why), 'second ok fact: free');
  Check(GsConst('Slot.Index', 7) = -12, 'const: negative hex');
  Check(GsConst('Stack.Size', 7) = $40, 'const: hex');
  Check(GsConst('No.Such', 7) = 7, 'const: default when absent');
  WriteLn;
  WriteLn('--- build check: function fingerprints + hook groups');
  WriteTable('gs_fp.gsym', TDS,
    'fp|401100|19|' + HexStr(Fnv(0, 19), 8) + '|F1' + #13#10 +
    'fp|401400|8|DEADBEEF|G1' + #13#10 +
    'grp|Good|F1' + #13#10 +
    'grp|Bad|G1' + #13#10);
  Check(GsLoadTable('gs_fp.gsym', False), 'table with fingerprints loaded');
  Check(GsFpCount = 2, 'two fingerprints parsed');
  Check(GsGroupCount = 2, 'two group lines parsed');
  Check(not GsFpBlocks($401404, why), 'before the verification nothing is blocked');
  Check(GsFpVerifyAll(fpChecked, fpBad) and (fpChecked = 2) and (fpBad = 1), 'verification: 2 checked, 1 differs');
  Check(GsFpBlocks($401404, why) and (Pos('G1', why) > 0), 'an address inside the bad function is blocked: ' + why);
  Check(not GsFpBlocks($401100, why), 'an address inside the good function is free');
  Check(not GsFpBlocks($401500, why), 'an address outside every fingerprinted function is free');
  Check(GsGroupAt(1, grpName, grpSym) and (grpName = 'Bad') and (grpSym = 'G1'), 'group line 1 = Bad on G1');
  Check(not GsGroupAt(2, grpName, grpSym), 'no group line 2');
  Check(GsFpVerifyAll(fpChecked, fpBad), 'a second verification is a no-op (the first one is the clean bytes)');
  GsLoadTable('gs_other.gsym', False);
  Check(not GsFactBlocks($402050, why), 'another build: gated, nothing is blocked (nothing resolves either)');
  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
