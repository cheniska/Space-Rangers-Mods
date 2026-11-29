unit economy_logic;
(* ============================================================================
  economy_logic -- PURE rules of the planet economies (no game, no Lang calls: a reader callback is passed in).

  The engine knows three economies, 0 agricultural, 1 mixed, 2 industrial (TPlanet.Economy, the byte at +6Ch). Everything an economy changes lives in
  a few places; this unit builds the numbers of ALL of them for up to eight economies (the masks of the dialog rules are one byte: 0..7), from the
  engine's own numbers and the Lang block

      Economy ^{
        Enable=1                         // 0 / absent = the engine's own numbers (no new economy is declared)
        Type ^{
          3 ^{ Tag=Research Base=2 }     // n = 3..7 DECLARES a new economy: Tag (ASCII 2..24, required), Base (0..2: whose numbers it starts from, default 1)
        }
        Factor ^{ <goods 0..7> ^{ 0=1.15 1=1.0 2=0.85 3=.. } }   // stock factor (and, against, the price factor) by economy slot 0..7
        Invention ^{ 0=0.7 1=1.0 2=1.4 3=.. }                    // invention progress scale of the economy
        Shop ^{ 0=-2 1=0 2=2 3=.. }                              // the change of the target number of items of the equipment shop (-10..10)
        Events ^{ 3=2 }                                          // the economy (0..2) the economic events (mineral deposit ...) treat the slot as
        Icon ^{ 3=2 }                                            // the map icon: 0 agricultural, 1 none, 2 industrial
        Roll ^{ <race 0..4> ^{ Agriculture=.. Mixed=.. Industrial=.. <Tag>=.. Fallback=.. } }   // percents of the generated planets
      }
      PirateEconomy ^{ Enable=1  Factor ^{ <goods 0..7>=0.9 } }  // the extra factor of every pirate planet

  An absent key keeps the value below it (the engine's for 0..2, the Base slot's for a declared one). Factors are numbers 0.1 .. 10.
  The engine formulas (aPlanet.pas): target stock = base * race * REGIME * ECONOMY * size, target price = average * race * REGIME / ECONOMY.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  EC_GOODS   = 8;
  EC_SLOTS   = 8;      { economies: 0..2 the engine's, 3..7 declared }
  EC_VANILLA = 3;
  EC_RACES   = 5;
  EC_MIN     = 0.1;
  EC_MAX     = 10.0;
  EC_SHOP    = 10;     { |Shop| <= 10 }
  EC_ROOT    = 'Economy';
  EC_PIRATE_ROOT = 'PirateEconomy';
  EC_NEVER   = 255;    { a threshold no roll reaches }
  EC_ROLLS   = 101;    { the generation roll: 0..100 }
  EC_SLIDER_MAX = 10;  { the new-game sliders (vanilla AgPlanets / MiPlanets / InPlanets are 0..10, 5 = the default): positions 0..10 }
  EC_SLIDER_DEFAULT = 5;
  EC_SLIDER_PCT = 20;  { percent of the Lang share per slider step: 0..200 %, 5 = 100 % }

type
  TEcTable = record
    Factor: array[0..EC_GOODS - 1, 0..EC_SLOTS - 1] of Single;
    Pirate: array[0..EC_GOODS - 1] of Single;
    Invention: array[0..EC_SLOTS - 1] of Single;
    Shop: array[0..EC_SLOTS - 1] of LongInt;
    Events: array[0..EC_SLOTS - 1] of LongInt;    { 0..2 }
    Icon: array[0..EC_SLOTS - 1] of LongInt;      { 0 agricultural icon, 1 none, 2 industrial icon }
    Tag: array[0..EC_SLOTS - 1] of WideString;    { '' for 0..2 }
    Base: array[0..EC_SLOTS - 1] of LongInt;
    Active: array[0..EC_SLOTS - 1] of Boolean;    { 0..2 always True }
  end;

  { reads the Lang key `path`; False = absent }
  TEcReader = function(const path: WideString; out value: WideString): Boolean;

  { the generation shares of the Lang block: per race the percent of every slot and the Fallback share }
  TEcGen = record
    Has: array[0..EC_RACES - 1] of Boolean;
    Share: array[0..EC_RACES - 1, 0..EC_SLOTS - 1] of Double;
    Fb: array[0..EC_RACES - 1] of Double;
  end;

  { the settings of the player: how often every economy appears, in percent of the Lang share (100 = as the Lang says, 0 = never) }
  TEcMul = array[0..EC_SLOTS - 1] of LongInt;

{ the engine's own numbers: slots 0..2 filled, 3..7 inactive }
procedure EcVanilla(var t: TEcTable);

{ do the numbers the game holds (factors and pirate factors of slots 0..2, the invention scales of 0..2) equal the engine's? }
function EcLooksVanilla(const t: TEcTable): Boolean;

{ tag usable: ASCII letters / digits / '_', 2..24 chars, not Fallback, containing none of the vanilla names the rule parsers search for
  (Agriculture, Mixed, Industrial) and not contained in / containing another tag of `others` }
function EcTagValid(const tag: WideString; const others: array of WideString): Boolean;

{ Type.<n>.Tag / Base for n = 3..7: declares the slots and starts them from their Base. Returns the number of slots declared;
  `problems` lists what was refused (one line each) }
function EcApplyTypes(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;

{ Factor / Invention / Shop / Events / Icon keys. Returns how many numbers were replaced }
function EcApplyFactors(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;

{ PirateEconomy.Factor.<goods> }
function EcApplyPirate(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;

{ Economy.Roll.<race>.<name> in percents (names: Agriculture, Mixed, Industrial, the tags of the declared slots, Fallback = left to the engine's own roll).
  A race block is taken only when every value is a number 0..100 and they sum to 100 (99.9 .. 100.1); a bad block is ignored as a whole. Returns the
  number of races taken. }
function EcApplyRoll(var g: TEcGen; const t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;

{ the slot a roll 0..100 gives for `race`; -1 = nobody (the engine's own economy stays). The share of every slot is multiplied by the setting of
  the player (`mul`, percent), then ALL the shares and the Fallback are brought to 100 together (so 0 % of one economy gives its planets to the others
  in proportion), then the cumulative share from the top slot is cut into the 101 rolls. With every setting at 100 and the shares summing to 100 this
  is exactly the Lang block. All the shares and Fallback zero: -1. }
function EcPick(const g: TEcGen; race, roll: LongInt; const mul: TEcMul): LongInt;

{ every setting at 100 % }
procedure EcMulDefault(var mul: TEcMul);

{ slider position (0..10) <-> percent of the Lang share (0..200, a step of 20); out-of-range input is clamped, a percent between two steps goes to the nearest }
function EcSliderToPct(pos: LongInt): LongInt;
function EcPctToSlider(pct: LongInt): LongInt;

{ the shop change the ENGINE already applies for the economy 0..2 (agricultural -2, mixed 0, industrial +2) }
function EcEngineShop(slot: LongInt): LongInt;

implementation

uses lang_num;

const
  VAN_FACTOR: array[0..EC_GOODS - 1, 0..EC_VANILLA - 1] of Single = (
    (1.15, 1.0, 0.85), (1.1, 1.0, 0.9), (0.85, 1.0, 1.15), (1.0, 1.1, 1.05),
    (1.15, 1.0, 0.85), (1.2, 1.0, 0.8), (0.85, 1.0, 1.15), (1.1, 1.0, 0.9));
  VAN_PIRATE: array[0..EC_GOODS - 1] of Single = (0.9, 0.7, 0.8, 0.8, 2.5, 1.3, 1.5, 2.0);
  VAN_INVENTION: array[0..EC_VANILLA - 1] of Single = (0.7, 1.0, 1.4);
  VAN_SHOP: array[0..EC_VANILLA - 1] of LongInt = (-2, 0, 2);
  VAN_NAMES: array[0..EC_VANILLA - 1] of WideString = ('Agriculture', 'Mixed', 'Industrial');

function IStr(v: LongInt): WideString;
var s: ShortString;
begin
  Str(v, s);
  Result := WideString(string(s));
end;

function EcEngineShop(slot: LongInt): LongInt;
begin
  if (slot >= 0) and (slot < EC_VANILLA) then Result := VAN_SHOP[slot] else Result := 0;
end;

procedure EcVanilla(var t: TEcTable);
var g, e: LongInt;
begin
  for e := 0 to EC_SLOTS - 1 do
  begin
    t.Tag[e] := ''; t.Base[e] := -1; t.Active[e] := e < EC_VANILLA;
    t.Invention[e] := 1.0; t.Shop[e] := 0; t.Events[e] := 1; t.Icon[e] := 1;
    for g := 0 to EC_GOODS - 1 do t.Factor[g, e] := 1.0;
  end;
  for g := 0 to EC_GOODS - 1 do
  begin
    for e := 0 to EC_VANILLA - 1 do t.Factor[g, e] := VAN_FACTOR[g, e];
    t.Pirate[g] := VAN_PIRATE[g];
  end;
  for e := 0 to EC_VANILLA - 1 do
  begin
    t.Invention[e] := VAN_INVENTION[e];
    t.Shop[e] := VAN_SHOP[e];
    t.Events[e] := e;
    t.Icon[e] := e;
    t.Base[e] := e;
  end;
end;

function Near(a, b: Single): Boolean;
begin
  Result := Abs(a - b) < 0.0001;
end;

function EcLooksVanilla(const t: TEcTable): Boolean;
var g, e: LongInt;
begin
  Result := False;
  for g := 0 to EC_GOODS - 1 do
  begin
    for e := 0 to EC_VANILLA - 1 do
      if not Near(t.Factor[g, e], VAN_FACTOR[g, e]) then Exit;
    if not Near(t.Pirate[g], VAN_PIRATE[g]) then Exit;
  end;
  for e := 0 to EC_VANILLA - 1 do
    if not Near(t.Invention[e], VAN_INVENTION[e]) then Exit;
  Result := True;
end;

function Contains(const hay, needle: WideString): Boolean;
begin
  Result := (needle <> '') and (Pos(needle, hay) > 0);
end;

function EcTagValid(const tag: WideString; const others: array of WideString): Boolean;
var i: LongInt; c: WideChar;
begin
  Result := False;
  if (Length(tag) < 2) or (Length(tag) > 24) then Exit;
  if tag = 'Fallback' then Exit;
  for i := 1 to Length(tag) do
  begin
    c := tag[i];
    if not (((c >= 'a') and (c <= 'z')) or ((c >= 'A') and (c <= 'Z')) or ((c >= '0') and (c <= '9')) or (c = '_')) then Exit;
  end;
  for i := 0 to EC_VANILLA - 1 do
    if Contains(tag, VAN_NAMES[i]) then Exit;
  for i := 0 to High(others) do
    if (others[i] <> '') and (Contains(tag, others[i]) or Contains(others[i], tag)) then Exit;
  Result := True;
end;

var
  gNote: WideString;

procedure Note(const text: WideString);
begin
  if gNote <> '' then gNote := gNote + #10;
  gNote := gNote + text;
end;

function Digit(n: LongInt): WideChar;
begin
  Result := WideChar(Ord('0') + n);
end;

function TakeNumber(rd: TEcReader; const key: WideString; var dest: Single): Boolean;
var v: Double; val: WideString;
begin
  Result := False;
  if not rd(key, val) then Exit;
  if (not LnPositive(val, v)) or (v < EC_MIN) or (v > EC_MAX) then
  begin
    Note(key + '="' + val + '" is not a number 0.1 .. 10 -> the number below it stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

{ a whole number lo..hi, a minus sign is fine }
function TakeInt(rd: TEcReader; const key: WideString; lo, hi: LongInt; var dest: LongInt): Boolean;
var val: WideString; i, n, v: LongInt; neg, any: Boolean;
begin
  Result := False;
  if not rd(key, val) then Exit;
  n := Length(val); i := 1;
  while (i <= n) and (val[i] <= ' ') do Inc(i);
  while (n >= i) and (val[n] <= ' ') do Dec(n);
  neg := False; any := False; v := 0;
  if (i <= n) and ((val[i] = '-') or (val[i] = '+')) then begin neg := val[i] = '-'; Inc(i); end;
  while i <= n do
  begin
    if (val[i] < '0') or (val[i] > '9') or (v > 100000) then begin any := False; Break; end;
    v := v * 10 + (Ord(val[i]) - Ord('0')); any := True; Inc(i);
  end;
  if neg then v := -v;
  if (not any) or (v < lo) or (v > hi) then
  begin
    Note(key + '="' + val + '" is not a whole number ' + IStr(lo) + ' .. ' + IStr(hi) + ' -> the number below it stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

function EcApplyTypes(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;
var
  n, b, j, g: LongInt;
  tag, val: WideString;
  others: array of WideString;
  want: array[0..EC_SLOTS - 1] of WideString;
  bs: array[0..EC_SLOTS - 1] of LongInt;
begin
  gNote := '';
  Result := 0;
  for n := EC_VANILLA to EC_SLOTS - 1 do
  begin
    want[n] := ''; bs[n] := 1;
    if rd(EC_ROOT + '.Type.' + Digit(n) + '.Tag', tag) then
    begin
      while (tag <> '') and (tag[Length(tag)] <= ' ') do SetLength(tag, Length(tag) - 1);
      while (tag <> '') and (tag[1] <= ' ') do Delete(tag, 1, 1);
      want[n] := tag;
    end
    else if rd(EC_ROOT + '.Type.' + Digit(n) + '.Base', val) then
      Note('Type.' + Digit(n) + ' has no Tag -> not declared');
    if want[n] <> '' then
    begin
      b := 1;
      if not TakeInt(rd, EC_ROOT + '.Type.' + Digit(n) + '.Base', 0, 2, b) then b := 1;
      bs[n] := b;
    end;
  end;
  for n := EC_VANILLA to EC_SLOTS - 1 do
  begin
    if want[n] = '' then Continue;
    SetLength(others, 0);
    for j := EC_VANILLA to EC_SLOTS - 1 do
      if (j <> n) and (want[j] <> '') then
      begin
        SetLength(others, Length(others) + 1);
        others[High(others)] := want[j];
      end;
    if not EcTagValid(want[n], others) then
    begin
      Note('Type.' + Digit(n) + '.Tag="' + want[n] + '" is not usable (ASCII 2..24, no Agriculture / Mixed / Industrial / Fallback inside, not inside another tag) -> not declared');
      Continue;
    end;
    t.Active[n] := True; t.Tag[n] := want[n]; t.Base[n] := bs[n];
    for g := 0 to EC_GOODS - 1 do t.Factor[g, n] := t.Factor[g, bs[n]];
    t.Invention[n] := t.Invention[bs[n]];
    t.Shop[n] := t.Shop[bs[n]];
    t.Events[n] := t.Events[bs[n]];
    t.Icon[n] := t.Icon[bs[n]];
    Inc(Result);
  end;
  problems := gNote;
end;

function EcApplyFactors(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;
var g, e, v: LongInt;
begin
  gNote := '';
  Result := 0;
  for e := 0 to EC_SLOTS - 1 do
  begin
    if not t.Active[e] then Continue;
    for g := 0 to EC_GOODS - 1 do
      if TakeNumber(rd, EC_ROOT + '.Factor.' + Digit(g) + '.' + Digit(e), t.Factor[g, e]) then Inc(Result);
    if TakeNumber(rd, EC_ROOT + '.Invention.' + Digit(e), t.Invention[e]) then Inc(Result);
    if TakeInt(rd, EC_ROOT + '.Shop.' + Digit(e), -EC_SHOP, EC_SHOP, t.Shop[e]) then Inc(Result);
    v := t.Events[e];
    if TakeInt(rd, EC_ROOT + '.Events.' + Digit(e), 0, 2, v) then begin t.Events[e] := v; Inc(Result); end;
    v := t.Icon[e];
    if TakeInt(rd, EC_ROOT + '.Icon.' + Digit(e), 0, 2, v) then begin t.Icon[e] := v; Inc(Result); end;
  end;
  problems := gNote;
end;

function EcApplyPirate(var t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;
var g: LongInt;
begin
  gNote := '';
  Result := 0;
  for g := 0 to EC_GOODS - 1 do
    if TakeNumber(rd, EC_PIRATE_ROOT + '.Factor.' + Digit(g), t.Pirate[g]) then Inc(Result);
  problems := gNote;
end;

function EcApplyRoll(var g: TEcGen; const t: TEcTable; rd: TEcReader; out problems: WideString): LongInt;
var
  race, s, found: LongInt;
  sum, fb, v: Double;
  name, val, bad: WideString;
  share: array[0..EC_SLOTS - 1] of Double;

  procedure Take(const nm: WideString; var dest: Double);
  begin
    if not rd(EC_ROOT + '.Roll.' + Digit(race) + '.' + nm, val) then Exit;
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
  FillChar(g, SizeOf(g), 0);
  problems := '';
  Result := 0;
  for race := 0 to EC_RACES - 1 do
  begin
    found := 0; sum := 0; bad := ''; fb := 0;
    for s := 0 to EC_SLOTS - 1 do
    begin
      share[s] := 0;
      if s < EC_VANILLA then name := VAN_NAMES[s]
      else if t.Active[s] then name := t.Tag[s]
      else Continue;
      Take(name, share[s]);
    end;
    Take('Fallback', fb);
    if found = 0 then Continue;
    if bad = '' then
      if (sum < 99.9) or (sum > 100.1) then
        bad := 'the shares sum to ' + IStr(Trunc(sum)) + '.' + IStr(Trunc(Frac(sum) * 100)) + ', not 100';
    if bad <> '' then
    begin
      if problems <> '' then problems := problems + #10;
      problems := problems + 'Roll.' + Digit(race) + ': ' + bad + ' -> the block is ignored';
      Continue;
    end;
    for s := 0 to EC_SLOTS - 1 do g.Share[race, s] := share[s];
    g.Fb[race] := fb;
    g.Has[race] := True;
    Inc(Result);
  end;
end;

procedure EcMulDefault(var mul: TEcMul);
var s: LongInt;
begin
  for s := 0 to EC_SLOTS - 1 do mul[s] := 100;
end;

function EcSliderToPct(pos: LongInt): LongInt;
begin
  if pos < 0 then pos := 0;
  if pos > EC_SLIDER_MAX then pos := EC_SLIDER_MAX;
  Result := pos * EC_SLIDER_PCT;
end;

function EcPctToSlider(pct: LongInt): LongInt;
begin
  if pct < 0 then pct := 0;
  Result := (pct + EC_SLIDER_PCT div 2) div EC_SLIDER_PCT;
  if Result > EC_SLIDER_MAX then Result := EC_SLIDER_MAX;
end;

function EcPick(const g: TEcGen; race, roll: LongInt; const mul: TEcMul): LongInt;
var
  s, last, cum: LongInt;
  w: array[0..EC_SLOTS - 1] of Double;
  total, fbs, acc, k: Double;
begin
  Result := -1;
  if (race < 0) or (race >= EC_RACES) or (not g.Has[race]) then Exit;
  total := g.Fb[race];
  for s := 0 to EC_SLOTS - 1 do
  begin
    w[s] := g.Share[race, s] * mul[s] / 100;
    if w[s] < 0 then w[s] := 0;
    total := total + w[s];
  end;
  if total <= 0.000001 then Exit;
  k := 100 / total;
  fbs := g.Fb[race] * k;
  last := -1;
  for s := EC_SLOTS - 1 downto 0 do
  begin
    w[s] := w[s] * k;
    if w[s] > 0 then last := s;                    { ends at the LOWEST slot with a share }
  end;
  acc := 0;
  for s := EC_SLOTS - 1 downto 0 do
    if w[s] > 0 then
    begin
      acc := acc + w[s];
      cum := Trunc(acc * EC_ROLLS / 100 + 0.5);
      if (cum > EC_ROLLS) or ((s = last) and (fbs < 0.0001)) then cum := EC_ROLLS;
      if roll >= EC_ROLLS - cum then begin Result := s; Exit; end;
    end;
end;

end.
