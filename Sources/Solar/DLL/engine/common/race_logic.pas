unit race_logic;
(* ============================================================================
  race_logic -- PURE rules of the per-race numbers of the engine (no game, no Main calls: a reader callback is passed in).

  The engine keeps for every native race (Maloc, Peleng, Human, Feyan, Gaal) one record (TPlanetRaceMarketInfo, aGalaxyStruct.pas, 0xA8 bytes) that is
  multiplied into the planet formulas beside the regime and the economy:
      target stock = base stock * RACE * regime * economy * size        target price = average price * RACE * regime / economy
      invention speed = size * economy * RACE
  This unit builds the table from the engine's own numbers (given by the caller) and the keys of the Main config, written like  Race.Color.<Name>:

      Data ^{ Race ^{
        Invention ^{ Maloc=0.85 Peleng=0.95 People=1.0 Fei=1.1 Gaal=1.15 }     // invention speed of the race (0.1 .. 10)
        Boost ^{ Maloc=5 ... }                                                  // the technologies a new planet of the race starts with (0 .. 40)
        Revolution ^{ Maloc=0.002 ... }                                         // the chance of a revolution at a check (0 .. 1)
        FriendlyRelation ^{ ... }  PirateRelation ^{ ... }                      // relation scales (0.1 .. 10)
        PirateCeiling ^{ ... }                                                  // the upper bound of the pirates' relation (0 .. 100)
        Price ^{ Maloc ^{ 0=0.85 .. 7=0.8 } ... }  Stock ^{ Maloc ^{ 0=1.1 .. } ... }   // price factor (0.05 .. 20) / stock factor (0 .. 20) of goods 0..7
      } }

  An absent key keeps the engine's number. A value that is not a number or lies out of the range is refused (one line in `problems`). The roll
  thresholds of the regimes (GovernmentRollThresholds of the same record) belong to the regime block (GovRegime.Roll / Gen). The field at +9Ch
  (UnknownFactor9C in the decomp) is not touched: its meaning is not known.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  RC_RACES = 5;
  RC_GOODS = 8;
  RC_NAMES: array[0..RC_RACES - 1] of WideString = ('Maloc', 'Peleng', 'People', 'Fei', 'Gaal');   { the names of Race.Color }

type
  TRcRace = record
    Invention: Single;
    Boost: LongInt;
    Revolution: Single;
    Friendly: Single;
    Pirate: Single;
    Ceiling: LongInt;
    Price, Stock: array[0..RC_GOODS - 1] of Double;
  end;
  TRcTable = array[0..RC_RACES - 1] of TRcRace;

  { reads the Main key `path`; False = absent }
  TRcReader = function(const path: WideString; out value: WideString): Boolean;

{ do the numbers the game holds look like the engine's own (the invention speeds and the technologies at the start)? }
function RcLooksVanilla(const t: TRcTable): Boolean;

{ `t` holds the engine's numbers; the keys replace the ones they name. Returns how many numbers were replaced;
  `problems` lists what was refused (one line each, '' = none) }
function RcApply(var t: TRcTable; rd: TRcReader; out problems: WideString): LongInt;

implementation

uses lang_num;

var
  gNote: WideString;

procedure Note(const text: WideString);
begin
  if gNote <> '' then gNote := gNote + #10;
  gNote := gNote + text;
end;

function IStr(v: LongInt): WideString;
var s: ShortString;
begin
  Str(v, s);
  Result := WideString(string(s));
end;

function RcLooksVanilla(const t: TRcTable): Boolean;
const
  INV: array[0..RC_RACES - 1] of Single = (0.85, 0.95, 1.0, 1.1, 1.15);
  BOOST: array[0..RC_RACES - 1] of LongInt = (5, 6, 7, 8, 9);
var r: LongInt;
begin
  Result := False;
  for r := 0 to RC_RACES - 1 do
    if (Abs(t[r].Invention - INV[r]) > 0.0001) or (t[r].Boost <> BOOST[r]) then Exit;
  Result := True;
end;

function TakeFloat(rd: TRcReader; const key: WideString; lo, hi: Double; var dest: Single): Boolean;
var v: Double; val: WideString;
begin
  Result := False;
  if not rd(key, val) then Exit;
  if (not LnPositive(val, v)) or (v < lo) or (v > hi) then
  begin
    Note(key + '="' + val + '" is not a number in the allowed range -> the engine''s number stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

function TakeDouble(rd: TRcReader; const key: WideString; lo, hi: Double; var dest: Double): Boolean;
var v: Single;
begin
  v := dest;
  Result := TakeFloat(rd, key, lo, hi, v);
  if Result then dest := v;
end;

function TakeInt(rd: TRcReader; const key: WideString; lo, hi: LongInt; var dest: LongInt): Boolean;
var v: LongInt; val: WideString;
begin
  Result := False;
  if not rd(key, val) then Exit;
  if (not LnInt(val, v)) or (v < lo) or (v > hi) then
  begin
    Note(key + '="' + val + '" is not a whole number ' + IStr(lo) + ' .. ' + IStr(hi) + ' -> the engine''s number stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

function RcApply(var t: TRcTable; rd: TRcReader; out problems: WideString): LongInt;
var r, g: LongInt; nm: WideString;
begin
  gNote := '';
  Result := 0;
  for r := 0 to RC_RACES - 1 do
  begin
    nm := RC_NAMES[r];
    if TakeFloat(rd, 'Race.Invention.' + nm, 0.1, 10, t[r].Invention) then Inc(Result);
    if TakeInt(rd, 'Race.Boost.' + nm, 0, 40, t[r].Boost) then Inc(Result);
    if TakeFloat(rd, 'Race.Revolution.' + nm, 0, 1, t[r].Revolution) then Inc(Result);
    if TakeFloat(rd, 'Race.FriendlyRelation.' + nm, 0.1, 10, t[r].Friendly) then Inc(Result);
    if TakeFloat(rd, 'Race.PirateRelation.' + nm, 0.1, 10, t[r].Pirate) then Inc(Result);
    if TakeInt(rd, 'Race.PirateCeiling.' + nm, 0, 100, t[r].Ceiling) then Inc(Result);
    for g := 0 to RC_GOODS - 1 do
    begin
      if TakeDouble(rd, 'Race.Price.' + nm + '.' + WideChar(Ord('0') + g), 0.05, 20, t[r].Price[g]) then Inc(Result);
      if TakeDouble(rd, 'Race.Stock.' + nm + '.' + WideChar(Ord('0') + g), 0, 20, t[r].Stock[g]) then Inc(Result);
    end;
  end;
  problems := gNote;
end;

end.
