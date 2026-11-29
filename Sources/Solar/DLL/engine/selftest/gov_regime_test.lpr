program gov_regime_test;
{ Host test of the pure political-regime rules (gov_regime_logic): parsing, tag validation, the table build from a Lang block.
  Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, gov_regime_logic;

var
  fails: LongInt = 0;
  fakeLang: array of string;   { 'path=value' lines the fake Lang holds }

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

{ the vanilla values of anarchy and democracy (aConst.pas), enough to see that nothing moved }
procedure Vanilla(var t: TGrTable);
var i, j: LongInt;
begin
  FillChar(t, SizeOf(t), 0);
  for i := 0 to GR_SLOTS - 1 do
  begin
    t[i].Tag := '';
    for j := 0 to GR_GOODS - 1 do begin t[i].Goods[j].Price := 1.0; t[i].Goods[j].Stock := 1.0; end;
    for j := 0 to GR_QUESTS - 1 do t[i].Quest[j] := 0.5;
  end;
  t[0].Delta[0] := -30; t[0].Delta[1] := 30; t[0].Delta[2] := 0;
  t[4].Delta[0] := 15;  t[4].Delta[1] := -30; t[4].Delta[2] := 0;
  t[4].Quest[0] := 0.2; t[4].Quest[3] := 0.7;
  t[4].Goods[6].Stock := 0.5; t[4].Goods[7].Price := 1.1;
end;

var
  t: TGrTable;
  pr: WideString;
  n: LongInt;
  L: TGrLegal;
  ed: TGrFlags;
  ev: TGrEvents;
  yd: TGrYards;
  arms, armsEd: TGrFlags;
  gen: TGrGen;
  edited: Boolean;
  vthr: array[0..4] of Byte;
  sh: array[0..7] of LongInt;
  roll, who, bad: LongInt;
  vmal, vpel, vhum, vfei, vgaa: array[0..4] of Byte;
  none: TGrGen;

begin
  { numbers }
  Check(GrParseInt('42', 0) = 42, 'int 42');
  Check(GrParseInt('-30', 0) = -30, 'int -30');
  Check(GrParseInt('  7', 0) = 7, 'int with a leading blank');
  Check(GrParseInt('x', 9) = 9, 'not a number -> default');
  Check(GrParseInt('', 9) = 9, 'empty -> default');
  Check(Abs(GrParseFloat('0.25', 0) - 0.25) < 1e-9, 'float 0.25');
  Check(Abs(GrParseFloat('1,5', 0) - 1.5) < 1e-9, 'float with a comma');
  Check(Abs(GrParseFloat('-0.5', 0) + 0.5) < 1e-9, 'float -0.5');
  Check(Abs(GrParseFloat('3', 0) - 3) < 1e-9, 'float 3');
  Check(GrParseFloat('abc', 4.5) = 4.5, 'float default');

  { keys }
  Check(GrKey(5, 'Tag') = 'GovRegime.Regime.5.Tag', 'key of a slot');
  Check(GrKey(0, '') = 'GovRegime.Regime.0', 'key of a block');

  { tags }
  Check(GrTagValid('Technocracy', []), 'a plain tag');
  Check(not GrTagValid('T', []), 'too short');
  Check(not GrTagValid('Peoples Rule', []), 'a blank in a tag');
  Check(not GrTagValid('PeoplesRepublic', []), 'contains Republic');
  Check(not GrTagValid('MonarchyPlus', []), 'contains Monarchy');
  Check(not GrTagValid('Techno', ['Technocracy']), 'contained in another tag');
  Check(not GrTagValid('Technocracy', ['Techno']), 'contains another tag');
  Check(GrTagValid('Theocracy', ['Technocracy']), 'two unrelated tags');

  { no config: nothing moves, the new slots are inactive and answer like anarchy }
  SetLength(fakeLang, 0);
  Vanilla(t);
  n := GrApply(t, @Rd, pr);
  Check(n = 0, 'empty config applies nothing');
  Check(pr = '', 'empty config has no problems');
  Check(t[0].Delta[0] = -30, 'anarchy delta kept');
  Check(Abs(t[4].Quest[3] - 0.7) < 1e-6, 'democracy quest kept');
  Check(not t[5].Active and not t[6].Active and not t[7].Active, 'new slots inactive');
  Check(t[5].Delta[0] = -30, 'inactive slot answers like anarchy');
  Check(t[5].Tag = '', 'inactive slot has no tag');
  Check(t[0].Active and t[4].Active, 'vanilla slots active');

  { edit a vanilla regime }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.4.Delta.0=20');
  Cfg('GovRegime.Regime.4.Quest.3=0.9');
  Cfg('GovRegime.Regime.4.Price.7=1.25');
  Cfg('GovRegime.Regime.4.Stock.6=0,25');
  Vanilla(t);
  n := GrApply(t, @Rd, pr);
  Check(n = 4, 'four keys applied');
  Check(t[4].Delta[0] = 20, 'democracy delta edited');
  Check(t[4].Delta[1] = -30, 'democracy other delta kept');
  Check(Abs(t[4].Quest[3] - 0.9) < 1e-6, 'democracy quest edited');
  Check(Abs(t[4].Goods[7].Price - 1.25) < 1e-9, 'democracy price edited');
  Check(Abs(t[4].Goods[6].Stock - 0.25) < 1e-9, 'democracy stock edited (comma)');
  Check(t[0].Delta[0] = -30, 'anarchy untouched');

  { clamps }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.1.Delta.0=999');
  Cfg('GovRegime.Regime.1.Delta.1=-999');
  Cfg('GovRegime.Regime.1.Quest.0=7');
  Cfg('GovRegime.Regime.1.Price.0=0');
  Cfg('GovRegime.Regime.1.Stock.0=-3');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  Check(t[1].Delta[0] = 100, 'delta clamped to 100');
  Check(t[1].Delta[1] = -100, 'delta clamped to -100');
  Check(t[1].Quest[0] = 1, 'quest clamped to 1');
  Check(Abs(t[1].Goods[0].Price - 0.05) < 1e-9, 'price clamped to 0.05');
  Check(t[1].Goods[0].Stock = 0, 'stock clamped to 0');

  { a new regime: starts from Base (with the edits of the vanilla one), then its own edits }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.4.Delta.0=20');
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Base=4');
  Cfg('GovRegime.Regime.5.Quest.0=0.05');
  Cfg('GovRegime.Regime.6.Tag=Theocracy');
  Vanilla(t);
  n := GrApply(t, @Rd, pr);
  Check(pr = '', 'valid declarations have no problems');
  Check(t[5].Active and t[6].Active and not t[7].Active, 'slots 5 and 6 declared');
  Check(t[5].Tag = 'Technocracy', 'tag 5');
  Check(t[5].Delta[0] = 20, 'slot 5 inherits the edited democracy');
  Check(t[5].Delta[1] = -30, 'slot 5 inherits democracy delta 1');
  Check(Abs(t[5].Quest[0] - 0.05) < 1e-6, 'slot 5 own quest edit');
  Check(Abs(t[5].Quest[3] - 0.7) < 1e-6, 'slot 5 inherits democracy quest 3');
  Check(t[6].Delta[0] = -30, 'slot 6 base defaults to anarchy');
  Check(t[7].Delta[0] = -30, 'undeclared slot 7 answers like anarchy');

  { refused tags }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.5.Tag=PeoplesRepublic');
  Cfg('GovRegime.Regime.6.Tag=Techno');
  Cfg('GovRegime.Regime.7.Tag=Technocracy');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  Check(pr <> '', 'problems reported');
  Check(not t[5].Active, 'a tag with Republic inside is refused');
  Check(not t[6].Active and not t[7].Active, 'two tags that contain one another are both refused');

  { legality }
  FillChar(L, SizeOf(L), 1);                       { everything legal ... }
  L[4, 3, 2] := False;                             { ... but goods 3, race 2 under democracy }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.1.Legal.5.0=0');
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Base=4');
  Cfg('GovRegime.Regime.5.Legal.7.4=0');
  Cfg('GovRegime.Regime.6.Tag=Theocracy');
  Cfg('GovRegime.Regime.6.Legal.0.0=0');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyLegal(L, t, @Rd, ed);
  Check(n = 3, 'three legality keys applied');
  Check(not L[1, 5, 0], 'dictatorship goods 5 race 0 now illegal');
  Check(L[1, 5, 1], 'dictatorship goods 5 race 1 untouched');
  Check(ed[1] and not ed[0] and not ed[4], 'only the edited vanilla slot is flagged');
  Check(ed[5] and ed[6] and ed[7], 'slots 5..7 are always answered here');
  Check(not L[5, 3, 2], 'slot 5 inherits the democracy verdict');
  Check(not L[5, 7, 4], 'slot 5 own override');
  Check(L[4, 7, 4], 'democracy not touched by the override of slot 5');
  Check(not L[6, 0, 0] and L[6, 3, 2], 'slot 6 (base anarchy) own override, the rest legal');
  Check(L[7, 0, 0], 'undeclared slot 7 answers like anarchy');

  { goods lists }
  Check(GrParseGoodsList('0,1,6') = $43, 'goods list 0,1,6');
  Check(GrParseGoodsList('') = 0, 'empty goods list');
  Check(GrParseGoodsList(' 2 ; 6') = $44, 'goods list with blanks and ;');
  Check(GrParseGoodsList('9,3') = $08, 'goods 9 is out of range, 3 stays');

  { revolution events }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.3.Revolution.Scarcity=1');
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Base=2');
  Cfg('GovRegime.Regime.6.Tag=Theocracy');
  Cfg('GovRegime.Regime.6.Base=4');
  Cfg('GovRegime.Regime.6.Revolution.Surplus=5');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyEvents(ev, t, @Rd);
  Check(n = 2, 'two event keys applied');
  Check((ev[0].Scarcity = $47) and (ev[0].Surplus = 0) and not ev[0].Edited, 'anarchy events as in the engine');
  Check(ev[1].Scarcity = $43, 'dictatorship events as in the engine');
  Check(ev[2].Below and not ev[2].Edited, 'monarchy events are the below-average surplus');
  Check((ev[3].Scarcity = $02) and (ev[3].Surplus = $44) and ev[3].Edited, 'republic scarcity edited, surplus kept');
  Check((ev[4].Scarcity = $18) and (ev[4].Surplus = $44), 'democracy events as in the engine');
  Check(ev[5].Below and ev[5].Edited, 'slot 5 (base monarchy) answers like the monarchy');
  Check((ev[6].Scarcity = $18) and (ev[6].Surplus = $20) and ev[6].Edited, 'slot 6 (base democracy) with its own surplus');
  Check(ev[7].Edited and (ev[7].Scarcity = $47), 'undeclared slot 7 answers like anarchy');

  { roll thresholds }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Gen.0=97');
  Cfg('GovRegime.Regime.1.Gen.0=20');
  Cfg('GovRegime.Regime.6.Tag=Theocracy');
  Cfg('GovRegime.Regime.6.Gen.1=300');
  Cfg('GovRegime.Regime.4.Gen.3=-4');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyGen(gen, t, @Rd, edited);
  Check((n = 4) and edited, 'four generation keys');
  { the engine thresholds of one race: anarchy 10, dictatorship 30, monarchy 50, republic 90, democracy 95 }
  vthr[0] := 10; vthr[1] := 30; vthr[2] := 50; vthr[3] := 90; vthr[4] := 95;
  Check(GrPickRegime(gen, 0, 99, vthr) = 5, 'race 0 roll 99 -> the new regime (97)');
  Check(GrPickRegime(gen, 0, 96, vthr) = 4, 'race 0 roll 96 -> democracy');
  Check(GrPickRegime(gen, 0, 91, vthr) = 3, 'race 0 roll 91 -> republic');
  Check(GrPickRegime(gen, 0, 25, vthr) = 1, 'race 0 roll 25 -> dictatorship by the Lang threshold 20 (the engine said anarchy)');
  Check(GrPickRegime(gen, 0, 5, vthr) = -1, 'race 0 roll 5 -> nobody wins');
  Check(GrPickRegime(gen, 1, 99, vthr) = 4, 'race 1: the threshold 300 of slot 6 is never reached');
  Check(GrPickRegime(gen, 3, 0, vthr) = 4, 'race 3: threshold -4 clamps to 0, democracy wins every roll');
  Check(GrPickRegime(gen, 99, 99, vthr) = 5, 'a race id out of range reads race 0');
  SetLength(fakeLang, 0);
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyGen(gen, t, @Rd, edited);
  Check((n = 0) and not edited, 'no generation keys');
  Check(GrPickRegime(gen, 2, 95, vthr) = 4, 'unedited: the engine thresholds decide');
  Check(GrPickRegime(gen, 2, 9, vthr) = -1, 'unedited: below every threshold nobody wins (the engine falls back to its random regime)');

  { shipyard }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.0.Shipyard.Deny=2');
  Cfg('GovRegime.Regime.3.Shipyard.Chance.2=10');
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Base=1');
  Cfg('GovRegime.Regime.5.Shipyard.Chance.0=50');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyYard(yd, t, @Rd);
  Check(n = 3, 'three shipyard keys');
  Check((yd[0].Deny = $04) and yd[0].Edited, 'anarchy: Lang replaced the refused hulls');
  Check((yd[1].Deny = $30) and not yd[1].Edited, 'dictatorship as in the engine');
  Check((yd[3].Chance[2] = 10) and yd[3].Edited, 'republic chance edited');
  Check((yd[4].Chance[2] = 100) and not yd[4].Edited, 'democracy as in the engine');
  Check((yd[5].Deny = $30) and (yd[5].Chance[0] = 50) and yd[5].Edited, 'slot 5 = dictatorship + its own chance');
  Check(yd[7].Edited and (yd[7].Deny = $04), 'undeclared slot 7 answers like the (edited) anarchy');

  { arms shortage }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.4.Event.ArmsShortage=0');
  Cfg('GovRegime.Regime.2.Event.ArmsShortage=1');
  Cfg('GovRegime.Regime.5.Tag=Technocracy');
  Cfg('GovRegime.Regime.5.Base=4');
  Cfg('GovRegime.Regime.6.Tag=Theocracy');
  Cfg('GovRegime.Regime.6.Event.ArmsShortage=1');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  n := GrApplyArms(arms, armsEd, t, @Rd);
  Check(n = 3, 'three event keys');
  Check(not arms[4] and armsEd[4], 'democracy left the event');
  Check(arms[2] and armsEd[2], 'monarchy joined');
  Check(not arms[0] and not armsEd[0], 'anarchy as in the engine');
  Check(not arms[5] and armsEd[5], 'slot 5 (base democracy, edited) is out too');
  Check(arms[6] and armsEd[6], 'slot 6 declared in');
  SetLength(fakeLang, 0);
  Vanilla(t);
  GrApply(t, @Rd, pr);
  GrApplyArms(arms, armsEd, t, @Rd);
  Check(arms[4] and not armsEd[4], 'unedited: democracy takes part, the engine decides');

  { sixteen regimes: two-digit keys }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.8.Tag=Cyberocracy');
  Cfg('GovRegime.Regime.8.Base=1');
  Cfg('GovRegime.Regime.15.Tag=Hivemind');
  Cfg('GovRegime.Regime.15.Base=4');
  Cfg('GovRegime.Regime.15.Delta.0=-7');
  Cfg('GovRegime.Regime.15.Gen.2=90');
  Cfg('GovRegime.Regime.11.Tag=Cyber');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  Check(t[15].Active, 'slot 15 declared');
  Check(not t[11].Active and not t[8].Active, 'slots 8 and 11: "Cyber" is contained in "Cyberocracy": both refused');
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.8.Tag=Cyberocracy');
  Cfg('GovRegime.Regime.15.Tag=Hivemind');
  Cfg('GovRegime.Regime.15.Base=4');
  Cfg('GovRegime.Regime.15.Delta.0=-7');
  Cfg('GovRegime.Regime.15.Gen.2=90');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  Check(t[8].Active and t[15].Active and (t[15].Delta[0] = -7) and (t[15].Base = 4), 'slot 15 declared with its own delta');
  Check(t[15].Delta[1] = t[4].Delta[1], 'slot 15 starts from democracy');
  GrApplyGen(gen, t, @Rd, edited);
  Check(GrPickRegime(gen, 2, 95, vthr) = 15, 'roll 95 on race 2 gives regime 15');
  Check(GrKey(15, 'Tag') = 'GovRegime.Regime.15.Tag', 'two-digit key');

  { percents per race (Roll): the engine rolls 0..100, 101 values; the cumulative share from the top is rounded to whole rolls }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.5.Tag=Socialism');
  Cfg('GovRegime.Regime.6.Tag=Technocracy');
  Cfg('GovRegime.Roll.0.Anarchy=10');   Cfg('GovRegime.Roll.0.Dictatorship=28'); Cfg('GovRegime.Roll.0.Monarchy=34');
  Cfg('GovRegime.Roll.0.Republic=5');   Cfg('GovRegime.Roll.0.Democracy=4');     Cfg('GovRegime.Roll.0.Socialism=16');
  Cfg('GovRegime.Roll.0.Technocracy=3');
  Cfg('GovRegime.Roll.1.Anarchy=50');   Cfg('GovRegime.Roll.1.Socialism=40');                        { 90: refused }
  Cfg('GovRegime.Roll.2.Anarchy=60');   Cfg('GovRegime.Roll.2.Socialism=x40');                       { not a number: refused }
  Cfg('GovRegime.Roll.3.Anarchy=101');  Cfg('GovRegime.Roll.3.Socialism=-1');                        { out of range: refused }
  Cfg('GovRegime.Roll.4.Democracy=100');                                                             { one regime takes everything }
  Vanilla(t);
  GrApply(t, @Rd, pr);
  FillChar(gen, SizeOf(gen), 0);
  n := GrApplyRoll(gen, t, @Rd, edited, pr);
  Check((n = 2) and edited, 'two sound Roll blocks (races 0 and 4)');
  Check(Pos('Roll.1', string(pr)) > 0, 'a block that sums to 90 is reported');
  Check(Pos('Roll.2', string(pr)) > 0, 'a value that is not a number is reported');
  Check(Pos('Roll.3', string(pr)) > 0, 'values out of range are reported');
  { race 0 (no Fallback: the lowest regime takes the rest), cumulative 3, 19, 23, 28, 62, 90, 100 -> 3, 19, 23, 28, 63, 91, 101 rolls }
  Check(GrPickRegime(gen, 0, 100, vthr) = 6, 'Roll race 0: roll 100 -> technocracy');
  Check(GrPickRegime(gen, 0, 98, vthr) = 6, 'Roll race 0: roll 98 -> technocracy (3 rolls)');
  Check(GrPickRegime(gen, 0, 97, vthr) = 5, 'Roll race 0: roll 97 -> socialism');
  Check(GrPickRegime(gen, 0, 82, vthr) = 5, 'Roll race 0: roll 82 -> socialism (16 rolls)');
  Check(GrPickRegime(gen, 0, 81, vthr) = 4, 'Roll race 0: roll 81 -> democracy');
  Check(GrPickRegime(gen, 0, 73, vthr) = 3, 'Roll race 0: roll 73 -> republic');
  Check(GrPickRegime(gen, 0, 72, vthr) = 2, 'Roll race 0: roll 72 -> monarchy');
  Check(GrPickRegime(gen, 0, 37, vthr) = 1, 'Roll race 0: roll 37 -> dictatorship');
  Check(GrPickRegime(gen, 0, 10, vthr) = 1, 'Roll race 0: roll 10 -> dictatorship');
  Check(GrPickRegime(gen, 0, 9, vthr) = 0, 'Roll race 0: roll 9 -> anarchy');
  Check(GrPickRegime(gen, 0, 0, vthr) = 0, 'Roll race 0: roll 0 -> anarchy, nobody falls through');
  begin
    for who := 0 to 7 do sh[who] := 0;
    for roll := 0 to 100 do
    begin
      who := GrPickRegime(gen, 0, roll, vthr);
      if (who >= 0) and (who <= 6) then Inc(sh[who]) else Inc(sh[7]);
    end;
    Check((sh[0] = 10) and (sh[1] = 28) and (sh[2] = 35) and (sh[3] = 5) and (sh[4] = 4) and (sh[5] = 16) and (sh[6] = 3) and (sh[7] = 0),
      'Roll race 0: over the 101 rolls every regime gets its share (+-1 roll) and nobody falls through');
  end;
  Check(GrPickRegime(gen, 4, 0, vthr) = 4, 'Roll race 4: one regime with 100 % takes every roll');
  Check(GrPickRegime(gen, 1, 99, vthr) = 4, 'a refused block leaves the engine thresholds (race 1 here: democracy)');

  { the VANILLA table with Fallback gives back the engine's own thresholds exactly (the table SolUtilities carries) }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Roll.0.Anarchy=19.80');  Cfg('GovRegime.Roll.0.Dictatorship=19.80'); Cfg('GovRegime.Roll.0.Monarchy=39.60');
  Cfg('GovRegime.Roll.0.Republic=4.95');  Cfg('GovRegime.Roll.0.Democracy=5.94');     Cfg('GovRegime.Roll.0.Fallback=9.90');
  Cfg('GovRegime.Roll.1.Anarchy=19.80');  Cfg('GovRegime.Roll.1.Dictatorship=29.70'); Cfg('GovRegime.Roll.1.Monarchy=14.85');
  Cfg('GovRegime.Roll.1.Republic=4.95');  Cfg('GovRegime.Roll.1.Democracy=10.89');    Cfg('GovRegime.Roll.1.Fallback=19.80');
  Cfg('GovRegime.Roll.2.Anarchy=19,80');  Cfg('GovRegime.Roll.2.Dictatorship=9.90');  Cfg('GovRegime.Roll.2.Monarchy=19.80');
  Cfg('GovRegime.Roll.2.Republic=19.80'); Cfg('GovRegime.Roll.2.Democracy=20.79');    Cfg('GovRegime.Roll.2.Fallback=9.90');
  Cfg('GovRegime.Roll.3.Anarchy=4.95');   Cfg('GovRegime.Roll.3.Dictatorship=4.95');  Cfg('GovRegime.Roll.3.Monarchy=14.85');
  Cfg('GovRegime.Roll.3.Republic=39.60'); Cfg('GovRegime.Roll.3.Democracy=30.69');    Cfg('GovRegime.Roll.3.Fallback=4.95');
  Cfg('GovRegime.Roll.4.Anarchy=2.97');   Cfg('GovRegime.Roll.4.Dictatorship=1.98');  Cfg('GovRegime.Roll.4.Monarchy=19.80');
  Cfg('GovRegime.Roll.4.Republic=29.70'); Cfg('GovRegime.Roll.4.Democracy=40.59');    Cfg('GovRegime.Roll.4.Fallback=4.95');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  FillChar(gen, SizeOf(gen), 0);
  n := GrApplyRoll(gen, t, @Rd, edited, pr);
  Check((n = 5) and (pr = ''), 'the vanilla table: five sound blocks, no problem');
  vmal[0] := 10; vmal[1] := 30; vmal[2] := 50; vmal[3] := 90; vmal[4] := 95;
  vpel[0] := 20; vpel[1] := 40; vpel[2] := 70; vpel[3] := 85; vpel[4] := 90;
  vhum[0] := 10; vhum[1] := 30; vhum[2] := 40; vhum[3] := 60; vhum[4] := 80;
  vfei[0] := 5;  vfei[1] := 10; vfei[2] := 15; vfei[3] := 30; vfei[4] := 70;
  vgaa[0] := 5;  vgaa[1] := 8;  vgaa[2] := 10; vgaa[3] := 30; vgaa[4] := 60;
  FillChar(none, SizeOf(none), 0);
  bad := 0;
  for roll := 0 to 100 do
  begin
    if GrPickRegime(gen, 0, roll, vmal) <> GrPickRegime(none, 0, roll, vmal) then Inc(bad);
    if GrPickRegime(gen, 1, roll, vpel) <> GrPickRegime(none, 1, roll, vpel) then Inc(bad);
    if GrPickRegime(gen, 2, roll, vhum) <> GrPickRegime(none, 2, roll, vhum) then Inc(bad);
    if GrPickRegime(gen, 3, roll, vfei) <> GrPickRegime(none, 3, roll, vfei) then Inc(bad);
    if GrPickRegime(gen, 4, roll, vgaa) <> GrPickRegime(none, 4, roll, vgaa) then Inc(bad);
  end;
  Check(bad = 0, 'the vanilla table decides every roll of every race exactly like the engine thresholds (including the Fallback rolls)');

  { thresholds written by hand (Gen) for a race win over its Roll block }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Regime.5.Tag=Socialism');
  Cfg('GovRegime.Regime.5.Gen.0=50');
  Cfg('GovRegime.Roll.0.Anarchy=100');
  Cfg('GovRegime.Roll.1.Anarchy=100');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  GrApplyGen(gen, t, @Rd, edited);
  n := GrApplyRoll(gen, t, @Rd, edited, pr);
  Check(n = 1, 'Gen is set for race 0: only the Roll block of race 1 is taken');
  Check(GrPickRegime(gen, 0, 99, vthr) = 5, 'race 0 keeps its Gen threshold (50)');
  Check(GrPickRegime(gen, 1, 99, vthr) = 0, 'race 1 follows its Roll block');

  { a share for a regime that is not declared is ignored: the sum then fails; trailing letters and the name Fallback }
  SetLength(fakeLang, 0);
  Cfg('GovRegime.Roll.0.Anarchy=90');   Cfg('GovRegime.Roll.0.Socialism=10');
  Cfg('GovRegime.Roll.1.Anarchy=100x');
  Vanilla(t);
  GrApply(t, @Rd, pr);
  FillChar(gen, SizeOf(gen), 0);
  n := GrApplyRoll(gen, t, @Rd, edited, pr);
  Check((n = 0) and not edited and (pr <> ''), 'a share for a regime that is not declared is ignored, the sum then fails');
  Check(Pos('Roll.1', string(pr)) > 0, 'a number with trailing letters is refused');
  Check(not GrTagValid('Fallback', []), 'a regime cannot be called Fallback');

  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
