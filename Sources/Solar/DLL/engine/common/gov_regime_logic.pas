unit gov_regime_logic;
(* ============================================================================
  gov_regime_logic -- PURE rules of the planet political regimes (no game, no Lang calls: a reader callback is passed in).

  The engine knows five regimes, 0..4 (anarchy, dictatorship, monarchy, republic, democracy). The byte TPlanet.Government is
  stored, saved, loaded and read by scripts as it is, so the values 5..15 are legal too: eleven NEW regimes fit (the masks of the
  dialog rules and of the scripts are one byte, `set of` 0..7: the entity keeps the rest aside). Everything a regime changes WITHOUT code lives in one table of
  16 entries (the layout of the engine's TGovermentInfo, 0xA0 bytes): revolution relation deltas, quest offer chances, price and
  stock factors of the 8 goods. This unit builds that table from the vanilla entries (given by the caller) and the Lang block

      GovRegime ^{
        Enable=1                       // 0 / absent = vanilla (the entity installs nothing that changes the game)
        Regime ^{
          <n> ^{                       // n = 0..4 EDITS a vanilla regime, n = 5..15 DECLARES a new one
            Tag=Technocracy            // 5..15 only, required: the InternalName (rules of the dialogs name the regime by it)
            Base=4                     // 5..15 only: the vanilla regime whose values the new one starts from (0..4, default 0)
            Delta ^{ 0=.. 1=.. 2=.. }  // RevolutionRelationDelta by career: 0 trader, 1 pirate, 2 warrior   (-100..100)
            Quest ^{ 0=.. .. 4=.. }    // chance to offer: 0 letter, 1 kill ship, 2 planet quest, 3 defend system, 4 defend ship (0..1)
            Price ^{ 0=.. .. 7=.. }    // price factor of goods 0..7   (0.05..20)
            Stock ^{ 0=.. .. 7=.. }    // stock factor of goods 0..7   (0..20)
          }
        }
      }

  Texts (the name Goverment.Type.<n>, the revolution news GalaxyNews.Planet.Revolution.<n>, the rulers' greetings GovGreetings) stay in their usual
  Lang places; this block holds parameters only.  An absent key keeps the value below it (vanilla for 0..4, the Base entry for 5..7). Nothing here touches memory.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  GR_SLOTS    = 16;    { regimes: 0..4 vanilla, 5..15 new (the engine's byte masks hold 0..7, the rest is kept by the entity) }
  GR_VANILLA  = 5;     { the engine's own regimes: slots 0..4 }
  GR_GOODS    = 8;
  GR_QUESTS   = 5;
  GR_CAREERS  = 3;
  GR_RACES    = 5;     { native races of the legality table: Maloc, Peleng, Human, Fei, Gaal }
  GR_GENRACES = 16;    { race ids of the roll thresholds the engine keeps per race (a planet's RaceId byte) }
  GR_NEVER    = 255;   { a threshold no roll (0..100) reaches }
  GR_HULLS    = 6;     { hull types the shipyard draws: 0..5 }
  GR_ROOT     = 'GovRegime';

type
  TGrGoods = record
    Price, Stock: Double;
  end;

  TGrEntry = record
    Delta: array[0..GR_CAREERS - 1] of ShortInt;
    Quest: array[0..GR_QUESTS - 1] of Single;
    Goods: array[0..GR_GOODS - 1] of TGrGoods;
    Tag: WideString;        { '' = keep the engine's InternalName }
    Active: Boolean;        { slots 5..7: declared and valid; 0..4: always True }
    Base: ShortInt;         { the vanilla regime this one started from (0..4; a vanilla slot: itself) }
  end;

  TGrTable = array[0..GR_SLOTS - 1] of TGrEntry;

  { goods legality of every regime: [regime, goods, native race] -> True = legal }
  TGrLegal = array[0..GR_SLOTS - 1, 0..GR_GOODS - 1, 0..GR_RACES - 1] of Boolean;
  TGrFlags = array[0..GR_SLOTS - 1] of Boolean;

  { the regime rolls (generation of a planet, a revolution): per slot and race the lowest roll that gives the regime. Vanilla: five
    cumulative thresholds per race kept by the engine; the roll goes over the regimes from the highest to the lowest and the first
    whose threshold is <= the roll wins (nothing wins: the engine's own fallback). `Has` = a Lang value replaces the engine's one. }
  TGrGen = record
    Has: array[0..GR_SLOTS - 1, 0..GR_GENRACES - 1] of Boolean;
    Thr: array[0..GR_SLOTS - 1, 0..GR_GENRACES - 1] of Byte;
  end;

  { what a revolution does to the goods of the planet once the new regime (the candidate that won the roll) is set }
  TGrEvent = record
    Scarcity: Byte;       { goods 0..7 made scarce }
    Surplus: Byte;        { goods 0..7 made plentiful }
    Below: Boolean;       { the monarchy style: the surplus is goods 0 plus every goods whose average price is above the planet's price }
    Edited: Boolean;      { differs from the engine's switch (vanilla slot with an edit, every slot 5..7) }
  end;
  TGrEvents = array[0..GR_SLOTS - 1] of TGrEvent;

  { the shipyard of a planet refuses hull types (0..5) it draws at random: always (Deny) or, for an owner other than Peleng, with a chance in percent }
  TGrYard = record
    Deny: Byte;                                   { bit h = hull type h is refused }
    Chance: array[0..GR_HULLS - 1] of Byte;       { 0..100: refused with this chance when the planet's owner is not Peleng }
    Edited: Boolean;
  end;
  TGrYards = array[0..GR_SLOTS - 1] of TGrYard;

  { reads the Lang key `path`; False = absent }
  TGrReader = function(const path: WideString; out value: WideString): Boolean;

{ the vanilla names a regime tag must not contain: dialog rules match a regime by Pos(name, text) }
function GrVanillaName(slot: LongInt): WideString;

{ is `tag` usable: ASCII letters / digits / '_', 2..24 chars, containing no vanilla regime name and not
  contained in / containing another tag of `others` (the rules would match both) }
function GrTagValid(const tag: WideString; const others: array of WideString): Boolean;

function GrParseInt(const s: WideString; def: LongInt): LongInt;
function GrParseFloat(const s: WideString; def: Double): Double;

function IntToStrW(v: LongInt): WideString;

function GrKey(slot: LongInt; const tail: WideString): WideString;

{ `t`[0..4] hold the vanilla entries (Active = True); slots 5..7 are (re)built here from Base + the Lang block, 0..4 get the
  edits. Returns the number of keys that were applied; `problems` lists what was refused (one line each, '' = none). }
function GrApply(var t: TGrTable; rd: TGrReader; out problems: WideString): LongInt;

{ the goods legality: `L`[0..4] hold the vanilla table; slots 5..7 are filled from their Base (an undeclared slot: anarchy), then
  the keys   GovRegime.Regime.<n>.Legal.<goods 0..7>.<race 0..4> = 0 | 1   are applied. `edited`[n] = the verdict of the slot
  differs from the engine's code (the vanilla slots with an edit, every slot 5..7 -- the code cannot index them). Returns the keys applied. }
function GrApplyLegal(var L: TGrLegal; const t: TGrTable; rd: TGrReader; out edited: TGrFlags): LongInt;

{ the revolution goods events: `ev`[0..4] are set here to the engine's switch (aPlanet.pas TPlanet.ChangeGovernment), 5..7 to their Base; then the
  keys   GovRegime.Regime.<n>.Revolution.Scarcity / .Surplus = "0,1,6"   and   .SurplusBelow = 0|1   are applied. Returns the keys applied. }
function GrApplyEvents(var ev: TGrEvents; const t: TGrTable; rd: TGrReader): LongInt;

{ the roll thresholds: `g` = Lang values only (Has); keys   GovRegime.Regime.<n>.Gen.<race> = 0..100 }
function GrApplyGen(var g: TGrGen; const t: TGrTable; rd: TGrReader; out edited: Boolean): LongInt;

{ the same rolls given as PERCENTS: keys   GovRegime.Roll.<race 0..4>.<name> = 0..100 (a decimal point or comma is fine)   where <name> is a
  vanilla name (Anarchy .. Democracy), the Tag of a declared regime, or `Fallback` = the share of the rolls the ENGINE decides itself
  (generation: a random regime 0..4; a revolution: the roll is repeated) -- vanilla races have such a share. A name that is absent counts as 0.
  A race block is taken only when it is sound: every value is a number 0..100 and the values sum to 100 (99.9 .. 100.1). The engine rolls
  101 values (0..100), so a share is cut by rounding the cumulative share to whole rolls. Then ALL 16 thresholds of that race are
  computed (the highest slot gets the top band, the Fallback share stays at the bottom: no regime wins there) and replace the engine's
  ones. A block that fails is ignored as a whole (the engine's thresholds stay) and one line is added to `problems`.
  The thresholds written by hand (Gen) for a race are the more explicit word: when a race has any, its Roll block is not read.
  Returns the number of races taken. }
function GrApplyRoll(var g: TGrGen; const t: TGrTable; rd: TGrReader; out edited: Boolean; out problems: WideString): LongInt;

{ the regime a roll gives for `race`; vanilla[0..4] are the engine's thresholds of that race. -1 = no regime wins }
function GrPickRegime(const g: TGrGen; race, roll: LongInt; const vanilla: array of Byte): LongInt;

{ the shipyard rules: `y`[0..4] = the engine's (anarchy refuses hulls 1 and 5, dictatorship 4 and 5, republic hull 2 with 80 %, democracy hull 2 with 100 %,
  both for an owner other than Peleng); keys   GovRegime.Regime.<n>.Shipyard.Deny = "1,5"   and   .Shipyard.Chance.<hull> = 0..100 }
function GrApplyYard(var y: TGrYards; const t: TGrTable; rd: TGrReader): LongInt;

{ the economic event "arms shortage" (vanilla: only under democracy): which regimes take part; keys   GovRegime.Regime.<n>.Event.ArmsShortage = 0|1 }
function GrApplyArms(var a, edited: TGrFlags; const t: TGrTable; rd: TGrReader): LongInt;

{ "0,1,6" -> bit mask of goods 0..7 }
function GrParseGoodsList(const s: WideString): Byte;

implementation

uses lang_num;

const
  VANILLA_NAMES: array[0..GR_VANILLA - 1] of WideString =
    ('Anarchy', 'Dictatorship', 'Monarchy', 'Republic', 'Democracy');

function GrVanillaName(slot: LongInt): WideString;
begin
  if (slot >= 0) and (slot < GR_VANILLA) then Result := VANILLA_NAMES[slot] else Result := '';
end;

function Contains(const hay, needle: WideString): Boolean;
begin
  Result := (needle <> '') and (Pos(needle, hay) > 0);
end;

function GrTagValid(const tag: WideString; const others: array of WideString): Boolean;
var i: LongInt; c: WideChar;
begin
  Result := False;
  if (Length(tag) < 2) or (Length(tag) > 24) then Exit;
  if tag = 'Fallback' then Exit;                 { the name of the engine's own share in the Roll block }
  for i := 1 to Length(tag) do
  begin
    c := tag[i];
    if not (((c >= 'a') and (c <= 'z')) or ((c >= 'A') and (c <= 'Z')) or ((c >= '0') and (c <= '9')) or (c = '_')) then Exit;
  end;
  for i := 0 to GR_VANILLA - 1 do
    if Contains(tag, VANILLA_NAMES[i]) then Exit;
  for i := 0 to High(others) do
    if (others[i] <> '') and (Contains(tag, others[i]) or Contains(others[i], tag)) then Exit;
  Result := True;
end;

function GrParseInt(const s: WideString; def: LongInt): LongInt;
var i, n: LongInt; neg, any: Boolean; v: Int64;
begin
  Result := def;
  i := 1; n := Length(s);
  while (i <= n) and (s[i] <= ' ') do Inc(i);
  neg := False;
  if (i <= n) and ((s[i] = '-') or (s[i] = '+')) then begin neg := s[i] = '-'; Inc(i); end;
  v := 0; any := False;
  while (i <= n) and (s[i] >= '0') and (s[i] <= '9') do
  begin
    v := v * 10 + (Ord(s[i]) - Ord('0'));
    if v > 2000000000 then v := 2000000000;
    any := True; Inc(i);
  end;
  if not any then Exit;
  if neg then v := -v;
  Result := LongInt(v);
end;

{ "0.25", "-1,5", "3": the dot or the comma is the separator; no exponent }
function GrParseFloat(const s: WideString; def: Double): Double;
var i, n: LongInt; neg, any: Boolean; ip, frac, scale: Double;
begin
  Result := def;
  i := 1; n := Length(s);
  while (i <= n) and (s[i] <= ' ') do Inc(i);
  neg := False;
  if (i <= n) and ((s[i] = '-') or (s[i] = '+')) then begin neg := s[i] = '-'; Inc(i); end;
  ip := 0; any := False;
  while (i <= n) and (s[i] >= '0') and (s[i] <= '9') do
  begin ip := ip * 10 + (Ord(s[i]) - Ord('0')); any := True; Inc(i); end;
  frac := 0; scale := 1;
  if (i <= n) and ((s[i] = '.') or (s[i] = ',')) then
  begin
    Inc(i);
    while (i <= n) and (s[i] >= '0') and (s[i] <= '9') do
    begin scale := scale / 10; frac := frac + (Ord(s[i]) - Ord('0')) * scale; any := True; Inc(i); end;
  end;
  if not any then Exit;
  Result := ip + frac;
  if neg then Result := -Result;
end;

function IntToStrW(v: LongInt): WideString;
begin
  if v < 10 then Result := WideChar(Ord('0') + v) else Result := IntToStrW(v div 10) + WideChar(Ord('0') + (v mod 10));
end;

function GrKey(slot: LongInt; const tail: WideString): WideString;
begin
  Result := GR_ROOT + '.Regime.' + IntToStrW(slot);     { slot is 0..15 }
  if tail <> '' then Result := Result + '.' + tail;
end;

function Clamp(v, lo, hi: Double): Double;
begin
  if v < lo then v := lo;
  if v > hi then v := hi;
  Result := v;
end;

function GrApply(var t: TGrTable; rd: TGrReader; out problems: WideString): LongInt;
var
  slot, k, base: LongInt;
  s: WideString;
  tags: array of WideString;
  have: array[0..GR_SLOTS - 1] of Boolean;

  procedure Problem(const msg: WideString);
  begin
    if problems <> '' then problems := problems + #10;
    problems := problems + msg;
  end;

  function GetI(const tail: WideString; def: LongInt; lo, hi: LongInt): LongInt;
  var v: WideString;
  begin
    Result := def;
    if rd(GrKey(slot, tail), v) then
    begin
      Result := GrParseInt(v, def);
      if Result < lo then Result := lo;
      if Result > hi then Result := hi;
      Inc(k);
    end;
  end;

  function GetF(const tail: WideString; def, lo, hi: Double): Double;
  var v: WideString;
  begin
    Result := def;
    if rd(GrKey(slot, tail), v) then
    begin
      Result := Clamp(GrParseFloat(v, def), lo, hi);
      Inc(k);
    end;
  end;

  procedure Edit(slot_: LongInt);
  var j: LongInt;
  begin
    for j := 0 to GR_CAREERS - 1 do
      t[slot_].Delta[j] := ShortInt(GetI('Delta.' + WideChar(Ord('0') + j), t[slot_].Delta[j], -100, 100));
    for j := 0 to GR_QUESTS - 1 do
      t[slot_].Quest[j] := GetF('Quest.' + WideChar(Ord('0') + j), t[slot_].Quest[j], 0, 1);
    for j := 0 to GR_GOODS - 1 do
    begin
      t[slot_].Goods[j].Price := GetF('Price.' + WideChar(Ord('0') + j), t[slot_].Goods[j].Price, 0.05, 20);
      t[slot_].Goods[j].Stock := GetF('Stock.' + WideChar(Ord('0') + j), t[slot_].Goods[j].Stock, 0, 20);
    end;
  end;

begin
  problems := '';
  k := 0;
  SetLength(tags, 0);
  for slot := 0 to GR_VANILLA - 1 do begin t[slot].Active := True; t[slot].Base := slot; have[slot] := True; end;

  { the new regimes first: which tags are declared (a tag is checked against the tags of the other slots) }
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    t[slot].Active := False;
    have[slot] := rd(GrKey(slot, 'Tag'), s) and (s <> '');
    if have[slot] then
    begin
      t[slot].Tag := s;
      SetLength(tags, Length(tags) + 1);
      tags[High(tags)] := s;
    end;
  end;
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    if not have[slot] then Continue;
    s := t[slot].Tag;
    if not GrTagValid(s, []) then
    begin
      Problem('slot ' + IntToStrW(slot) + ': tag "' + s + '" is not valid (2..24 letters / digits / _, no vanilla regime name inside)');
      Continue;
    end;
    t[slot].Active := True;
  end;
  { pairs of declared tags that contain one another: both are refused }
  for slot := GR_VANILLA to GR_SLOTS - 1 do
    for base := slot + 1 to GR_SLOTS - 1 do
      if t[slot].Active and t[base].Active then
        if Contains(t[slot].Tag, t[base].Tag) or Contains(t[base].Tag, t[slot].Tag) then
        begin
          Problem('slots ' + IntToStrW(slot) + ' and ' + IntToStrW(base) + ': tags "' + t[slot].Tag + '" and "' +
            t[base].Tag + '" contain one another (the rules would match both)');
          t[slot].Active := False; t[base].Active := False;
        end;

  k := 0;
  { the vanilla regimes are edited FIRST: a new regime that starts from one inherits the edits }
  for slot := 0 to GR_VANILLA - 1 do Edit(slot);
  { new regimes start from their Base }
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    if not t[slot].Active then
    begin
      { an undeclared slot answers like anarchy, so a stray value 5..7 in a save never reads garbage }
      t[slot] := t[0];
      t[slot].Active := False;
      t[slot].Tag := '';
      t[slot].Base := 0;
      Continue;
    end;
    s := t[slot].Tag;
    base := GetI('Base', 0, 0, GR_VANILLA - 1);
    t[slot] := t[base];
    t[slot].Tag := s;
    t[slot].Active := True;
    t[slot].Base := base;
    Edit(slot);
  end;
  Result := k;
end;

function GrApplyYard(var y: TGrYards; const t: TGrTable; rd: TGrReader): LongInt;
var
  slot, k, b: LongInt;
  v: WideString;

  procedure Overrides;
  var h: LongInt;
  begin
    if rd(GrKey(slot, 'Shipyard.Deny'), v) then
    begin y[slot].Deny := GrParseGoodsList(v) and $3F; y[slot].Edited := True; Inc(k); end;
    for h := 0 to GR_HULLS - 1 do
      if rd(GrKey(slot, 'Shipyard.Chance.' + WideChar(Ord('0') + h)), v) then
      begin
        b := GrParseInt(v, 0);
        if b < 0 then b := 0;
        if b > 100 then b := 100;
        y[slot].Chance[h] := Byte(b);
        y[slot].Edited := True; Inc(k);
      end;
  end;

begin
  k := 0;
  FillChar(y, SizeOf(y), 0);
  y[0].Deny := $22;                         { hulls 1 and 5 }
  y[1].Deny := $30;                         { hulls 4 and 5 }
  y[3].Chance[2] := 80;
  y[4].Chance[2] := 100;
  for slot := 0 to GR_VANILLA - 1 do Overrides;
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    b := t[slot].Base;
    if (b < 0) or (b >= GR_VANILLA) or not t[slot].Active then b := 0;
    y[slot] := y[b];
    y[slot].Edited := True;                 { the engine's tests compare the regime with 0, 1, 3, 4: a regime 5..7 is answered here }
    if t[slot].Active then Overrides;
  end;
  Result := k;
end;

function GrApplyArms(var a, edited: TGrFlags; const t: TGrTable; rd: TGrReader): LongInt;
var slot, k, b: LongInt; v: WideString;
begin
  k := 0;
  for slot := 0 to GR_SLOTS - 1 do begin a[slot] := (slot = 4); edited[slot] := False; end;
  for slot := 0 to GR_VANILLA - 1 do
    if rd(GrKey(slot, 'Event.ArmsShortage'), v) then begin a[slot] := GrParseInt(v, 0) <> 0; edited[slot] := True; Inc(k); end;
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    b := t[slot].Base;
    if (b < 0) or (b >= GR_VANILLA) or not t[slot].Active then b := 0;
    a[slot] := a[b];
    edited[slot] := True;
    if t[slot].Active and rd(GrKey(slot, 'Event.ArmsShortage'), v) then begin a[slot] := GrParseInt(v, 0) <> 0; Inc(k); end;
  end;
  Result := k;
end;

function GrParseGoodsList(const s: WideString): Byte;
var i, v: LongInt; any: Boolean;
begin
  Result := 0; v := 0; any := False;
  for i := 1 to Length(s) + 1 do
    if (i <= Length(s)) and (s[i] >= '0') and (s[i] <= '9') then begin v := v * 10 + (Ord(s[i]) - Ord('0')); any := True; if v > 99 then v := 99; end
    else
    begin
      if any and (v <= 7) then Result := Result or (1 shl v);
      v := 0; any := False;
    end;
end;

function GrApplyEvents(var ev: TGrEvents; const t: TGrTable; rd: TGrReader): LongInt;
var
  slot, k, b: LongInt;
  v: WideString;

  procedure Overrides;
  begin
    if rd(GrKey(slot, 'Revolution.Scarcity'), v) then begin ev[slot].Scarcity := GrParseGoodsList(v); ev[slot].Edited := True; Inc(k); end;
    if rd(GrKey(slot, 'Revolution.Surplus'), v) then begin ev[slot].Surplus := GrParseGoodsList(v); ev[slot].Edited := True; Inc(k); end;
    if rd(GrKey(slot, 'Revolution.SurplusBelow'), v) then begin ev[slot].Below := GrParseInt(v, 0) <> 0; ev[slot].Edited := True; Inc(k); end;
  end;

begin
  k := 0;
  FillChar(ev, SizeOf(ev), 0);
  { the engine's switch: anarchy / dictatorship scarce, monarchy the cheap goods plentiful, republic and democracy scarce + plentiful }
  ev[0].Scarcity := $47;                                     { 0, 1, 2, 6 }
  ev[1].Scarcity := $43;                                     { 0, 1, 6 }
  ev[2].Below := True;
  ev[3].Scarcity := $10; ev[3].Surplus := $44;               { 4 ; 2, 6 }
  ev[4].Scarcity := $18; ev[4].Surplus := $44;               { 3, 4 ; 2, 6 }
  for slot := 0 to GR_VANILLA - 1 do Overrides;
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    b := t[slot].Base;
    if (b < 0) or (b >= GR_VANILLA) or not t[slot].Active then b := 0;
    ev[slot] := ev[b];
    ev[slot].Edited := True;               { the engine's switch cannot answer a regime 5..7 }
    if t[slot].Active then Overrides;
  end;
  Result := k;
end;

function GrApplyGen(var g: TGrGen; const t: TGrTable; rd: TGrReader; out edited: Boolean): LongInt;
var slot, race, k: LongInt; v: WideString;
begin
  k := 0; edited := False;
  FillChar(g, SizeOf(g), 0);
  for slot := 0 to GR_SLOTS - 1 do
  begin
    if (slot >= GR_VANILLA) and not t[slot].Active then Continue;
    for race := 0 to GR_GENRACES - 1 do
      if rd(GrKey(slot, 'Gen.' + IntToStrW(race)), v) then
      begin
        g.Has[slot, race] := True;
        g.Thr[slot, race] := Byte(GrParseInt(v, GR_NEVER) mod 256);
        if GrParseInt(v, GR_NEVER) > 100 then g.Thr[slot, race] := GR_NEVER;
        if GrParseInt(v, 0) < 0 then g.Thr[slot, race] := 0;
        edited := True;
        Inc(k);
      end;
  end;
  { a declared regime that gives no threshold anywhere never wins a roll: that is a legal (script-only) regime }
  Result := k;
end;

const
  ROLL_VALUES = 101;     { the engine rolls NextRandomIntRange(0, 100): BOTH ends are included, 101 values }

function GrApplyRoll(var g: TGrGen; const t: TGrTable; rd: TGrReader; out edited: Boolean; out problems: WideString): LongInt;
var
  race, s, last, cum: LongInt;
  found: LongInt;
  sum, acc, fb, v: Double;
  name, val, bad: WideString;
  share: array[0..GR_SLOTS - 1] of Double;
  genSet: Boolean;

  procedure Take(const nm: WideString; var dest: Double);
  begin
    if not rd(GR_ROOT + '.Roll.' + IntToStrW(race) + '.' + nm, val) then Exit;
    Inc(found);
    if (not LnPositive(val, v)) or (v > 100) then
    begin
      if bad = '' then bad := nm + '="' + val + '" is not a number 0..100';
      Exit;
    end;
    dest := v;
    sum := sum + v;
  end;

begin
  Result := 0; edited := False; problems := '';
  for race := 0 to GR_RACES - 1 do
  begin
    { thresholds written by hand (Gen) for the race are the more explicit word: Roll stays out of it }
    genSet := False;
    for s := 0 to GR_SLOTS - 1 do
      if g.Has[s, race] then genSet := True;
    if genSet then Continue;
    found := 0; sum := 0; bad := ''; fb := 0;
    for s := 0 to GR_SLOTS - 1 do
    begin
      share[s] := 0;
      if s < GR_VANILLA then name := VANILLA_NAMES[s]
      else if t[s].Active then name := t[s].Tag
      else Continue;
      Take(name, share[s]);
    end;
    Take('Fallback', fb);
    if found = 0 then Continue;                     { no Roll block for this race: the engine's thresholds decide }
    if bad = '' then
      if (sum < 99.9) or (sum > 100.1) then
        bad := 'the shares sum to ' + IntToStrW(Trunc(sum)) + '.' + IntToStrW(Trunc(Frac(sum) * 100)) + ', not 100';
    if bad <> '' then
    begin
      if problems <> '' then problems := problems + #10;
      problems := problems + 'Roll.' + IntToStrW(race) + ': ' + bad + ' -> the block is ignored';
      Continue;
    end;
    { the regime that is the last one with a share takes whatever is left when no Fallback is asked for }
    last := -1;
    for s := GR_SLOTS - 1 downto 0 do
      if share[s] > 0 then last := s;                { ends at the LOWEST slot with a share }
    { the highest slot takes the top band: the cumulative share (in 101 rolls, rounded) from the top gives each threshold }
    acc := 0;
    for s := GR_SLOTS - 1 downto 0 do
    begin
      g.Has[s, race] := True;
      if share[s] <= 0 then g.Thr[s, race] := GR_NEVER
      else
      begin
        acc := acc + share[s];
        cum := Trunc(acc * ROLL_VALUES / 100 + 0.5);
        if (cum > ROLL_VALUES) or ((s = last) and (fb <= 0)) then cum := ROLL_VALUES;
        g.Thr[s, race] := Byte(ROLL_VALUES - cum);
      end;
    end;
    edited := True;
    Inc(Result);
  end;
end;

function GrPickRegime(const g: TGrGen; race, roll: LongInt; const vanilla: array of Byte): LongInt;
var s, thr: LongInt;
begin
  Result := -1;
  if (race < 0) or (race >= GR_GENRACES) then race := 0;
  for s := GR_SLOTS - 1 downto 0 do
  begin
    if g.Has[s, race] then thr := g.Thr[s, race]
    else if (s < GR_VANILLA) and (s <= High(vanilla)) then thr := vanilla[s]
    else thr := GR_NEVER;
    if roll >= thr then begin Result := s; Exit; end;
  end;
end;

function GrApplyLegal(var L: TGrLegal; const t: TGrTable; rd: TGrReader; out edited: TGrFlags): LongInt;
var
  slot, k, b: LongInt;
  v: WideString;

  procedure Overrides;
  var gi, ri: LongInt;
  begin
    for gi := 0 to GR_GOODS - 1 do
      for ri := 0 to GR_RACES - 1 do
        if rd(GrKey(slot, 'Legal.' + WideChar(Ord('0') + gi) + '.' + WideChar(Ord('0') + ri)), v) then
        begin
          L[slot, gi, ri] := GrParseInt(v, 1) <> 0;
          edited[slot] := True;
          Inc(k);
        end;
  end;

begin
  k := 0;
  for slot := 0 to GR_SLOTS - 1 do edited[slot] := False;
  for slot := 0 to GR_VANILLA - 1 do Overrides;
  for slot := GR_VANILLA to GR_SLOTS - 1 do
  begin
    b := t[slot].Base;
    if (b < 0) or (b >= GR_VANILLA) or not t[slot].Active then b := 0;
    L[slot] := L[b];
    edited[slot] := True;                 { the engine's code cannot index slots 5..7: they are always answered here }
    if t[slot].Active then Overrides;
  end;
  Result := k;
end;

end.
