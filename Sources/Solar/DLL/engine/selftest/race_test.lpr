program race_test;
{ Host test of the pure per-race rules (race_logic, lang_num). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, race_logic, lang_num;

var
  fails: LongInt = 0;
  fakeMain: array of string;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

procedure Cfg(const line: string);
begin
  SetLength(fakeMain, Length(fakeMain) + 1);
  fakeMain[High(fakeMain)] := line;
end;

function Rd(const path: WideString; out value: WideString): Boolean;
var i, p: LongInt; l: string;
begin
  Result := False; value := '';
  for i := 0 to High(fakeMain) do
  begin
    l := fakeMain[i];
    p := Pos('=', l);
    if Copy(l, 1, p - 1) = string(path) then begin value := WideString(Copy(l, p + 1, Length(l))); Result := True; Exit; end;
  end;
end;

function Near(a, b: Double): Boolean;
begin
  Result := Abs(a - b) < 0.0001;
end;

procedure Vanilla(var t: TRcTable);
const
  INV: array[0..RC_RACES - 1] of Single = (0.85, 0.95, 1.0, 1.1, 1.15);
var r, g: LongInt;
begin
  FillChar(t, SizeOf(t), 0);
  for r := 0 to RC_RACES - 1 do
  begin
    t[r].Invention := INV[r];
    t[r].Boost := 5 + r;
    t[r].Revolution := 0.003;
    t[r].Friendly := 1.0; t[r].Pirate := 1.0; t[r].Ceiling := 50;
    for g := 0 to RC_GOODS - 1 do begin t[r].Price[g] := 1.0; t[r].Stock[g] := 1.0; end;
  end;
end;

var
  t: TRcTable;
  n: LongInt;
  pr: WideString;
  x: LongInt;

begin
  Check(LnInt('12', x) and (x = 12), 'int');
  Check(LnInt(' -3 ', x) and (x = -3), 'negative int with blanks');
  Check(LnInt('+7', x) and (x = 7), 'plus sign');
  Check(not LnInt('', x), 'empty');
  Check(not LnInt('1.5', x), 'a point');
  Check(not LnInt('1x', x), 'a letter');
  Check(not LnInt('-', x), 'a sign alone');
  Check(not LnInt('1234567890', x), 'ten digits');

  Vanilla(t);
  Check(RcLooksVanilla(t), 'the vanilla numbers look vanilla');
  t[2].Invention := 1.5;
  Check(not RcLooksVanilla(t), 'an edited table does not');

  { no keys }
  SetLength(fakeMain, 0);
  Vanilla(t);
  n := RcApply(t, @Rd, pr);
  Check((n = 0) and (pr = ''), 'no keys: nothing changes');

  { edits: the names of Race.Color, a comma, both ends of the range }
  SetLength(fakeMain, 0);
  Cfg('Race.Invention.Maloc=1,25');
  Cfg('Race.Invention.Gaal=10');
  Cfg('Race.Boost.Peleng=0');
  Cfg('Race.Boost.Fei=40');
  Cfg('Race.Revolution.People=1');
  Cfg('Race.FriendlyRelation.Maloc=0.1');
  Cfg('Race.PirateRelation.Gaal=2.5');
  Cfg('Race.PirateCeiling.People=100');
  Cfg('Race.Price.Fei.3=0.05');
  Cfg('Race.Stock.Fei.3=0');
  Cfg('Race.Stock.Gaal.7=20');
  Vanilla(t);
  n := RcApply(t, @Rd, pr);
  Check((n = 11) and (pr = ''), 'eleven numbers replaced');
  Check(Near(t[0].Invention, 1.25) and Near(t[4].Invention, 10), 'invention');
  Check((t[1].Boost = 0) and (t[3].Boost = 40), 'boost');
  Check(Near(t[2].Revolution, 1) and Near(t[0].Friendly, 0.1) and Near(t[4].Pirate, 2.5) and (t[2].Ceiling = 100), 'revolution and relations');
  Check(Near(t[3].Price[3], 0.05) and Near(t[3].Stock[3], 0) and Near(t[4].Stock[7], 20), 'price and stock');
  Check(Near(t[1].Invention, 0.95) and (t[0].Boost = 5) and Near(t[3].Price[0], 1.0), 'the others keep the engine numbers');

  { refused }
  SetLength(fakeMain, 0);
  Cfg('Race.Invention.Maloc=0.05');
  Cfg('Race.Invention.Peleng=11');
  Cfg('Race.Boost.People=41');
  Cfg('Race.Boost.Fei=2.5');
  Cfg('Race.Revolution.Gaal=1.5');
  Cfg('Race.PirateCeiling.Maloc=-1');
  Cfg('Race.Price.Gaal.0=0');
  Cfg('Race.Stock.Gaal.1=21');
  Cfg('Race.Invention.Human=2');                 { not a name of Race.Color }
  Cfg('Race.Stock.Gaal.8=2');                    { goods 8 does not exist }
  Vanilla(t);
  n := RcApply(t, @Rd, pr);
  Check(n = 0, 'nothing replaced');
  Check((Pos('Invention.Maloc', string(pr)) > 0) and (Pos('Invention.Peleng', string(pr)) > 0) and (Pos('Boost.People', string(pr)) > 0) and
        (Pos('Boost.Fei', string(pr)) > 0) and (Pos('Revolution.Gaal', string(pr)) > 0) and (Pos('PirateCeiling.Maloc', string(pr)) > 0) and
        (Pos('Price.Gaal.0', string(pr)) > 0) and (Pos('Stock.Gaal.1', string(pr)) > 0), 'every refused key is reported');
  Check(Pos('Human', string(pr)) = 0, 'a wrong race name is never read');
  Check(RcLooksVanilla(t), 'the refused values leave the engine numbers');

  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
