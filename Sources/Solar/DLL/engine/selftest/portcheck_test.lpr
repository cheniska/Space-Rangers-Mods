program portcheck_test;
{ Host test of the pure NextDay-port data self-check rules (portcheck_logic). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, Classes, portcheck_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var t: WideString; s: AnsiString; f: TextFile; u: UTF8String;
begin
  Check(MaskProblems(EXPECT_COALITION_MASK, EXPECT_PIRATECLAN_MASK) = '', 'the expected tables give no problems');
  { the buggy reads of the old helpers: the pointer variable's own bytes ($58 and $87) }
  s := MaskProblems($58, $87);
  Check(s <> '', 'the old wrong reads are caught');
  Check(Pos('PlanetOwnerMasks.Coalition: owner 2 (Human) reads NO, expected YES', s) > 0, 'Human missing from the coalition is named');
  Check(Pos('PlanetOwnerMasks.PirateClan: owner 2 (Human) reads YES, expected NO', s) > 0, 'Human wrongly in the clan mask is named');
  Check(MaskProblems(EXPECT_COALITION_MASK, 0) <> '', 'an empty clan mask is a problem');
  Check(MaskProblems($FF, EXPECT_PIRATECLAN_MASK) <> '', 'an all-owners coalition mask is a problem');
  Check(Pos('owner 7', MaskProblems(EXPECT_COALITION_MASK, 0)) > 0, 'the pirate owner is named when missing from the clan mask');
  t := DefaultWarningText;
  Check(Pos('SolHook.log', string(t)) > 0, 'the warning names the log file');
  Check(Pos('bug report', string(t)) > 0, 'the English half asks for a bug report');
  { write the Russian half so a human can read it }
  u := '';
  with TFileStream.Create(ParamStr(0) + '.warning.txt', fmCreate) do try WriteBuffer(PWideChar(t)^, Length(t) * 2); finally Free; end;
  if fails = 0 then WriteLn('portcheck_test: ALL PASSED') else Halt(1);
end.
