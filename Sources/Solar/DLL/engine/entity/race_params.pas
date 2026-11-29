unit race_params;
(* ============================================================================
  race_params -- the per-race numbers of the engine from the Main config, keys written like Race.Color:  Race.<Param>.<Name>.

  The record of every native race (TPlanetRaceMarketInfo, 0xA8 bytes, reached through the cell G_PlanetRacePirateFactor) holds the invention speed, the
  technologies a new planet starts with, the price and stock factors of the 8 goods, the chance of a revolution and the relation scales. The pure rules and
  the keys: common\race_logic. This unit copies the engine's numbers once (fail-closed: the copy must look like the engine's own), and after every Lang reload
  (lang_reload) writes the copy plus the keys of Main into the live table. No key = the engine's number; the roll thresholds of the regimes and the field at
  +9Ch (meaning unknown) are never written. No hook of its own. Nothing is stored in a save.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function RaceParams_Install: Boolean;

{$IFDEF GE_TESTHOOKS}
{ test builds only: drives the installed entity on the memory copy of the game image with a fake Main. 0 = all checks passed, else the number of the first failed check. }
function RaceParams_SelfTest: LongInt;
{$ENDIF}

implementation

uses SysUtils, sol_engine, sol_lang, sol_log, log_logic, lang_reload, race_logic;

const
  REC_SIZE  = $A8;
  OFS_INV   = $00;       { InventionProgressScale: Single }
  OFS_BOOST = $04;       { InitialInventionBoostCount: Integer }
  OFS_GOODS = $08;       { GoodsFactors: array[8] of record PriceFactor, StockFactor: Double }
  OFS_REV   = $90;       { RevolutionChance: Single }
  OFS_FRIEND = $94;      { FriendlyRelationScale: Single }
  OFS_PIRATE = $98;      { PirateRelationFactor: Single }
  OFS_CEIL  = $A0;       { PirateRelationCeiling: Byte }

var
  gLog: PLogChannel = nil;
  gCell: PtrUInt = 0;
  gInstalled: Boolean = False;
  gVan: TRcTable;                    { the engine's own numbers, copied at Install }
  {$IFDEF GE_TESTHOOKS}
  gTestOn: Boolean = False;
  gTestMain: array of WideString;
  {$ENDIF}

function Rd(const path: WideString; out value: WideString): Boolean;
var p: Pointer;
    {$IFDEF GE_TESTHOOKS}i, k: LongInt;{$ENDIF}
begin
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then
  begin
    Result := False; value := '';
    for i := 0 to High(gTestMain) do
    begin
      k := Pos('=', gTestMain[i]);
      if Copy(gTestMain[i], 1, k - 1) = path then begin value := Copy(gTestMain[i], k + 1, Length(gTestMain[i])); Exit(True); end;
    end;
    Exit;
  end;
  {$ENDIF}
  p := MainGetStr(path);
  Result := p <> nil;
  if Result then value := WideString(PWideChar(p)) else value := '';
end;

function RaceTable: PByte;
begin
  Result := nil;
  if gCell <> 0 then Result := PByte(PPointer(gCell)^);
end;

procedure ReadTable(var t: TRcTable);
var r, g: LongInt; b: PByte;
begin
  for r := 0 to RC_RACES - 1 do
  begin
    b := RaceTable + r * REC_SIZE;
    t[r].Invention := PSingle(b + OFS_INV)^;
    t[r].Boost := PLongInt(b + OFS_BOOST)^;
    t[r].Revolution := PSingle(b + OFS_REV)^;
    t[r].Friendly := PSingle(b + OFS_FRIEND)^;
    t[r].Pirate := PSingle(b + OFS_PIRATE)^;
    t[r].Ceiling := PByte(b + OFS_CEIL)^;
    for g := 0 to RC_GOODS - 1 do
    begin
      t[r].Price[g] := PDouble(b + OFS_GOODS + g * 16)^;
      t[r].Stock[g] := PDouble(b + OFS_GOODS + g * 16 + 8)^;
    end;
  end;
end;

procedure WriteTable(const t: TRcTable);
var r, g: LongInt; b: PByte;
begin
  for r := 0 to RC_RACES - 1 do
  begin
    b := RaceTable + r * REC_SIZE;
    PSingle(b + OFS_INV)^ := t[r].Invention;
    PLongInt(b + OFS_BOOST)^ := t[r].Boost;
    PSingle(b + OFS_REV)^ := t[r].Revolution;
    PSingle(b + OFS_FRIEND)^ := t[r].Friendly;
    PSingle(b + OFS_PIRATE)^ := t[r].Pirate;
    PByte(b + OFS_CEIL)^ := Byte(t[r].Ceiling);
    for g := 0 to RC_GOODS - 1 do
    begin
      PDouble(b + OFS_GOODS + g * 16)^ := t[r].Price[g];
      PDouble(b + OFS_GOODS + g * 16 + 8)^ := t[r].Stock[g];
    end;
  end;
end;

{ after every Lang reload: the engine's numbers, then the keys of Main on top }
procedure Apply;
var t: TRcTable; n: LongInt; problems: WideString;
begin
  try
    t := gVan;
    n := RcApply(t, @Rd, problems);
    WriteTable(t);
    if problems <> '' then LogProblem(gLog, 'Main: ' + StringReplace(UTF8Encode(problems), #10, ' | ', [rfReplaceAll]));
    if n > 0 then LogAt(gLog, LV_INFO, 'race numbers written: ' + IntToStr(n) + ' number(s) from Main');
  except
    LogProblem(gLog, 'exception while writing the race numbers -> the engine numbers');
    try WriteTable(gVan); except end;
  end;
end;

function RaceParams_Install: Boolean;
begin
  Result := False;
  if gInstalled then begin Result := True; Exit; end;
  gLog := LogChannel('RaceParams');
  if not GeSymsOk(['G_PlanetRacePirateFactor']) then
  begin LogProblem(gLog, 'symbols missing -> the engine race numbers'); Exit; end;
  gCell := GeSym('G_PlanetRacePirateFactor');
  if RaceTable = nil then begin LogProblem(gLog, 'the race table pointer is empty -> the engine race numbers'); Exit; end;
  ReadTable(gVan);
  if not RcLooksVanilla(gVan) then
  begin LogProblem(gLog, 'the race table does not hold the numbers the rules were written for -> the engine race numbers'); Exit; end;
  Result := LangReload_Subscribe(@Apply);
  gInstalled := Result;
end;

{$IFDEF GE_TESTHOOKS}
procedure TestMainSet(const lines: array of WideString);
var i: LongInt;
begin
  SetLength(gTestMain, Length(lines));
  for i := 0 to High(lines) do gTestMain[i] := lines[i];
end;

function Near(a, b: Double): Boolean;
begin
  Result := Abs(a - b) < 0.0001;
end;

function RaceParams_SelfTest: LongInt;
var b: PByte;
begin
  Result := 1;
  if gCell = 0 then Exit;                                            { not installed }
  gTestOn := True;
  try
    b := RaceTable;
    TestMainSet([]);
    Apply;
    Inc(Result);                                                     { 2 }
    if not Near(PSingle(b + 2 * REC_SIZE + OFS_INV)^, 1.0) or not Near(PSingle(b + 3 * REC_SIZE + OFS_INV)^, 1.1) then Exit;
    TestMainSet(['Race.Invention.Maloc=1.25', 'Race.Boost.Gaal=12', 'Race.Revolution.Peleng=0.01', 'Race.PirateCeiling.People=70',
      'Race.Price.Fei.3=0.9', 'Race.Stock.Fei.3=0,25', 'Race.Invention.Peleng=0.01', 'Race.Boost.Maloc=x', 'Race.Revolution.Gaal=2', 'Race.Stock.Gaal.9=2']);
    Apply;
    Inc(Result);                                                     { 3 }
    if not Near(PSingle(b + 0 * REC_SIZE + OFS_INV)^, 1.25) then Exit;
    Inc(Result);                                                     { 4 }
    if PLongInt(b + 4 * REC_SIZE + OFS_BOOST)^ <> 12 then Exit;
    Inc(Result);                                                     { 5 }
    if not Near(PSingle(b + 1 * REC_SIZE + OFS_REV)^, 0.01) then Exit;
    Inc(Result);                                                     { 6 }
    if PByte(b + 2 * REC_SIZE + OFS_CEIL)^ <> 70 then Exit;
    Inc(Result);                                                     { 7 }
    if not Near(PDouble(b + 3 * REC_SIZE + OFS_GOODS + 3 * 16)^, 0.9) or not Near(PDouble(b + 3 * REC_SIZE + OFS_GOODS + 3 * 16 + 8)^, 0.25) then Exit;
    Inc(Result);                                                     { 8 }
    if not Near(PSingle(b + 1 * REC_SIZE + OFS_INV)^, 0.95) or (PLongInt(b + 0 * REC_SIZE + OFS_BOOST)^ <> 5) or
       not Near(PSingle(b + 4 * REC_SIZE + OFS_REV)^, 0.002) then Exit;                      { the refused values keep the engine's numbers }
    Inc(Result);                                                     { 9 }
    if not Near(PDouble(b + 3 * REC_SIZE + OFS_GOODS + 0 * 16)^, 1.05) then Exit;            { an absent key keeps the engine's number }
    Inc(Result);                                                     { 10 }
    if PByte(b + 0 * REC_SIZE + $88 + 4)^ <> 95 then Exit;                                   { the roll thresholds of the regimes are never touched }
  finally
    TestMainSet([]);
    Apply;
    gTestOn := False;
  end;
  Result := 0;
end;
{$ENDIF}

end.
