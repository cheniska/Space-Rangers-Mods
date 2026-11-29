unit dom_series_difficulty;
{ Per-series Dominator strength, aggression, spawn and cross-series weapons.
  Vanilla custom rules are the fallback. MS_Keller globals persist overrides. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface

function DomDiff_Install: Boolean;
function DomDiff_Available: Boolean;
function DomDiff_Key(kind, index: LongInt): WideString;
function DomDiff_Position(kind, index: LongInt): LongInt;
type TDomPositions = array[0..3, 0..2] of LongInt;
procedure DomDiff_Apply(const positions: TDomPositions);

implementation
uses sol_engine, sol_lang, gh_types, gh_client, script_fns, arcade_progress, route_waypoints;

const
  LANG_KEY = 'DLLSettings.DominatorSeries.Strength';
  CUSTOM_RULES_ENABLED = $188; { TGalaxy.CustomRules.Enabled }
  RULE_AGGRESSION = $18A; { TGalaxy.CustomRules.DominatorAggression }
  RULE_SPAWN = $18B; { TGalaxy.CustomRules.DominatorSpawn }
  RULE_RACIAL_WEAPONS = $1A3; { TGalaxy.CustomRules.DominatorRacialWeapons }
  PLANET_STAR = $18; { TPlanet.CurrentStar }
  STAR_SERIES = $09; { TStar.DominatorSeries }
  SERIES_OFFSET = $4D1; { TKling.DominatorSeries: dsBlazer=0, dsKeller=1, dsTerron=2 }
  MAX_LEVEL = 72;
type
  TFnLevel = function(galaxy: Pointer): LongInt; register;
  TFnOne = procedure(ship: Pointer); register;
  TFnBoss = procedure(ship, star: Pointer); register;
  TFnGenerated = procedure(ship: Pointer; kind: Byte; planet: Pointer; series: Byte); register;
  TFnLoad = procedure(galaxy, buffer: Pointer); register;
  TFnOneHidden = procedure(ship, unused, hidden: Pointer); register;
  TFnSpawn = function(planet, unused, galaxy: Pointer): Pointer; register;
  TFnGetVar = function(vars: Pointer; name: Pointer): Pointer; register;
  TFnSave = procedure(root, filename: Pointer; ansiText, sorted: Boolean); register;
  TFnDir = procedure(out path: WideString); register;
var
  gGalaxyLoadedEvent: LongInt = -1;
  gReady, gSelectedReady: Boolean;
  gCfgRoot: Pointer = nil;
  gCfgEnabled: Boolean = False;
  gGalaxyCell: PtrUInt = 0;
  gSelected: array[0..3, 0..2] of LongInt;
  gActive: array[0..3, 0..2] of LongInt;
  gOrigLevel, gOrigBlazer, gOrigKeller, gOrigTerron, gOrigGenerated: Pointer;
  gOrigMini, gOrigBlazerDay, gOrigImprove, gOrigSkills: Pointer;
  gOrigNewGame, gOrigLoad: Pointer;
  gOrigNextDay, gOrigKellerHole, gOrigSpawn: Pointer;
threadvar
  gSeriesContext: LongInt; { 0 = outside TKling; 1..3 = series + 1 }

function DomDiff_Key(kind, index: LongInt): WideString;
const
  PREFIX: array[0..3] of WideString =
    ('SolDomStrength', 'SolDomAggro', 'SolDomSpawn', 'SolDomRacialWeapons');
  SUFFIX: array[0..2] of WideString = ('Blazer', 'Keller', 'Terron');
begin
  Result := '';
  if (kind >= 0) and (kind <= 3) and (index >= 0) and (index <= 2) then
    Result := PREFIX[kind] + SUFFIX[index];
end;

function ClampLevel(kind, value: LongInt): LongInt;
begin
  if value < -1 then Result := -1
  else if (kind = 3) and (value > 1) then Result := 1
  else if value > MAX_LEVEL then Result := MAX_LEVEL
  else Result := value;
end;

function DomDiff_Available: Boolean;
var root: Pointer;
begin
  Result := False;
  if not gReady then Exit;
  root := LangRoot;
  if root <> gCfgRoot then
  begin
    gCfgRoot := root;
    gCfgEnabled := (root <> nil) and (LangGetInt(LANG_KEY, 0) <> 0);
  end;
  Result := gCfgEnabled;
end;

procedure EnsureSelected;
var kind, i: LongInt;
begin
  if gSelectedReady then Exit;
  for kind := 0 to 3 do
    for i := 0 to 2 do
      gSelected[kind, i] := ClampLevel(kind, UserGetInt(DomDiff_Key(kind, i), -1));
  gSelectedReady := True;
end;

function DomDiff_Position(kind, index: LongInt): LongInt;
begin
  Result := 0;
  if (kind < 0) or (kind > 3) or (index < 0) or (index > 2) then Exit;
  EnsureSelected;
  Result := gSelected[kind, index] + 1;
end;

function SharedVar(kind, index: LongInt): Pointer;
var cell, root, fn: PtrUInt; name: WideString;
begin
  Result := nil;
  cell := GeSym('DomDiff.P_SharedScriptVariables');
  fn := GeSym('ScriptRuntime.TVarArrayEC.GetVarNE');
  if (cell = 0) or (fn = 0) or (kind < 0) or (kind > 3)
      or (index < 0) or (index > 2) then Exit;
  root := PtrUInt(PPointer(cell)^);
  if root = 0 then Exit;
  root := PtrUInt(PPointer(root)^);
  if root = 0 then Exit;
  name := DomDiff_Key(kind, index);
  Result := TFnGetVar(Pointer(fn))(Pointer(root), Pointer(name));
end;

procedure StoreInSave;
var kind, i: LongInt; v: Pointer;
begin
  for kind := 0 to 3 do
    for i := 0 to 2 do
    begin
      v := SharedVar(kind, i);
      if v <> nil then SvSetInt(v, gActive[kind, i])
      else GeLog('DomDiff: persistent script variable missing');
    end;
end;

procedure RestoreFromSave;
var kind, i: LongInt; v: Pointer;
begin
  for kind := 0 to 3 do
    for i := 0 to 2 do
    begin
      v := SharedVar(kind, i);
      if v <> nil then gActive[kind, i] := ClampLevel(kind, SvGet(v))
      else gActive[kind, i] := -1;
    end;
end;

procedure SaveUserSettings;
var cell, root, fn, dirFn: PtrUInt; path: WideString;
begin
  cell := GeSym('Cfg.UserSettingsRootCell');
  fn := GeSym('TBlockParEC.SaveTextFile');
  dirFn := GeSym('F_GetGameUserDirectory');
  if (cell = 0) or (fn = 0) or (dirFn = 0) then Exit;
  root := PtrUInt(PPointer(cell)^);
  if root = 0 then Exit;
  root := PtrUInt(PPointer(root)^);
  if root = 0 then Exit;
  path := '';
  TFnDir(Pointer(dirFn))(path);
  if path = '' then Exit;
  path := path + 'cfg.txt';
  TFnSave(Pointer(fn))(Pointer(root), PWideChar(path), True, False);
end;

procedure DomDiff_Apply(const positions: TDomPositions);
var kind, i: LongInt;
begin
  if not DomDiff_Available then Exit;
  for kind := 0 to 3 do
    for i := 0 to 2 do
      gSelected[kind, i] := ClampLevel(kind, positions[kind, i] - 1);
  gSelectedReady := True;
  for kind := 0 to 3 do
    for i := 0 to 2 do
      UserSetInt(DomDiff_Key(kind, i), gSelected[kind, i]);
  SaveUserSettings;
end;

function HkLevel(galaxy: Pointer): LongInt; register;
begin
  if DomDiff_Available and (galaxy <> nil)
      and (PByte(PtrUInt(galaxy) + CUSTOM_RULES_ENABLED)^ <> 0)
      and (gSeriesContext >= 1) and (gSeriesContext <= 3)
      and (gActive[0, gSeriesContext - 1] >= 0) then
    Result := gActive[0, gSeriesContext - 1]
  else
    Result := TFnLevel(gOrigLevel)(galaxy);
end;

function ShipSeries(ship: Pointer): LongInt; forward;

function OverrideRule(kind, series: LongInt; out target: PByte; out saved: Byte): Boolean;
var galaxy: Pointer; offset: PtrUInt;
begin
  Result := False; target := nil; saved := 0;
  if not DomDiff_Available or (kind < 1) or (kind > 3)
      or (series < 0) or (series > 2) or (gActive[kind, series] < 0) then Exit;
  if gGalaxyCell = 0 then Exit;
  galaxy := PPointer(gGalaxyCell)^;
  if (galaxy = nil) or (PByte(PtrUInt(galaxy) + CUSTOM_RULES_ENABLED)^ = 0) then Exit;
  case kind of
    1: offset := RULE_AGGRESSION;
    2: offset := RULE_SPAWN;
    3: offset := RULE_RACIAL_WEAPONS;
  else Exit;
  end;
  target := PByte(PtrUInt(galaxy) + offset);
  saved := target^;
  target^ := Byte(gActive[kind, series]);
  Result := True;
end;

procedure HkNextDay(ship: Pointer); register;
var target: PByte; saved: Byte; changed: Boolean;
begin
  changed := OverrideRule(1, ShipSeries(ship) - 1, target, saved);
  try TFnOne(gOrigNextDay)(ship);
  finally if changed then target^ := saved; end;
end;

procedure HkKellerHole(ship, unused, hidden: Pointer); register;
var target: PByte; saved: Byte; changed: Boolean;
begin
  changed := OverrideRule(1, 1, target, saved);
  try TFnOneHidden(gOrigKellerHole)(ship, unused, hidden);
  finally if changed then target^ := saved; end;
end;

function HkSpawn(planet, unused, galaxy: Pointer): Pointer; register;
var star: Pointer; series: LongInt; target: PByte; saved: Byte; changed: Boolean;
begin
  series := -1;
  if planet <> nil then
  begin
    star := PPointer(PtrUInt(planet) + PLANET_STAR)^;
    if star <> nil then
    begin
      series := PByte(PtrUInt(star) + STAR_SERIES)^;
      if series > 2 then series := -1;
    end;
  end;
  changed := OverrideRule(2, series, target, saved);
  try Result := TFnSpawn(gOrigSpawn)(planet, unused, galaxy);
  finally if changed then target^ := saved; end;
end;

procedure HkBossBlazer(ship, star: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := 1;
  try TFnBoss(gOrigBlazer)(ship, star); finally gSeriesContext := old; end;
end;

procedure HkBossKeller(ship, star: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := 2;
  try TFnBoss(gOrigKeller)(ship, star); finally gSeriesContext := old; end;
end;

procedure HkBossTerron(ship, star: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := 3;
  try TFnBoss(gOrigTerron)(ship, star); finally gSeriesContext := old; end;
end;

procedure HkGenerated(ship: Pointer; kind: Byte; planet: Pointer; series: Byte); register;
var old: LongInt; target: PByte; saved: Byte; changed: Boolean;
begin
  old := gSeriesContext;
  if series <= 2 then gSeriesContext := series + 1 else gSeriesContext := 0;
  changed := OverrideRule(3, series, target, saved);
  try TFnGenerated(gOrigGenerated)(ship, kind, planet, series);
  finally
    if changed then target^ := saved;
    gSeriesContext := old;
  end;
end;

function ShipSeries(ship: Pointer): LongInt;
begin
  Result := 0;
  if ship = nil then Exit;
  Result := PByte(PtrUInt(ship) + SERIES_OFFSET)^ + 1;
  if Result > 3 then Result := 0;
end;

procedure HkMini(ship: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := ShipSeries(ship);
  try TFnOne(gOrigMini)(ship); finally gSeriesContext := old; end;
end;

procedure HkBlazerDay(ship: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := ShipSeries(ship);
  try TFnOne(gOrigBlazerDay)(ship); finally gSeriesContext := old; end;
end;

procedure HkImprove(ship: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := ShipSeries(ship);
  try TFnOne(gOrigImprove)(ship); finally gSeriesContext := old; end;
end;

procedure HkSkills(ship: Pointer); register;
var old: LongInt;
begin
  old := gSeriesContext; gSeriesContext := ShipSeries(ship);
  try TFnOne(gOrigSkills)(ship); finally gSeriesContext := old; end;
end;

procedure HkNewGame(self: Pointer); register;
var kind, i: LongInt;
begin
  RouteWaypoints_Clear;
  EnsureSelected;
  for kind := 0 to 3 do
    for i := 0 to 2 do gActive[kind, i] := gSelected[kind, i];
  TFnOne(gOrigNewGame)(self);
  ArcadeProgress_AfterNewGame;
  if DomDiff_Available then StoreInSave;
end;

procedure HkLoad(galaxy, buffer: Pointer); register;
var kind, i: LongInt;
begin
  RouteWaypoints_Clear;
  for kind := 0 to 3 do
    for i := 0 to 2 do gActive[kind, i] := -1;
  TFnLoad(gOrigLoad)(galaxy, buffer);
  SolEventRaiseIfAny(Api, gGalaxyLoadedEvent, PtrUInt(galaxy), 0);
  ArcadeProgress_AfterLoad;
  if DomDiff_Available then RestoreFromSave;
end;

function Hook(const name, symbol: AnsiString; handler: Pointer; out original: Pointer): Boolean;
begin
  Result := SolHookEntryAuto(Api, name, GE_OWNER, GeSym(symbol), '', handler, @original) = GH_OK;
end;

function DomDiff_Install: Boolean;
var ok: Boolean; kind, i: LongInt;
begin
  Result := False;
  gCfgRoot := nil; gCfgEnabled := False; gGalaxyCell := 0;
  for kind := 0 to 3 do
    for i := 0 to 2 do begin gActive[kind, i] := -1; gSelected[kind, i] := -1; end;
  if not GeSymsOk(['F_GalaxyGetEffectiveDifficultyLevel',
    'DomDiff.TKling.InitBlazer','DomDiff.TKling.InitKeller',
    'DomDiff.TKling.InitTerron','DomDiff.TKling.InitGenerated',
    'DomDiff.TKling.MiniBossNextDayLogic','DomDiff.TKling.BlazerNextDayLogic',
    'DomDiff.TKling.ImproveStandardEquipment','TKling.RefreshCombatSkills',
    'ADDR_TKling_NextDay','F_TShip_OpenKellerMissionHole',
    'F_TPlanet_TrySpawnDominator','P_Galaxy',
    'DomDiff.TThreadCreateNewGame.Execute','DomDiff.TGalaxy.LoadFromBuffer',
    'DomDiff.FormatExtendedAutoPercent',
    'DomDiff.P_SharedScriptVariables','ScriptRuntime.TVarArrayEC.GetVarNE',
    'F_VarSetInt','F_VarGetStr','TBlockParEC.SaveTextFile','F_GetGameUserDirectory',
    'Cfg.UserSettingsRootCell']) then
  begin GeLog('DomDiff: symbols missing; vanilla strength'); Exit; end;
  gGalaxyCell := GeSym('P_Galaxy');
  ok := Hook('DomDiff.Level','F_GalaxyGetEffectiveDifficultyLevel',@HkLevel,gOrigLevel);
  ok := Hook('DomDiff.NextDay','ADDR_TKling_NextDay',@HkNextDay,gOrigNextDay) and ok;
  ok := Hook('DomDiff.KellerHole','F_TShip_OpenKellerMissionHole',@HkKellerHole,gOrigKellerHole) and ok;
  ok := Hook('DomDiff.Spawn','F_TPlanet_TrySpawnDominator',@HkSpawn,gOrigSpawn) and ok;
  ok := Hook('DomDiff.InitBlazer','DomDiff.TKling.InitBlazer',@HkBossBlazer,gOrigBlazer) and ok;
  ok := Hook('DomDiff.InitKeller','DomDiff.TKling.InitKeller',@HkBossKeller,gOrigKeller) and ok;
  ok := Hook('DomDiff.InitTerron','DomDiff.TKling.InitTerron',@HkBossTerron,gOrigTerron) and ok;
  ok := Hook('DomDiff.InitGenerated','DomDiff.TKling.InitGenerated',@HkGenerated,gOrigGenerated) and ok;
  ok := Hook('DomDiff.MiniBossDay','DomDiff.TKling.MiniBossNextDayLogic',@HkMini,gOrigMini) and ok;
  ok := Hook('DomDiff.BlazerDay','DomDiff.TKling.BlazerNextDayLogic',@HkBlazerDay,gOrigBlazerDay) and ok;
  ok := Hook('DomDiff.Improve','DomDiff.TKling.ImproveStandardEquipment',@HkImprove,gOrigImprove) and ok;
  ok := Hook('DomDiff.Skills','TKling.RefreshCombatSkills',@HkSkills,gOrigSkills) and ok;
  ok := Hook('DomDiff.NewGame','DomDiff.TThreadCreateNewGame.Execute',@HkNewGame,gOrigNewGame) and ok;
  gGalaxyLoadedEvent := SolEventId(Api, EV_GALAXY_LOADED);
  ok := Hook('DomDiff.Load','DomDiff.TGalaxy.LoadFromBuffer',@HkLoad,gOrigLoad) and ok;
  gReady := ok;
  ArcadeProgress_SetLifecycleReady(ok);
  Result := ok;
end;
end.
