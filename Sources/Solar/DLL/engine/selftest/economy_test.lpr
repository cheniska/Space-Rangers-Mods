program economy_test;
{ Host test of the pure economy rules (economy_logic, lang_num). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, economy_logic, lang_num;

var
  fails: LongInt = 0;
  fakeLang: array of string;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

procedure Cfg(const line: string);
begin
  SetLength(fakeLang, Length(fakeLang) + 1);
  fakeLang[High(fakeLang)] := line;
end;

function Rd(const path: WideString; out value: WideString): Boolean;
var i, p: LongInt; l: string;
begin
  Result := False; value := '';
  for i := 0 to High(fakeLang) do
  begin
    l := fakeLang[i];
    p := Pos('=', l);
    if Copy(l, 1, p - 1) = string(path) then begin value := WideString(Copy(l, p + 1, Length(l))); Result := True; Exit; end;
  end;
end;

function Near(a, b: Single): Boolean;
begin
  Result := Abs(a - b) < 0.0001;
end;

var
  t, v: TEcTable;
  g: TEcGen;
  mul: TEcMul;
  n, i, roll, who: LongInt;
  pr: WideString;
  x: Double;
  sh: array[-1..7] of LongInt;

begin
  { numbers }
  Check(LnPositive('12', x) and (Abs(x - 12) < 1e-9), 'int');
  Check(LnPositive(' 1.25 ', x) and (Abs(x - 1.25) < 1e-9), 'decimal point and blanks');
  Check(LnPositive('1,5', x) and (Abs(x - 1.5) < 1e-9), 'decimal comma');
  Check(not LnPositive('', x), 'empty');
  Check(not LnPositive('-1', x), 'a sign');
  Check(not LnPositive('1x', x), 'a letter after the number');
  Check(not LnPositive('1.2.3', x), 'two points');
  Check(not LnPositive('.', x), 'a point alone');

  { the engine's numbers }
  EcVanilla(t);
  Check(EcLooksVanilla(t), 'the vanilla numbers look vanilla');
  Check(Near(t.Factor[0, 0], 1.15) and Near(t.Factor[2, 2], 1.15) and Near(t.Factor[5, 0], 1.2) and Near(t.Pirate[4], 2.5) and
    Near(t.Invention[0], 0.7) and Near(t.Invention[2], 1.4), 'a few engine numbers');
  Check((t.Shop[0] = -2) and (t.Shop[1] = 0) and (t.Shop[2] = 2) and (t.Events[2] = 2) and (t.Icon[0] = 0) and (t.Icon[1] = 1) and (t.Icon[2] = 2),
    'the engine shop change, events and icons');
  Check(t.Active[0] and t.Active[2] and (not t.Active[3]) and (not t.Active[7]), 'only the three engine economies are active');
  t.Factor[3, 1] := 1.5;
  Check(not EcLooksVanilla(t), 'an edited table is not vanilla');

  { no keys: nothing changes }
  SetLength(fakeLang, 0);
  EcVanilla(t);
  n := EcApplyTypes(t, @Rd, pr) + EcApplyFactors(t, @Rd, pr) + EcApplyPirate(t, @Rd, pr);
  Check((n = 0) and (pr = '') and EcLooksVanilla(t) and (not t.Active[3]), 'no keys: the engine numbers');

  { edits of the engine economies }
  SetLength(fakeLang, 0);
  Cfg('Economy.Factor.0.0=1.5');
  Cfg('Economy.Factor.2.2=1,3');
  Cfg('Economy.Factor.7.1=0.1');
  Cfg('Economy.Factor.7.2=10');
  Cfg('Economy.Invention.2=1,8');
  Cfg('Economy.Invention.0=0.2');
  Cfg('Economy.Shop.1=3');
  Cfg('Economy.Shop.0=-10');
  Cfg('Economy.Events.0=2');
  Cfg('Economy.Icon.1=2');
  Cfg('PirateEconomy.Factor.6=2.25');
  EcVanilla(t);
  n := EcApplyFactors(t, @Rd, pr);
  Check((n = 10) and (pr = ''), 'ten numbers replaced, no problem');
  Check(Near(t.Factor[0, 0], 1.5) and Near(t.Factor[2, 2], 1.3) and Near(t.Factor[7, 1], 0.1) and Near(t.Factor[7, 2], 10),
    'the factors (a comma, both ends of the range)');
  Check(Near(t.Invention[2], 1.8) and Near(t.Invention[0], 0.2) and Near(t.Invention[1], 1.0), 'the invention scales');
  Check((t.Shop[1] = 3) and (t.Shop[0] = -10) and (t.Shop[2] = 2) and (t.Events[0] = 2) and (t.Icon[1] = 2), 'shop, events, icon');
  Check(Near(t.Pirate[6], 1.5), 'the pirate number is not touched by the Economy block');
  n := EcApplyPirate(t, @Rd, pr);
  Check((n = 1) and (pr = '') and Near(t.Pirate[6], 2.25) and Near(t.Pirate[5], 1.3), 'the pirate block replaces its number only');

  { refused values }
  SetLength(fakeLang, 0);
  Cfg('Economy.Factor.0.0=0.05');
  Cfg('Economy.Factor.1.1=11');
  Cfg('Economy.Factor.2.0=x');
  Cfg('Economy.Factor.3.0=-1');
  Cfg('Economy.Invention.1=0');
  Cfg('Economy.Shop.0=11');
  Cfg('Economy.Shop.1=2.5');
  Cfg('Economy.Events.1=3');
  Cfg('Economy.Icon.2=x');
  Cfg('PirateEconomy.Factor.4=0');
  Cfg('Economy.Factor.8.0=2');           { goods 8 does not exist: never read }
  Cfg('Economy.Factor.0.3=2');           { economy 3 is not declared: never read }
  Cfg('Economy.Pirate.4=2');             { the old place of the pirate factor: not read any more }
  EcVanilla(t);
  n := EcApplyFactors(t, @Rd, pr);
  Check(n = 0, 'nothing replaced');
  for i := 0 to 0 do
    Check((Pos('Factor.0.0', string(pr)) > 0) and (Pos('Factor.1.1', string(pr)) > 0) and (Pos('Factor.2.0', string(pr)) > 0) and
          (Pos('Factor.3.0', string(pr)) > 0) and (Pos('Invention.1', string(pr)) > 0) and (Pos('Shop.0', string(pr)) > 0) and
          (Pos('Shop.1', string(pr)) > 0) and (Pos('Events.1', string(pr)) > 0) and (Pos('Icon.2', string(pr)) > 0), 'every refused key is reported');
  Check(Pos('Factor.0.3', string(pr)) = 0, 'an undeclared economy slot is never read');
  n := EcApplyPirate(t, @Rd, pr);
  Check((n = 0) and (Pos('PirateEconomy.Factor.4', string(pr)) > 0), 'a refused pirate key is reported');
  Check(EcLooksVanilla(t), 'the refused values leave the engine numbers');

  { tags }
  Check(EcTagValid('Research', []), 'a plain tag');
  Check(not EcTagValid('X', []), 'too short');
  Check(not EcTagValid('Fallback', []), 'Fallback is taken');
  Check(not EcTagValid('Mixedish', []), 'contains Mixed (a parser searches by substring)');
  Check(not EcTagValid('MyIndustrial', []), 'contains Industrial');
  Check(not EcTagValid('Agriculture2', []), 'contains Agriculture');
  Check(not EcTagValid('bad tag', []), 'a blank');
  Check(not EcTagValid('Tech', ['Technoc']), 'contained in another tag');
  Check(not EcTagValid('Technoc', ['Tech']), 'contains another tag');
  Check(EcTagValid('Tech', ['Mine']), 'unrelated tags');

  { a new economy }
  SetLength(fakeLang, 0);
  Cfg('Economy.Type.3.Tag=Research');
  Cfg('Economy.Type.3.Base=2');
  Cfg('Economy.Type.4.Tag=Free');                     { Base absent: mixed }
  Cfg('Economy.Type.5.Tag=Mixedish');                 { refused }
  Cfg('Economy.Type.6.Base=0');                       { no Tag: not declared }
  Cfg('Economy.Factor.2.3=1.9');
  Cfg('Economy.Factor.0.4=1.4');
  Cfg('Economy.Invention.3=2.5');
  Cfg('Economy.Shop.4=-5');
  Cfg('Economy.Icon.3=2');
  Cfg('Economy.Events.4=0');
  EcVanilla(t);
  n := EcApplyTypes(t, @Rd, pr);
  Check(n = 2, 'Research and Free are declared (Mixedish is refused, 6 has no tag)');
  Check(t.Active[3] and t.Active[4] and (not t.Active[5]) and (not t.Active[6]) and (not t.Active[7]), 'the active slots');
  Check((t.Tag[3] = 'Research') and (t.Base[3] = 2) and (t.Base[4] = 1), 'tags and bases');
  Check((Pos('Mixedish', string(pr)) > 0) and (Pos('Type.6', string(pr)) > 0), 'the refusals are reported');
  Check(Near(t.Factor[2, 3], t.Factor[2, 2]) and Near(t.Invention[3], 1.4) and (t.Shop[3] = 2) and (t.Icon[3] = 2) and (t.Events[3] = 2),
    'slot 3 starts as the industrial economy');
  Check(Near(t.Factor[0, 4], 1.0) and Near(t.Invention[4], 1.0) and (t.Shop[4] = 0) and (t.Icon[4] = 1) and (t.Events[4] = 1), 'slot 4 starts as the mixed economy');
  n := EcApplyFactors(t, @Rd, pr);
  Check(Near(t.Factor[2, 3], 1.9) and Near(t.Factor[0, 4], 1.4) and Near(t.Invention[3], 2.5) and (t.Shop[4] = -5) and (t.Icon[3] = 2) and (t.Events[4] = 0),
    'keys of the declared slots replace the Base numbers');
  Check(Near(t.Factor[2, 5], 1.0) and Near(t.Factor[2, 2], 1.15), 'an undeclared slot and the engine slots are not touched');
  SetLength(fakeLang, 0);
  Cfg('Economy.Type.3.Tag=Tech');
  Cfg('Economy.Type.4.Tag=Technoc');
  EcVanilla(t);
  n := EcApplyTypes(t, @Rd, pr);
  Check((n = 0) and (not t.Active[3]) and (not t.Active[4]), 'two tags that contain each other are both refused');

  { the rolls, in percents (101 values 0..100) }
  SetLength(fakeLang, 0);
  Cfg('Economy.Type.3.Tag=Research');
  Cfg('Economy.Roll.0.Agriculture=20');   Cfg('Economy.Roll.0.Mixed=30');      Cfg('Economy.Roll.0.Industrial=10');  Cfg('Economy.Roll.0.Research=40');
  Cfg('Economy.Roll.1.Agriculture=50');   Cfg('Economy.Roll.1.Mixed=40');                                             { 90: refused }
  Cfg('Economy.Roll.2.Agriculture=x');    Cfg('Economy.Roll.2.Mixed=100');                                            { not a number }
  Cfg('Economy.Roll.3.Agriculture=30');   Cfg('Economy.Roll.3.Mixed=30');      Cfg('Economy.Roll.3.Industrial=30');  Cfg('Economy.Roll.3.Fallback=10');
  Cfg('Economy.Roll.4.Industrial=100');
  EcVanilla(t);
  EcApplyTypes(t, @Rd, pr);
  n := EcApplyRoll(g, t, @Rd, pr);
  EcMulDefault(mul);
  Check(n = 3, 'three sound blocks (races 0, 3 and 4)');
  Check((Pos('Roll.1', string(pr)) > 0) and (Pos('Roll.2', string(pr)) > 0), 'the bad blocks are reported');
  for i := -1 to 7 do sh[i] := 0;
  for roll := 0 to 100 do begin who := EcPick(g, 0, roll, mul); Inc(sh[who]); end;
  Check((sh[3] = 40) and (sh[2] = 11) and (sh[1] = 30) and (sh[0] = 20) and (sh[-1] = 0), 'race 0: 40 / 11 / 30 / 20 rolls of 101 (the shares 40 / 10 / 30 / 20 cut by the cumulative rounding), nobody falls through');
  for i := -1 to 7 do sh[i] := 0;
  for roll := 0 to 100 do begin who := EcPick(g, 3, roll, mul); Inc(sh[who]); end;
  Check((sh[-1] >= 9) and (sh[-1] <= 11) and (sh[0] + sh[1] + sh[2] >= 90), 'race 3: 10 % Fallback = the engine decides');
  Check(EcPick(g, 4, 0, mul) = 2, 'race 4: one economy takes every roll');
  Check((EcPick(g, 1, 50, mul) = -1) and (EcPick(g, 2, 50, mul) = -1), 'a refused block leaves the engine economy');
  Check(EcPick(g, 9, 50, mul) = -1, 'a race out of range');

  { the setting of the player: percent of the Lang share, the rest is brought to 100 together }
  mul[3] := 0;
  for i := -1 to 7 do sh[i] := 0;
  for roll := 0 to 100 do begin who := EcPick(g, 0, roll, mul); Inc(sh[who]); end;
  Check((sh[3] = 0) and (sh[2] = 17) and (sh[1] = 50) and (sh[0] = 34) and (sh[-1] = 0), 'race 0 with Research at 0 %: 34 / 50 / 17 rolls, nobody falls through');
  EcMulDefault(mul);
  mul[0] := 0; mul[1] := 0; mul[2] := 0; mul[3] := 0;
  Check(EcPick(g, 0, 50, mul) = -1, 'every share at 0 %: nobody (the engine decides)');
  EcMulDefault(mul);
  mul[3] := 200;                                      { Research twice as often: 80 of 140 }
  for i := -1 to 7 do sh[i] := 0;
  for roll := 0 to 100 do begin who := EcPick(g, 0, roll, mul); Inc(sh[who]); end;
  Check((sh[3] >= 57) and (sh[3] <= 58) and (sh[-1] = 0), 'race 0 with Research at 200 %: about 57 % of the rolls');
  EcMulDefault(mul);
  mul[2] := 500;
  Check(EcPick(g, 4, 0, mul) = 2, 'race 4: the setting changes nothing when one economy has everything');
  EcMulDefault(mul);

  { the new-game sliders: 0..10, a step of 20 %, 5 = 100 % }
  Check((EcSliderToPct(5) = 100) and (EcSliderToPct(0) = 0) and (EcSliderToPct(10) = 200), 'slider 5 = 100 %, the ends 0 and 200 %');
  Check((EcSliderToPct(-3) = 0) and (EcSliderToPct(99) = 200), 'the slider is clamped');
  Check((EcPctToSlider(100) = 5) and (EcPctToSlider(0) = 0) and (EcPctToSlider(200) = 10), 'percent back to the slider');
  Check((EcPctToSlider(125) = 6) and (EcPctToSlider(109) = 5) and (EcPctToSlider(500) = 10) and (EcPctToSlider(-4) = 0), 'a percent between two steps goes to the nearest, out of range is clamped');

  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
