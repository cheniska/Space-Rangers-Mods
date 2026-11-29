unit faction_spawn;
{ ============================================================================
  faction_spawn -- a ship BORN on a planet of a custom faction is a ship of that faction from its first moment.

  The vanilla planet spawns (TPlanet.BuyRanger / SpawnTransport / BuyPirate / BuyWarrior / BuyFlagship -- the daily rolls of
  TPlanet.NextDay, the script functions BuyRanger/BuyWarrior..., the NextDay port) build a ship of the planet's RACE: a vanilla
  race ship with no script binding. A mod script could only tag it later (ShipJoin + ShipCustomFaction), so for a while the
  ship was a vanilla race ship. These five functions are hooked at their entry: the original runs untouched, then the returned
  ship is handled here when the planet (its own tag, then its star's -- faction_info.TagCandidates) has a registered spawn config:
      1. if another script is currently buying this ship, leave it to that script;
      2. otherwise bind through TScript.BindShip and set the group's initial state (ShipJoin does both);
      3. the binding's StateText := the tag                    -- what ShipCustomFaction sets (the faction of a ship);
      4. CurStanding := the configured standing                -- what ShipStanding sets (default 9);
      5. ordinary equipment receives the faction's configured cosmetic variant;
      6. the ship is queued for the mod script (CustomFactionSpawnPop): items' faction, skin (Chameleon), relation to the player.
  The budget, item statistics, rank, home planet and Warriors list remain vanilla.

  Script functions (registered through script_fns):
      CustomFactionSpawn(tag, group [, standing])   register / update a tag. `group` is the script TGroup the ships join (what
                                                     ShipJoin takes); the registering (running) script owns the bindings. Standing
                                                     0..9, default 9 (Standing_Custom); anything else leaves the ship's own.
      CustomFactionSpawnClear()                     forget all configs
      CustomFactionSpawnPop()                       the oldest ship born since the last pop (0 when none)
  Additive: while no tag is registered every hook is a plain pass-through. The table is process-runtime state (like the alliance
  registry): the mod script registers it every turn, which also refreshes the owning TScript after a load; a config whose script
  is no longer in TGalaxy.Scripts is ignored.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function FactionSpawn_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function FactionSpawn_TestInitialState: LongInt;
{$ENDIF}

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_log, log_logic, gg_syms, gg_types, faction_info, script_fns, spawn_logic, faction_registry, equip_variant;

const
  FSP_GAL_SCRIPTS = $150;    { TGalaxy.Scripts: TList of TScript (the OwnerTrace tool reads the same field) }
  FSP_SCRIPT_GROUPS = $1C;
  FSP_SCRIPT_SHIPS = $20;
  FSP_SCRIPT_STATES = $24;
  FSP_GROUP_INITIAL_STATE = $10;
  FSP_BINDING_GROUP = $08;
  FSP_BINDING_SHIP = $0C;
  FSP_BINDING_STATE = $20;

type
  { EAX=planet, EDX=MoneyPercent -> the new ship }
  TFnBuy       = function(planet: Pointer; money: LongInt): Pointer; register;
  { EAX=planet, EDX=Kind, ECX=MoneyPercent -> the new ship }
  TFnTransport = function(planet: Pointer; kind, money: LongInt): Pointer; register;
  { EAX=TScript, EDX=group index, ECX=ship }
  TFnBind      = procedure(script: Pointer; group: LongInt; ship: Pointer); register;
  TFnIdxOf     = function(list, item: Pointer): LongInt; register;

var
  gLog: PLogChannel = nil;
  gQueue: TShipQueue;
  gBind, gIdxOf, gScriptCurSlot: PtrUInt;
  gOrigRanger, gOrigTransport, gOrigPirate, gOrigWarrior, gOrigFlagship: Pointer;

{ the running TScript: slot -> variable -> TScript (the engine's GScriptCur) }
function CurrentScript: Pointer;
var v: Pointer;
begin
  Result := nil;
  if gScriptCurSlot = 0 then Exit;
  v := PPointer(gScriptCurSlot)^;
  if IsObj(v) then Result := PPointer(v)^;
end;

function CanBindSpawn(existingBinding, ownerScript, runningScript: Pointer): Boolean;
begin
  Result := (existingBinding = nil) and IsObj(ownerScript) and
            ((not IsObj(runningScript)) or (runningScript = ownerScript));
end;

{ the script is still one of the galaxy's scripts (a registration made before a load names a dead object) }
function ScriptAlive(script: Pointer): Boolean;
var gal, list: Pointer;
begin
  Result := False;
  if not IsObj(script) then Exit;
  gal := LiveGalaxy;
  if not IsObj(gal) then Exit;
  list := PPointer(PtrUInt(gal) + FSP_GAL_SCRIPTS)^;
  if not IsObj(list) then Exit;
  Result := TFnIdxOf(Pointer(gIdxOf))(list, script) >= 0;
end;

{ Delphi TList: data pointer at +4, count at +8. These script offsets are
  verified against the current TScript.BindShip / TScriptShip.GetGroup binary. }
function ListAt(list: Pointer; index: LongInt): Pointer;
var count: LongInt; data: Pointer;
begin
  Result := nil;
  if not IsObj(list) then Exit;
  count := PLongInt(PtrUInt(list) + 8)^;
  if (index < 0) or (count < 0) or (count > 100000) or (index >= count) then Exit;
  data := PPointer(PtrUInt(list) + 4)^;
  if not IsObj(data) then Exit;
  Result := PPointer(PtrUInt(data) + PtrUInt(index) * SizeOf(Pointer))^;
end;

function InitialState(script: Pointer; groupIndex: LongInt): Pointer;
var groupObj: Pointer; stateIndex: LongInt;
begin
  Result := nil;
  if not IsObj(script) then Exit;
  groupObj := ListAt(PPointer(PtrUInt(script) + FSP_SCRIPT_GROUPS)^, groupIndex);
  if not IsObj(groupObj) then Exit;
  stateIndex := PLongInt(PtrUInt(groupObj) + FSP_GROUP_INITIAL_STATE)^;
  Result := ListAt(PPointer(PtrUInt(script) + FSP_SCRIPT_STATES)^, stateIndex);
  if not IsObj(Result) then Result := nil;
end;

{ Saves made with the old BindShip-only path contain bindings with State=nil.
  Repair only this script's configured group when it registers again. }
procedure RepairBindings(script: Pointer; groupIndex: LongInt; state: Pointer);
var list, binding, ship: Pointer; i, count, repaired: LongInt;
begin
  if not IsObj(state) then Exit;
  list := PPointer(PtrUInt(script) + FSP_SCRIPT_SHIPS)^;
  if not IsObj(list) then Exit;
  count := PLongInt(PtrUInt(list) + 8)^;
  if (count < 0) or (count > 100000) then Exit;
  repaired := 0;
  for i := 0 to count - 1 do
  begin
    binding := ListAt(list, i);
    if not IsObj(binding) then Continue;
    if PLongInt(PtrUInt(binding) + FSP_BINDING_GROUP)^ <> groupIndex then Continue;
    if PPointer(PtrUInt(binding) + FSP_BINDING_STATE)^ <> nil then Continue;
    ship := PPointer(PtrUInt(binding) + FSP_BINDING_SHIP)^;
    if (not IsObj(ship)) or (ShipScriptObjP(ship)^ <> binding) then Continue;
    PPointer(PtrUInt(binding) + FSP_BINDING_STATE)^ := state;
    Inc(repaired);
  end;
  if repaired > 0 then LogAt(gLog, LV_INFO, 'repaired ' + IntToStr(repaired) + ' old ship bindings with no initial state');
end;

{ handle a ship the original spawn function returned for `planet` }
procedure AfterSpawn(planet, ship: Pointer);
var
  tags: TTagList;
  i, k: LongInt;
  script, binding, state, runningScript: Pointer;
begin
  if FregSpawnCount(GFactions) = 0 then Exit;
  if (not IsObj(planet)) or (not IsObj(ship)) then Exit;
  tags := TagCandidates(planet);
  k := -1;
  for i := 0 to High(tags) do
  begin
    k := FregSpawnFindW(GFactions, tags[i]);
    if k >= 0 then Break;
  end;
  if k < 0 then Exit;
  script := Pointer(GFactions.e[k].script);
  runningScript := CurrentScript;
  if not CanBindSpawn(ShipScriptObjP(ship)^, script, runningScript) then
  begin
    if IsObj(runningScript) and (runningScript <> script) then
      LogOnce(gLog, LV_INFO, 'a ship bought by another script stays with that script');
    Exit;
  end;
  if not ScriptAlive(script) then
  begin
    LogOnce(gLog, LV_INFO, 'the registered script is not in the galaxy any more -> the ship stays vanilla until the script registers again');
    Exit;
  end;
  state := InitialState(script, GFactions.e[k].group);
  if state = nil then
  begin
    LogProblem(gLog, 'spawn group has no initial state -> ship stays vanilla');
    Exit;
  end;
  TFnBind(Pointer(gBind))(script, GFactions.e[k].group, ship);
  binding := ShipScriptObjP(ship)^;
  if not IsObj(binding) then
  begin
    LogProblem(gLog, 'TScript.BindShip left the ship without a script binding');
    Exit;
  end;
  PPointer(PtrUInt(binding) + FSP_BINDING_STATE)^ := state;
  PWideString(ScriptTagP(binding))^ := tags[i];
  if GFactions.e[k].standing >= 0 then ShipStandingP(ship)^ := Byte(GFactions.e[k].standing);
  EquipVariantShip(ship, tags[i]);
  if not QueuePush(gQueue, PtrUInt(ship)) then
    LogProblem(gLog, 'the spawn queue is full (the script does not pop it) -> a ship is not offered to the script');
  LogAt(gLog, LV_INFO, 'ship ' + AnsiString(HexStr(PtrUInt(ship), 8)) + ' born on a planet of ' + AnsiString(tags[i]) + ' -> its faction from the first moment');
end;

procedure Safe(planet, ship: Pointer);
begin
  try
    AfterSpawn(planet, ship);
  except
    LogProblem(gLog, 'exception while handling a spawned ship -> left as the original returned it');
  end;
end;

function HkRanger(planet: Pointer; money: LongInt): Pointer; register;
begin
  Result := TFnBuy(gOrigRanger)(planet, money);
  Safe(planet, Result);
end;

function HkTransport(planet: Pointer; kind, money: LongInt): Pointer; register;
begin
  Result := TFnTransport(gOrigTransport)(planet, kind, money);
  Safe(planet, Result);
end;

function HkPirate(planet: Pointer; money: LongInt): Pointer; register;
begin
  Result := TFnBuy(gOrigPirate)(planet, money);
  Safe(planet, Result);
end;

function HkWarrior(planet: Pointer; money: LongInt): Pointer; register;
begin
  Result := TFnBuy(gOrigWarrior)(planet, money);
  Safe(planet, Result);
end;

function HkFlagship(planet: Pointer; money: LongInt): Pointer; register;
begin
  Result := TFnBuy(gOrigFlagship)(planet, money);
  Safe(planet, Result);
end;

{ ---- script functions ---- }
function Handler_Spawn(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ws: WideString; group, standing, res: LongInt; script, state: Pointer;
begin
  res := -1;
  if argCount >= 2 then
  begin
    SvGetStr(argArray[1], @ws);
    group := SvGet(argArray[2]);
    standing := 9;
    if argCount >= 3 then standing := SvGet(argArray[3]);
    if ws <> '' then
    begin
      script := CurrentScript;
      res := FregSetSpawn(GFactions, PWideChar(ws), Length(ws), group, standing, PtrUInt(script));
      if res >= 0 then
      begin
        state := InitialState(script, group);
        RepairBindings(script, group, state);
      end;
    end;
  end;
  SvSet(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function Handler_SpawnClear(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  FregClearSpawn(GFactions);
  QueueClear(gQueue);
  SvSet(argArray[0], 0);
  Result := LongInt(argArray[0]);
end;

function Handler_SpawnPop(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  SvSetInt(argArray[0], LongInt(QueuePop(gQueue)));
  Result := LongInt(argArray[0]);
end;

{ The initial galaxy's ships are tagged by RScript after generation. Apply the
  same equipment rule there; newly born ships are already handled in AfterSpawn. }
function Handler_EquipVariants(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var tag: WideString; ship: Pointer;
begin
  SvSet(argArray[0], 0);
  if argCount >= 2 then
  begin
    ship := Pointer(SvGet(argArray[1]));
    SvGetStr(argArray[2], @tag);
    if (tag <> '') and IsObj(ship) then
    begin
      if StrLen(PWideChar(tag)) <> Length(tag) then tag := WideString(PWideChar(tag));
      EquipVariantShip(ship, tag);
    end;
  end;
  Result := LongInt(argArray[0]);
end;

function SpawnRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'CustomFactionSpawn',      @Handler_Spawn);
  RegisterScriptFn(registry, 'CustomFactionSpawnClear', @Handler_SpawnClear);
  RegisterScriptFn(registry, 'CustomFactionSpawnPop',   @Handler_SpawnPop);
  RegisterScriptFn(registry, 'CustomFactionEquipVariants', @Handler_EquipVariants);
  Result := 4;
end;

function FactionSpawn_Install: Boolean;
var aR, aT, aP, aW, aF: PtrUInt; ok: Boolean;
begin
  Result := False;
  gLog := LogChannel('FactionSpawn', LOG_FAMILY);
  FregClearSpawn(GFactions);
  QueueClear(gQueue);
  if not GeSymsOk(['F_TPlanet_BuyRanger', 'F_TPlanet_SpawnTransport', 'F_TPlanet_BuyPirate', 'F_TPlanet_BuyWarrior',
                   'F_TPlanet_BuyFlagship', 'TScript.BindShip', 'P_ScriptCur', 'F_TListIndexOf', 'P_Galaxy']) or
     (not GgSymsResolve(['F_TListIndexOf', 'P_Galaxy'])) then
  begin LogProblem(gLog, 'symbols missing -> ships born on a faction planet stay vanilla'); Exit; end;
  aR := GeSym('F_TPlanet_BuyRanger');
  aT := GeSym('F_TPlanet_SpawnTransport');
  aP := GeSym('F_TPlanet_BuyPirate');
  aW := GeSym('F_TPlanet_BuyWarrior');
  aF := GeSym('F_TPlanet_BuyFlagship');
  gBind := GeSym('TScript.BindShip');
  gScriptCurSlot := GeSym('P_ScriptCur');
  gIdxOf := GeSym('F_TListIndexOf');
  ScriptFns_AddRegistrar(@SpawnRegistrar);
  ok := SolHookEntryAuto(Api, 'FactionSpawn.BuyRanger', GE_OWNER, aR, '', @HkRanger, @gOrigRanger) = GH_OK;
  ok := (SolHookEntryAuto(Api, 'FactionSpawn.SpawnTransport', GE_OWNER, aT, '', @HkTransport, @gOrigTransport) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'FactionSpawn.BuyPirate', GE_OWNER, aP, '', @HkPirate, @gOrigPirate) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'FactionSpawn.BuyWarrior', GE_OWNER, aW, '', @HkWarrior, @gOrigWarrior) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'FactionSpawn.BuyFlagship', GE_OWNER, aF, '', @HkFlagship, @gOrigFlagship) = GH_OK) and ok;
  Result := ok;
end;

{$IFDEF GE_TESTHOOKS}
function FactionSpawn_TestInitialState: LongInt;
type
  TMockList = packed record Vmt, Data: Pointer; Count: LongInt; end;
var
  script: array[0..$27] of Byte;
  groupObj: array[0..$13] of Byte;
  stateObj: array[0..$0B] of Byte;
  binding: array[0..$2B] of Byte;
  ship: array[0..$3CF] of Byte;
  groups, states, ships: TMockList;
  groupData, stateData, shipData: array[0..0] of Pointer;
begin
  Result := 0;
  if not CanBindSpawn(nil, @script, nil) then Exit(6);
  if not CanBindSpawn(nil, @script, @script) then Exit(7);
  if CanBindSpawn(@binding, @script, nil) then Exit(8);
  if CanBindSpawn(nil, @script, @binding) then Exit(9);
  FillChar(script, SizeOf(script), 0);
  FillChar(groupObj, SizeOf(groupObj), 0);
  FillChar(binding, SizeOf(binding), 0);
  FillChar(ship, SizeOf(ship), 0);
  groupData[0] := @groupObj;
  stateData[0] := @stateObj;
  shipData[0] := @binding;
  groups.Vmt := nil; groups.Data := @groupData; groups.Count := 1;
  states.Vmt := nil; states.Data := @stateData; states.Count := 1;
  ships.Vmt := nil; ships.Data := @shipData; ships.Count := 1;
  PPointer(PtrUInt(@script) + FSP_SCRIPT_GROUPS)^ := @groups;
  PPointer(PtrUInt(@script) + FSP_SCRIPT_STATES)^ := @states;
  PPointer(PtrUInt(@script) + FSP_SCRIPT_SHIPS)^ := @ships;
  PLongInt(PtrUInt(@groupObj) + FSP_GROUP_INITIAL_STATE)^ := 0;
  if InitialState(@script, 0) <> @stateObj then Exit(1);
  if InitialState(@script, 1) <> nil then Exit(2);
  PLongInt(PtrUInt(@groupObj) + FSP_GROUP_INITIAL_STATE)^ := -1;
  if InitialState(@script, 0) <> nil then Exit(3);
  PLongInt(PtrUInt(@groupObj) + FSP_GROUP_INITIAL_STATE)^ := 0;
  PPointer(PtrUInt(@binding) + FSP_BINDING_SHIP)^ := @ship;
  ShipScriptObjP(@ship)^ := @binding;
  RepairBindings(@script, 0, @stateObj);
  if PPointer(PtrUInt(@binding) + FSP_BINDING_STATE)^ <> @stateObj then Exit(4);
  PPointer(PtrUInt(@binding) + FSP_BINDING_STATE)^ := nil;
  ShipScriptObjP(@ship)^ := nil;
  RepairBindings(@script, 0, @stateObj);
  if PPointer(PtrUInt(@binding) + FSP_BINDING_STATE)^ <> nil then Exit(5);
end;
{$ENDIF}

end.
