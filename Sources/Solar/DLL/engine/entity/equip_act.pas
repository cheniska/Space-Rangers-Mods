unit equip_act;
(* ============================================================================
  equip_act -- the ActCode of CUSTOM EQUIPMENT (DLL\research\equipment_lines_design_2026_10_29.md, M4).

  A definition block CustomEquipment.<Name> may carry an `OnActCode ^{ ... }` child with the parameters OnActCodeTypes / OnActStepTypes -- the
  same shape as the config of an artefact (Artefacts.CustomArtefacts.<Name>), compiled and cached by the game's own TScriptCache. The vanilla
  runner (RunItemConfigActionCode) takes its code only from artefacts and "useless" items, and the ship's event dispatcher calls it only for
  those classes, so a cargo hook or an engine never ran an ActCode. This unit adds both halves for a custom unit:

    * RunEntry -- RunItemConfigActionCode for a registry-backed item: the masks are checked, the item / ship /
      objects / parameter go onto the game's seven script-context stacks, the code runs (RunScriptCode between ScriptSnap and ScriptUnSnap),
      the parameter is read back and the stacks are popped, in the vanilla order. The script sees the unit itself as the item of the context.
    * 32 audited class-check callsites admit custom equipment to the ORIGINAL event paths, including the inventory dispatcher. Its
      mutation/death guards and ordering stay in the game. Only the inventory gate additionally requires EquippedFlag for custom items.
    * The central config runner routes custom definitions to RunEntry. Ordinary items use the original trampoline.
    * EquipItem / UnequipSlot preserve the ship context; only direct equip/unequip calls without a ship resolve placement.
      Other events preserve the vanilla caller context (destruction supplies nil).
    * TEquipment.Destroy adds the config destruction event with the original galaxy/player guards.

  ScriptItem bindings publish their ship and supply ParentCode as in the original. Mask misses are silent. VM snapshot and context
  stacks are restored on exceptions. Old compiled caches are freed after the last active callback, including nested Lang reloads.
  Nothing happens for a definition without OnActCode. Not verified in the game.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function EquipAct_Install: Boolean;
{$ifdef GE_TESTHOOKS}
function EquipAct_SelfTest: LongInt;
{$endif}

implementation

uses Windows, gh_types, gh_client, sol_engine, equip_logic, equip_cfg, equip_ext, equip_owner, equip_slots, lang_reload
{$ifdef GE_TESTHOOKS}, Classes, SysUtils{$endif};

const
  ENT_OFS_SRC = $08;               { TScriptCacheUnit.SourceText }
  ENT_OFS_CODE = $0C;              { Code }
  ENT_OFS_ACTMASK = $10;           { ActionTypeMask: 62-bit set of the event kinds }
  ENT_OFS_STEPMASK = $18;          { StepTypeMask: 12-bit set of the step kinds }
  ITEM_OFS_EQUIPPED = $49;         { TEquipment.EquippedFlag }
  SHIP_OFS_INVENTORY = $3B8;       { TShip.Inventory: TObjectList }
  LIST_OFS_ITEMS = $04;            { TList.FList }
  LIST_OFS_COUNT = $08;            { TList.FCount }
  GAL_OFS_DESTROYING = $1D1;       { TGalaxy.Destroying }
  EVENT_STEP = 0;
  EVENT_ITEM_EQUIP = 44;
  EVENT_ITEM_UNEQUIP = 45;

type
  TItemFn = procedure(item: Pointer); register;
  TListAddFn = function(list, item: Pointer): LongInt; register;
  TListDelFn = procedure(list: Pointer; index: LongInt); register;
  TListGetFn = function(list: Pointer; index: LongInt): Pointer; register;
  TSnapFn = procedure(snap: Pointer); register;
  TRunFn = procedure(ctxName, code, parent: Pointer); register;
  TGetCachedFn = function(cache: Pointer; name: Pointer; config: Pointer): Pointer; register;
  TPlayerFn = function: Pointer; register;
  TConfigActFn = function(item: Pointer; t: Byte; ship, o1, o2: Pointer; param: LongInt): LongInt; register;
  TIsClassFn = function(item, classRef: Pointer): Boolean; register;
  TShipEquipFn = procedure(ship, item: Pointer); register;
  TShipUnequipFn = procedure(ship: Pointer; itemType: Byte; weaponIndex: LongInt); register;
  TDestroyFn = procedure(item: Pointer; flag: ShortInt); register;
  TPublishFn = procedure(script, ship: Pointer); register;

  TEntrySlot = record
    Hash: LongWord;
    Entry: Pointer;
  end;

var
  gOrigEquip, gOrigUnequip: Pointer;
  gOrigClass, gOrigConfig, gOrigDestroy: Pointer;
  gReady: Boolean = False;
  gOwnerContext: Pointer = nil;
  gPublish: TPublishFn;
  gFree: TItemFn;
  gCacheLock: TRTLCriticalSection;
  gDepth: LongInt = 0;
  gRetired: array of Pointer;
  gListAdd: TListAddFn = nil;
  gListDel: TListDelFn = nil;
  gListGet: TListGetFn = nil;
  gSnap, gUnSnap: TSnapFn;
  gRun: TRunFn = nil;
  gGetCached: TGetCachedFn = nil;
  gPlayerFn: TPlayerFn = nil;
  gGalaxyCell: PtrUInt = 0;
  gStack: array[0..6] of PtrUInt;      { the cells of the stacks: item context, info context, ship, object1, object2, param, type }
  gCache: Pointer = nil;               { our TScriptCache (the game creates it on the first compile) }
  gCacheGen: LongInt = -1;
  gSlots: array[0..EQ_MAX_DEFS - 1] of TEntrySlot;
  gSlotCount: LongInt = 0;

const
  ST_ITEM = 0; ST_INFO = 1; ST_SHIP = 2; ST_OBJ1 = 3; ST_OBJ2 = 4; ST_PARAM = 5; ST_TYPE = 6;
  DEL_ORDER: array[0..6] of LongInt = (ST_TYPE, ST_OBJ1, ST_OBJ2, ST_PARAM, ST_SHIP, ST_INFO, ST_ITEM);

function StackList(i: LongInt): Pointer;           { the cell holds the address of the variable that holds the TList }
var v: Pointer;
begin
  Result := nil;
  v := PPointer(gStack[i])^;
  if v <> nil then Result := PPointer(v)^;
end;

procedure DrainRetired;
var cache: Pointer; i: LongInt;
begin
  for i := High(gRetired) downto 0 do
  begin
    cache := gRetired[i];
    gRetired[i] := nil;
    if cache <> nil then gFree(cache);
  end;
  gRetired := nil;
end;

procedure RetireCache;
var cache: Pointer;
begin
  gSlotCount := 0;
  if gCache = nil then Exit;
  cache := gCache;
  if gDepth <> 0 then
  begin
    SetLength(gRetired, Length(gRetired) + 1);
    gRetired[High(gRetired)] := cache;
    gCache := nil;
  end
  else
  begin
    gCache := nil;
    gFree(cache);
  end;
end;

procedure FinishCallback;
begin
  EnterCriticalSection(gCacheLock);
  try
    Dec(gDepth);
    if gDepth = 0 then
    begin
      if gCacheGen = -1 then RetireCache;
      DrainRetired;
    end;
  finally
    LeaveCriticalSection(gCacheLock);
  end;
end;

procedure OnLangReload;
begin
  EnterCriticalSection(gCacheLock);
  try
    EqCfg_Invalidate;
    gCacheGen := -1;
    if gDepth = 0 then RetireCache;
  finally
    LeaveCriticalSection(gCacheLock);
  end;
end;

{ The cache may still be referenced by a running callback after a Lang reload. }
function EntryOf(d: PEqDef): Pointer;
var gen, i: LongInt; hash: LongWord;
begin
  Result := nil;
  gen := EqCfg_Generation;
  if gen <> gCacheGen then
  begin
    RetireCache;
    gCacheGen := gen;
  end;
  if (d = nil) or (not d^.HasAct) or (d^.ConfigBlock = nil) then Exit;
  for i := 0 to gSlotCount - 1 do
    if gSlots[i].Hash = d^.Hash then Exit(gSlots[i].Entry);
  if gSlotCount >= EQ_MAX_DEFS then Exit;
  hash := d^.Hash;
  Result := TGetCachedFn(gGetCached)(@gCache, Pointer(d^.Name), d^.ConfigBlock);
  if (gCacheGen <> gen) or (gSlotCount >= EQ_MAX_DEFS) then Exit;
  gSlots[gSlotCount].Hash := hash;
  gSlots[gSlotCount].Entry := Result;
  Inc(gSlotCount);
end;

function InSet(entry: Pointer; ofs: LongWord; bit: LongInt): Boolean;
begin
  Result := ((PByte(PtrUInt(entry) + ofs + LongWord(bit shr 3))^ shr (bit and 7)) and 1) <> 0;
end;

function AcceptsEvent(entry:Pointer;t:Byte;param:LongInt):Boolean;
begin
  Result:=False;
  if (entry=nil) or (t>61) then Exit;
  if not InSet(entry,ENT_OFS_ACTMASK,t) then Exit;
  if t=EVENT_STEP then begin
    if (param<0) or (param>11) then Exit;
    if not InSet(entry,ENT_OFS_STEPMASK,param) then Exit;
  end;
  Result:=True;
end;

{ RunItemConfigActionCode with registry-based lookup and exception-safe cleanup. }
function RunEntry(item, entry: Pointer; t: Byte; ship, o1, o2: Pointer; param: LongInt): LongInt;
const ITEM_BINDING=$2C; BINDING_SCRIPT=$60; SCRIPT_INIT=$34;
var snap: array[0..2] of LongWord; i, k: LongInt; lp, binding, script, parent: Pointer;
    stacks: array[0..6] of Pointer;
    counts: array[0..6] of LongInt;
  procedure Push(index: LongInt; data: Pointer);
  begin
    gListAdd(stacks[index], data);
  end;
begin
  Result := param;
  if not AcceptsEvent(entry,t,param) then Exit;
  for i := 0 to 6 do
  begin
    stacks[i] := StackList(i);
    if stacks[i] = nil then
    begin
      GeLog('equip_act: nothing to run (the script stacks are not up yet)');
      Exit;
    end;
    counts[i] := PLongInt(PtrUInt(stacks[i]) + LIST_OFS_COUNT)^;
  end;
  try
    Push(ST_ITEM, item);
    Push(ST_INFO, nil);
    Push(ST_TYPE, Pointer(PtrUInt(t)));
    Push(ST_OBJ1, o1);
    Push(ST_OBJ2, o2);
    Push(ST_PARAM, Pointer(PtrUInt(param)));
    Push(ST_SHIP, ship);
    gSnap(@snap[0]);
    try
      parent := nil;
      binding := PPointer(PtrUInt(item)+ITEM_BINDING)^;
      if binding<>nil then
      begin
        script := PPointer(PtrUInt(binding)+BINDING_SCRIPT)^;
        if script<>nil then
        begin
          gPublish(script,ship);
          parent := PPointer(PtrUInt(script)+SCRIPT_INIT)^;
        end;
      end;
      gRun(PPointer(PtrUInt(entry) + ENT_OFS_SRC)^, PPointer(PtrUInt(entry) + ENT_OFS_CODE)^, parent);
    finally gUnSnap(@snap[0]); end;
    lp := stacks[ST_PARAM];
    Result := LongInt(PtrUInt(gListGet(lp, PLongInt(PtrUInt(lp) + LIST_OFS_COUNT)^ - 1)));
  finally
    for i := 0 to 6 do
    begin
      k := DEL_ORDER[i];
      lp := stacks[k];
      while PLongInt(PtrUInt(lp) + LIST_OFS_COUNT)^ > counts[k] do
        gListDel(lp, PLongInt(PtrUInt(lp) + LIST_OFS_COUNT)^ - 1);
    end;
  end;
end;

{ ---- the ship's event dispatcher ---------------------------------------------------------------------------------------- }

function HkActClass(item, classRef: Pointer): Boolean; register;
var d: PEqDef;
begin
  Result := TIsClassFn(gOrigClass)(item,classRef);
  if Result or not gReady then Exit;
  d := EquipDefOf(item);
  Result := (d<>nil) and d^.HasAct;
end;

function HkActiveClass(item, classRef: Pointer): Boolean; register;
begin
  Result := TIsClassFn(gOrigClass)(item,classRef);
  if Result then Exit; { vanilla ActCode semantics stay unchanged }
  Result := HkActClass(item,classRef);
  if Result then Result := PByte(PtrUInt(item)+ITEM_OFS_EQUIPPED)^<>0;
end;

function RunCustomEntry(item,entry:Pointer;d:PEqDef;t:Byte;ship,o1,o2:Pointer;param:LongInt):LongInt;
var placement:TEqPlacement;
begin
  Result:=param;
  { Reject before any owner lookup, including invalid step numbers. }
  if not AcceptsEvent(entry,t,param) then Exit;
  if (t=EVENT_STEP) and (PByte(PtrUInt(item)+ITEM_OFS_EQUIPPED)^=0) then Exit;
  if (t=EVENT_ITEM_EQUIP) or (t=EVENT_ITEM_UNEQUIP) then begin
    if gOwnerContext<>nil then ship:=gOwnerContext
    else if ship=nil then begin
      { A direct item.Equip/Unequip call has no enclosing ship method.
        All other events already carry their authoritative vanilla context:
        e.g. item-info uses the viewing ship and destruction uses nil. }
      EquipPlacementOf(item,d,nil,PPointer(gGalaxyCell)^,gPlayerFn(),placement);
      ship:=placement.Ship;
    end;
  end;
  Result:=RunEntry(item,entry,t,ship,o1,o2,param);
end;

function HkConfigAct(item: Pointer; t: Byte; ship, o1, o2: Pointer; param: LongInt): LongInt; register;
var d: PEqDef; entry: Pointer;
begin
  d := nil;
  if gReady then d := EquipDefOf(item);
  if d=nil then Exit(TConfigActFn(gOrigConfig)(item,t,ship,o1,o2,param));
  if (t=EVENT_STEP) and (PByte(PtrUInt(item)+ITEM_OFS_EQUIPPED)^=0) then Exit(param);
  EnterCriticalSection(gCacheLock);
  Inc(gDepth);
  try
    try
      entry := EntryOf(d);
    finally
      LeaveCriticalSection(gCacheLock);
    end;
    Result := RunCustomEntry(item,entry,d,t,ship,o1,o2,param);
  finally
    FinishCallback;
  end;
end;

{ ---- equip / unequip ---------------------------------------------------------------------------------------------------- }

procedure HkShipEquip(ship, item: Pointer); register;
var saved: Pointer;
begin
  saved := gOwnerContext; gOwnerContext := ship;
  try TShipEquipFn(gOrigEquip)(ship,item);
  finally gOwnerContext := saved; end;
end;

procedure HkShipUnequip(ship: Pointer; itemType: Byte; weaponIndex: LongInt); register;
var saved: Pointer;
begin
  saved := gOwnerContext; gOwnerContext := ship;
  try TShipUnequipFn(gOrigUnequip)(ship,itemType,weaponIndex);
  finally gOwnerContext := saved; end;
end;

procedure HkDestroy(item: Pointer; flag: ShortInt); register;
var g: Pointer;
begin
  try
    if gReady then
    begin
      g := PPointer(gGalaxyCell)^;
      if (g<>nil) and (PByte(PtrUInt(g)+GAL_OFS_DESTROYING)^=0) and
         (gPlayerFn()<>nil) and (EquipDefOf(item)<>nil) then
        HkConfigAct(item,40,nil,nil,nil,0);
    end;
  finally
    TDestroyFn(gOrigDestroy)(item,flag);
  end;
end;

{ ---- install ------------------------------------------------------------------------------------------------------------ }

function EquipAct_Install: Boolean;
var ok: Boolean;
begin
  Result := False;
  if not GeSymsOk([
                   {$I equip_act_syms.inc}
                   'F_IsClass','F_TObjectFree','F_RunItemConfigActionCode','TEquipment.Destroy','TShip.EquipItem','TShip.UnequipSlot','TScript.PublishCurrentShip',
                   'F_GetCachedActionCode', 'F_RunScriptCode', 'F_ScriptSnap',
                   'F_ScriptUnSnap', 'F_TListAdd', 'F_TListDelete', 'F_TListGet', 'F_Player', 'P_Galaxy',
                   'G_ScriptItemContextStackCell', 'G_ScriptItemInfoContextStackCell', 'G_ScriptActionShipStackCell', 'G_ScriptActionObject1StackCell',
                   'G_ScriptActionObject2StackCell', 'G_ScriptActionParamStackCell', 'G_ScriptActionTypeStackCell']) then
  begin GeLog('equip_act: symbols missing -> no ActCode for custom equipment'); Exit; end;
  gListAdd := TListAddFn(Pointer(GeSym('F_TListAdd')));
  gListDel := TListDelFn(Pointer(GeSym('F_TListDelete')));
  gListGet := TListGetFn(Pointer(GeSym('F_TListGet')));
  gSnap := TSnapFn(Pointer(GeSym('F_ScriptSnap')));
  gUnSnap := TSnapFn(Pointer(GeSym('F_ScriptUnSnap')));
  gRun := TRunFn(Pointer(GeSym('F_RunScriptCode')));
  gGetCached := TGetCachedFn(Pointer(GeSym('F_GetCachedActionCode')));
  gPlayerFn := TPlayerFn(Pointer(GeSym('F_Player')));
  gGalaxyCell := GeSym('P_Galaxy');
  gPublish := TPublishFn(Pointer(GeSym('TScript.PublishCurrentShip')));
  gFree := TItemFn(Pointer(GeSym('F_TObjectFree')));
  gStack[ST_ITEM] := GeSym('G_ScriptItemContextStackCell');
  gStack[ST_INFO] := GeSym('G_ScriptItemInfoContextStackCell');
  gStack[ST_SHIP] := GeSym('G_ScriptActionShipStackCell');
  gStack[ST_OBJ1] := GeSym('G_ScriptActionObject1StackCell');
  gStack[ST_OBJ2] := GeSym('G_ScriptActionObject2StackCell');
  gStack[ST_PARAM] := GeSym('G_ScriptActionParamStackCell');
  gStack[ST_TYPE] := GeSym('G_ScriptActionTypeStackCell');
  ok := SolHookEntryAuto(Api, 'EquipAct.Config', GE_OWNER, GeSym('F_RunItemConfigActionCode'), '', @HkConfigAct, @gOrigConfig) = GH_OK;
  ok := (SolHookEntryAuto(Api, 'EquipAct.OwnerEquip', GE_OWNER, GeSym('TShip.EquipItem'), '', @HkShipEquip, @gOrigEquip) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipAct.OwnerUnequip', GE_OWNER, GeSym('TShip.UnequipSlot'), '', @HkShipUnequip, @gOrigUnequip) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipAct.Destroy', GE_OWNER, GeSym('TEquipment.Destroy'), '', @HkDestroy, @gOrigDestroy) = GH_OK) and ok;
  {$I equip_act_sites.inc}
  if ok and not LangReload_Subscribe(@OnLangReload) then
    GeLog('equip_act: Lang reload notification unavailable; cache refreshed on next generation');
  gReady := ok;
  Result := ok;
end;

{$ifdef GE_TESTHOOKS}
{$I equip_act_test.inc}
{$endif}

initialization
  InitializeCriticalSection(gCacheLock);
finalization
  DeleteCriticalSection(gCacheLock);
end.
