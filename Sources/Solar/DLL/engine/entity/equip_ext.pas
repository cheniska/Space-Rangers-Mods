unit equip_ext;
(* ============================================================================
  equip_ext -- CUSTOM EQUIPMENT for the equipment slots (research\equipment_lines_design_2026_10_29.md; milestones M1-M5).

  Classes: the cargo hook, engine, fuel tanks, radar, scanner, repair robot and defense generator (equip_kinds: one generated table of the
  classes; tools\gen_equip_kinds.py also generates the per-class hook glue included below). Weapons, hulls and artefacts are other work.

  A custom unit is an ordinary vanilla item of the class of its slot plus the hash of its definition's name (equip_logic: stored in the item,
  saved, cloned). What a definition is -- tables per level, a name, chances, a GTL range, the manufacturers, a hidden special module with stat
  bonuses, an ActCode -- is read from Lang by equip_cfg: CustomEquipment.<Name> (the rules) and Items.<Block> (the data, laid out like the vanilla
  Items.<Slot> block). The ActCode runs in equip_act.
  Master switch: DLLSettings.Equipment.Enable=1 (default 0: the registry is empty and every hook below takes the vanilla path).

  Storage (per class)
    * the allocation size of the class grows by 8 bytes (vmtInstanceSize, the dword at VMT-$28; SolHookDataPtr verifies the vanilla value
      before the write). No class has subclasses, and an object is allocated by the standard TObject.NewInstance which reads the size at run
      time. The hash lives at the first byte past the vanilla object. This change is made at start, not behind a Lang key (Lang is not loaded
      yet, the objects are created later); it changes no behaviour: nothing reads the field of a vanilla item.
    * SaveToBuffer / LoadFromBuffer of the class and TEquipment.Clone carry the hash (equip_logic: an 8-byte block only for custom items).

  Generation (every hook below takes the vanilla path for an item whose hash is 0 or not in the registry)
    * Init of the class: after the vanilla Init a roll (EqPick: the item's own id; the class, the manufacturer, the context, the galactic
      level, the chances of the definitions) may turn the new item into a custom unit: the hash, the weight (AverageSize ratio), the stats of
      the definition's level tables, the price (CostFactor), the name (Items.<Block>.Name with <Type>, KlingName for a dominator) in
      NameOverride and, when the definition names one, the hidden special module that carries the stat bonuses.
    * the CalculateGenerated* functions of the class answer from the definition's tables for a custom unit. Everything that compares an item
      with "what it should be" (HasStandardStats, hence CanImprove and the Science Base; Improve) therefore works as for a vanilla one.
    * context: TPlanet.GenerateEquipmentOffer (the shop of the player when the buyer is the player, else a catalog of an NPC) and
      TShip.CreateAndEquip<Slot> (a new NPC ship) set it for the Init inside them; any other creation is EQ_CTX_OTHER.

  Micromodules: a unit takes only the modules that name it (Equipments=<class>,<DefName>); an ordinary item takes no module that names a unit.
  Texts: while the game builds a text of a unit (info, broken messages, condition) every Items.<Slot>.<key> read goes to Items.<Block>.<key>
  when that key exists. The pick-up gate (CanCargoHookHandleItem) refuses everything for a ship whose hook is a NoPickup unit.

  Script functions (SolEquipSetDef works only with DLLSettings.Equipment.Enable=1):
    SolEquipIs(item, name)      -> 1 when the item is a unit of the definition `name` (a CustomEquipment block name), else 0
    SolEquipDef(item)           -> the hash of the item's definition, 0 otherwise
    SolEquipSetDef(item, name)  -> the hash, -1 (off/invalid), or -2 (unsafe conversion).
      The same definition is an exact no-op. A new definition can be assigned only to an unequipped vanilla item without a special module.
      Clearing an existing custom identity or changing it in place is rejected: stats/bonuses cannot be silently left behind.
  Diagnostics: SolHook.log, tags EQX_* (one GeLogNum per event, the first EQX_MAX_LOG) and EQC_LOADED.
  Not verified in the game.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses equip_logic;

function EquipExt_Install: Boolean;

{ the definition of an item of a unit class; nil for a vanilla item, an unknown hash, any other object }
function EquipDefOf(item: Pointer): PEqDef;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, script_fns, equip_cfg, equip_kinds, equip_owner, equip_slots, equip_variant, faction_info;

const
  EQX_MAX_LOG = 12;
  { layout facts (source: aItem.pas @size / @offset; checked in IDA on the Init of every class) }
  VMT_OFS_INSTANCE_SIZE = $28;     { vmtInstanceSize = VMT - $28 (standard Delphi VMT) }
  ITEM_OFS_ID = $08;               { TItem.Id }
  ITEM_OFS_WEIGHT = $18;           { TItem.Weight }
  ITEM_OFS_OWNER = $1C;            { TItem.OwnerId }
  ITEM_OFS_COST = $20;             { TItem.Cost }
  ITEM_OFS_NAME = $24;             { TItem.NameOverride: WideString }
  ITEM_OFS_SPECIAL = $54;          { TEquipment.SpecialModuleIndex: Integer (index + 1, 0 = none) }
  ITEM_OFS_EQUIPPED = $49;         { TEquipment.EquippedFlag }
  ITEM_OFS_LEVEL = $60;            { TechLevel: Byte (every class) }
  OWNER_DOMINATOR = 5;             { TOwnerId.owner_dominator }
  GAL_OFS_TECH = $F0;              { TGalaxy.TechLevel (the GTL): Byte }
  SHIP_OFS_CARGOHOOK = $110;       { TShip.EquipmentCache.CargoHook ($F8 + $18); TShip.GetCargoHook is mov eax,[eax+110h] }
  TPL_STRIDE = 292;                { SizeOf(micromodule template) in G_ItemDB }
  TPL_OFS_CUSTOM_TYPES = $F0;      { template.AllowedCustomWeaponTypes: WideString, the tokens "<Name>" of Equipments= that are no vanilla type }
  { TBufEC }
  BUF_OFS_SIZE = $04;              { DataSize }
  BUF_OFS_POS = $0C;               { Position }
  BUF_OFS_DATA = $10;              { Data }

type
  TSaveFn = procedure(item, buf: Pointer); register;
  TLoadFn = procedure(item, buf, galaxy: Pointer); register;
  TCloneFn = function(item: Pointer): Pointer; register;
  TAddInt32Fn = procedure(buf: Pointer; v: LongInt); register;
  TInitFn = procedure(item: Pointer; weight: LongInt; level: Byte; owner: Byte); register;
  TIntFn = function(item: Pointer): LongInt; register;
  TSingleFn = function(item: Pointer): Single; register;
  TOfferFn = function(planet, ship: Pointer; itemType: Byte): Pointer; register;
  TCreateFn = function(ship: Pointer; weight: LongInt; level: Byte; owner: Byte): Pointer; register;
  TPlayerFn = function: Pointer; register;
  TCompatFn = function(moduleIndex: LongInt; item: Pointer): Boolean; register;
  TApplyFn = procedure(moduleIndex: LongInt; item: Pointer); register;
  TRemoveFn = procedure(item: Pointer); register;
  TCanHandleFn = function(item, ship: Pointer): Boolean; register;
  TLocFn = procedure(path, res: Pointer); register;
  TInfoFn = procedure(item, colorTag, ship, res: Pointer); register;
  TText1Fn = procedure(item, res: Pointer); register;
  TCondFn = procedure(item: Pointer; prefix: Byte; res: Pointer); register;
  TFreeCostFn = function(weight: LongWord; level: Byte; owner: Byte): LongInt; register;

  { one unit class: its runtime state (the static facts are in equip_kinds) }
  TKind = record
    Vmt: PtrUInt;
    NewSize: LongWord;             { the new allocation size }
    Ready: Boolean;
    OrigSave, OrigLoad, OrigInit, OrigInfo, OrigCreate, OrigCost: Pointer;
    OrigStat: array[0..EQ_STATS - 1] of Pointer;   { the CalculateGenerated* functions in the order of the class's stat table }
  end;

var
  gK: array[0..EQ_KINDS - 1] of TKind;
  gOrigClone, gOrigOffer: Pointer;
  gOrigCompat, gOrigApply, gOrigRemove, gOrigCan, gOrigLoc, gOrigBattle, gOrigBrokenUse, gOrigForce, gOrigCond: Pointer;
  gAddInt32: TAddInt32Fn = nil;
  gPlayerFn: TPlayerFn = nil;
  gFreeDefGenCost: TFreeCostFn = nil;
  gGalaxyCell: PtrUInt = 0;
  gItemDBCell: PtrUInt = 0;
  gItemDBCountCell: PtrUInt = 0;
  gSizeOk: Boolean = False;        { the allocation size changes are in effect: only then may the hash fields be touched }
  gCtx: LongInt = EQ_CTX_OTHER;
  gRedirect: PEqDef = nil;         { while a text of THIS unit is built: Items.<Slot>.* is read from Items.<Block>.* }
  gLogged: LongInt = 0;

procedure Note(const tag: AnsiString; a, b: LongInt);
begin
  if gLogged >= EQX_MAX_LOG then Exit;
  Inc(gLogged);
  GeLogNum('EquipExt', tag, a, b);
end;

{ ---- identity of an item ---------------------------------------------------------------------------------------------- }

{ the unit class of a readable object (exactly one of the classes), else -1 }
function KindOf(item: Pointer): LongInt;
var v: PtrUInt; k: LongInt;
begin
  Result := -1;
  if (not gSizeOk) or (PtrUInt(item) <= $10000) or IsBadReadPtr(item, 4) then Exit;
  v := PPtrUInt(item)^;
  for k := 0 to EQ_KINDS - 1 do
    if gK[k].Ready and (v = gK[k].Vmt) then Exit(k);
end;

function HashPtr(item: Pointer; k: LongInt): PLongWord; inline;
begin
  Result := PLongWord(PtrUInt(item) + KindTab[k].Size);
end;

{ the definition of an object known to be of class k; nil for a vanilla item / an unknown hash }
function DefOfKind(item: Pointer; k: LongInt): PEqDef;
var h: LongWord;
begin
  Result := nil;
  if not gSizeOk then Exit;
  h := HashPtr(item, k)^;
  if h = 0 then Exit;
  Result := EqCfg_Find(h);
  if (Result <> nil) and (Result^.Kind <> k) then Result := nil;
end;

function EquipDefOf(item: Pointer): PEqDef;
var k: LongInt;
begin
  Result := nil;
  k := KindOf(item);
  if k >= 0 then Result := DefOfKind(item, k);
end;

function LevelOf(item: Pointer): LongInt;
begin
  Result := EqLevel(PByte(PtrUInt(item) + ITEM_OFS_LEVEL)^);
end;

function GalaxyLevel: LongInt;
var g: Pointer;
begin
  Result := 1;
  if gGalaxyCell = 0 then Exit;
  g := PPointer(gGalaxyCell)^;
  if g <> nil then Result := PByte(PtrUInt(g) + GAL_OFS_TECH)^;
end;

{ ---- the generated stats of the classes ------------------------------------------------------------------------------- }

{ the CalculateGeneratedX function number si of class k, for an item that may be a unit }
function StatInt(k, si: LongInt; item: Pointer): LongInt;
var d: PEqDef;
begin
  d := DefOfKind(item, k);
  if d = nil then Result := TIntFn(gK[k].OrigStat[si])(item) else Result := Round(d^.Stat[si][LevelOf(item)]);
end;

function StatSingle(k, si: LongInt; item: Pointer): Single;
var d: PEqDef;
begin
  d := DefOfKind(item, k);
  if d = nil then Result := TSingleFn(gK[k].OrigStat[si])(item) else Result := d^.Stat[si][LevelOf(item)];
end;

{ the vanilla price of an item of this class, weight and level (the original), scaled by the definition's CostFactor }
function CostOf(item: Pointer; k: LongInt): LongInt;
var d: PEqDef;
begin
  Result := TIntFn(gK[k].OrigCost)(item);
  d := DefOfKind(item, k);
  if d <> nil then Result := EqScaleCost(Result, d^.CostPercent);
end;

{ ---- turning a fresh item into a unit --------------------------------------------------------------------------------- }

procedure PutStat(item: Pointer; const sd: TStatDesc; v: Double);
var p: PtrUInt;
begin
  p := PtrUInt(item) + PtrUInt(sd.Ofs);
  case sd.Typ of
    stInt32: PLongInt(p)^ := Round(v);
    stByte: PByte(p)^ := Byte(Round(v));
    stInt8: PShortInt(p)^ := ShortInt(Round(v));
    stSingle: PSingle(p)^ := v;
  end;
end;

procedure ApplyDef(item: Pointer; d: PEqDef; level, owner: Byte);
var k, lv, i, cost: LongInt; nm: WideString; wp: PLongInt;
begin
  k := d^.Kind;
  lv := EqLevel(level);
  HashPtr(item, k)^ := d^.Hash;
  wp := PLongInt(PtrUInt(item) + ITEM_OFS_WEIGHT);
  wp^ := EqScaleWeight(wp^, d^.AverageSize, EqCfg_Ensure^.BaseSize[k]);
  for i := 0 to KindTab[k].StatCount - 1 do
    PutStat(item, KindTab[k].Stats[i], d^.Stat[i][lv]);
  if KindTab[k].FuelOfs >= 0 then                        { the fuel tanks are filled up when they are made }
    PLongInt(PtrUInt(item) + PtrUInt(KindTab[k].FuelOfs))^ := Round(d^.Stat[0][lv]);
  if gK[k].OrigCost <> nil then cost := CostOf(item, k)
  else cost := EqScaleCost(gFreeDefGenCost(LongWord(wp^), lv, owner), d^.CostPercent);   { the defense generator has no cost method }
  PLongInt(PtrUInt(item) + ITEM_OFS_COST)^ := cost;
  nm := EqCfg_ItemName(d, lv, owner = OWNER_DOMINATOR);
  if nm <> '' then PWideString(PtrUInt(item) + ITEM_OFS_NAME)^ := nm;
  { the hidden carrier of the stat bonuses: the game's own function, so the weight / price / flags follow its rules (the original, not our
    hook: our hook would take the unit's name away) }
  if (d^.SpecialIndex >= 0) and (PLongInt(PtrUInt(item) + ITEM_OFS_SPECIAL)^ = 0) then
    TApplyFn(gOrigApply)(d^.SpecialIndex, item);
end;

procedure RollInit(k: LongInt; item: Pointer; level, owner: Byte);
var reg: PEqRegistry; i: LongInt;
begin
  if not gSizeOk then Exit;
  HashPtr(item, k)^ := 0;
  reg := EqCfg_Ensure;
  if reg^.Count = 0 then Exit;
  i := EqPick(reg^, k, owner, gCtx, GalaxyLevel, PLongWord(PtrUInt(item) + ITEM_OFS_ID)^);
  if i < 0 then Exit;
  ApplyDef(item, @reg^.Defs[i], level, owner);
  Note('EQX_GEN', LongInt(reg^.Defs[i].Hash), gCtx);
end;

{ the context of the Init inside the shop / the NPC ship creation }
function HkOffer(planet, ship: Pointer; itemType: Byte): Pointer; register;
type TFreeFn = procedure(obj: Pointer); register;
var saved, attempt: LongInt; isPlayerShop: Boolean; rejected: Pointer;
begin
  saved := gCtx;
  isPlayerShop := (ship <> nil) and (ship = gPlayerFn());
  if isPlayerShop then gCtx := EQ_CTX_SHOP else gCtx := EQ_CTX_NPC;
  try
    Result := nil;
    for attempt := 1 to 3 do
    begin
      Result := TOfferFn(gOrigOffer)(planet, ship, itemType);
      if Result = nil then Break;
      try
        if EquipDefOf(Result) = nil then EquipVariantOffer(planet, Result);
        if not isPlayerShop or EquipVariantAcceptShopOffer(planet, Result) then Break;
      except
        rejected := Result;
        Result := nil;
        TFreeFn(Pointer(GeSym('F_TObjectFree')))(rejected);
        raise;
      end;
      rejected := Result;
      Result := nil;
      TFreeFn(Pointer(GeSym('F_TObjectFree')))(rejected);
    end;
  finally gCtx := saved; end;
end;

function CreateCall(k: LongInt; ship: Pointer; weight: LongInt; level: Byte; owner: Byte): Pointer;
var saved: LongInt;
begin
  saved := gCtx;
  gCtx := EQ_CTX_NPC;
  try
    Result := TCreateFn(gK[k].OrigCreate)(ship, weight, level, owner);
  finally gCtx := saved; end;
end;

{ ---- micromodule compatibility ---------------------------------------------------------------------------------------- }

{ the Equipments= tokens of template i that are not vanilla item types, or '' }
function TemplateMark(moduleIndex: LongInt): WideString;
var arr: Pointer; p: Pointer;
begin
  Result := '';
  if (gItemDBCell = 0) or (gItemDBCountCell = 0) then Exit;
  arr := PPointer(gItemDBCell)^;
  if (arr = nil) or (moduleIndex < 0) or (moduleIndex >= PLongInt(gItemDBCountCell)^) then Exit;
  p := PPointer(PtrUInt(arr) + PtrUInt(moduleIndex) * TPL_STRIDE + TPL_OFS_CUSTOM_TYPES)^;
  if p <> nil then Result := WideString(PWideChar(p));
end;

{ A unit takes only the micromodules that name it (Equipments=<class>,<Name>); an ordinary item of a unit class takes no module that names a unit. }
function HkCompat(moduleIndex: LongInt; item: Pointer): Boolean; register;
var d: PEqDef; r: PEqRegistry; s: WideString; i, k: LongInt;
begin
  Result := TCompatFn(gOrigCompat)(moduleIndex, item);
  if not Result then Exit;
  k := KindOf(item);
  if k < 0 then Exit;
  r := EqCfg_Ensure;
  if r^.Count = 0 then Exit;
  s := TemplateMark(moduleIndex);
  d := DefOfKind(item, k);
  if d <> nil then
    Result := (s <> '') and (Pos('<' + d^.Name + '>', s) > 0)
  else
    for i := 0 to r^.Count - 1 do
      if Pos('<' + r^.Defs[i].Name + '>', s) > 0 then Result := False;
end;

{ A special module gives the item its own name (vanilla GetDisplayName prefers NameOverride): the unit's name goes while the module is on. }
procedure HkApplySpecial(moduleIndex: LongInt; item: Pointer); register;
begin
  TApplyFn(gOrigApply)(moduleIndex, item);
  if EquipDefOf(item) <> nil then PWideString(PtrUInt(item) + ITEM_OFS_NAME)^ := '';
end;

procedure HkRemoveSpecial(item: Pointer); register;
var d: PEqDef; had: Boolean; nm: WideString;
begin
  d := EquipDefOf(item);
  had := (d <> nil) and (PLongInt(PtrUInt(item) + ITEM_OFS_SPECIAL)^ <> 0);
  TRemoveFn(gOrigRemove)(item);
  if had then
  begin
    nm := EqCfg_ItemName(d, LevelOf(item), PByte(PtrUInt(item) + ITEM_OFS_OWNER)^ = OWNER_DOMINATOR);
    if nm <> '' then PWideString(PtrUInt(item) + ITEM_OFS_NAME)^ := nm;
  end;
end;

{ ---- the pick-up gate ------------------------------------------------------------------------------------------------- }

{ CanCargoHookHandleItem is the one predicate behind every pick-up into the hold: a unit with NoPickup takes nothing in. }
function HkCanHandle(item, ship: Pointer): Boolean; register;
var h: Pointer; d: PEqDef;
begin
  if gSizeOk and (PtrUInt(ship) > $10000) then
  begin
    h := PPointer(PtrUInt(ship) + SHIP_OFS_CARGOHOOK)^;
    d := EquipDefOf(h);
    if (d <> nil) and d^.NoPickup then Exit(False);
  end;
  Result := TCanHandleFn(gOrigCan)(item, ship);
end;

{ ---- texts of a unit: Items.<Slot>.<key> is read from Items.<Block>.<key> while the game builds the text of THAT unit ---------- }

procedure HkLocText(path, res: Pointer); register;
var s, np, pfx: WideString;
begin
  if gRedirect <> nil then
  begin
    s := WideString(PWideChar(path));
    pfx := KindTab[gRedirect^.Kind].Prefix;
    if Copy(s, 1, Length(pfx)) = pfx then
    begin
      np := 'Items.' + gRedirect^.Block + '.' + Copy(s, Length(pfx) + 1, Length(s));
      if LangGetStr(np) <> nil then
      begin
        TLocFn(gOrigLoc)(Pointer(np), res);
        Exit;
      end;
    end;
  end;
  TLocFn(gOrigLoc)(path, res);
end;

procedure InfoCall(k: LongInt; item, colorTag, ship, res: Pointer);
var saved: PEqDef;
begin
  saved := gRedirect;
  gRedirect := EquipDefOf(item);
  try TInfoFn(gK[k].OrigInfo)(item, colorTag, ship, res);
  finally gRedirect := saved; end;
end;

procedure HkBrokenBattle(item, res: Pointer); register;
var saved: PEqDef;
begin
  saved := gRedirect;
  gRedirect := EquipDefOf(item);
  try TText1Fn(gOrigBattle)(item, res);
  finally gRedirect := saved; end;
end;

procedure HkBrokenUse(item, res: Pointer); register;
var saved: PEqDef;
begin
  saved := gRedirect;
  gRedirect := EquipDefOf(item);
  try TText1Fn(gOrigBrokenUse)(item, res);
  finally gRedirect := saved; end;
end;

procedure HkBrokenForce(item, res: Pointer); register;
var saved: PEqDef;
begin
  saved := gRedirect;
  gRedirect := EquipDefOf(item);
  try TText1Fn(gOrigForce)(item, res);
  finally gRedirect := saved; end;
end;

procedure HkCondition(item: Pointer; prefix: Byte; res: Pointer); register;
var saved: PEqDef;
begin
  saved := gRedirect;
  gRedirect := EquipDefOf(item);
  try TCondFn(gOrigCond)(item, prefix, res);
  finally gRedirect := saved; end;
end;

{ ---- save / load / clone ---------------------------------------------------------------------------------------------- }

procedure AfterSave(k: LongInt; item, buf: Pointer);
var h: LongWord;
begin
  if not gSizeOk then Exit;
  h := HashPtr(item, k)^;
  if h = 0 then Exit;                                    { a vanilla item: the bytes are exactly the vanilla ones }
  gAddInt32(buf, LongInt(EQX_MAGIC));
  gAddInt32(buf, LongInt(h));
  Note('EQX_SAVE', LongInt(h), k);
end;

procedure AfterLoad(k: LongInt; item, buf: Pointer);
var data: PByte; size, pos, n: LongInt; h: LongWord;
begin
  if not gSizeOk then Exit;
  HashPtr(item, k)^ := 0;
  size := PLongInt(PtrUInt(buf) + BUF_OFS_SIZE)^;
  pos := PLongInt(PtrUInt(buf) + BUF_OFS_POS)^;
  data := PPointer(PtrUInt(buf) + BUF_OFS_DATA)^;
  n := EqxPeek(data, size, pos, h);
  if n > 0 then
  begin
    PLongInt(PtrUInt(buf) + BUF_OFS_POS)^ := pos + n;    { consume the block }
    HashPtr(item, k)^ := h;
    Note('EQX_LOAD', LongInt(h), n);
  end;
end;

function HkClone(item: Pointer): Pointer; register;
var res: Pointer; k, k2: LongInt;
begin
  res := TCloneFn(gOrigClone)(item);
  k := KindOf(item);
  if k >= 0 then
  begin
    k2 := KindOf(res);
    if (k2 = k) and (HashPtr(item, k)^ <> 0) then
    begin
      HashPtr(res, k)^ := HashPtr(item, k)^;
      Note('EQX_CLONE', LongInt(HashPtr(item, k)^), k);
    end;
  end;
  Result := res;
end;

{ ---- the per-class glue (GENERATED by tools\gen_equip_kinds.py): the hooks of every class and their install ---------------------- }

{$I equip_kinds_wrap.inc}
{$I equip_kinds_install.inc}
{$I equip_kinds_syms.inc}

{ ---- script functions ------------------------------------------------------------------------------------------------- }

function Handler_Def(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ret: LongInt; k: LongInt; item: Pointer;
begin
  ret := 0;
  if argCount >= 1 then
  begin
    item := Pointer(SvGetFlt(argArray[1]));
    k := KindOf(item);
    if k >= 0 then ret := LongInt(HashPtr(item, k)^);
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

function Handler_SetDef(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ret, k: LongInt; item: Pointer; nm: WideString; d: PEqDef;
begin
  ret := -1;
  if argCount >= 2 then
  begin
    item := Pointer(SvGetFlt(argArray[1]));
    nm := '';
    SvGetStr(argArray[2], @nm);
    k := KindOf(item);
    if (k >= 0) and (LangRoot <> nil) and (LangGetInt('DLLSettings.Equipment.Enable', 0) <> 0) then
    begin
      if nm = '' then
      begin
        { Clearing only identity would leave custom stats and a hidden bonus
          on an apparently vanilla item. No lossy conversion is performed. }
        if HashPtr(item,k)^=0 then ret:=0 else ret:=-2;
      end
      else
      begin
        d := EqCfg_Find(EqNameHash(nm));
        if (d <> nil) and (d^.Kind = k) then
        begin
          if HashPtr(item,k)^=d^.Hash then ret:=LongInt(d^.Hash)
          else if (HashPtr(item,k)^<>0) or
            (PByte(PtrUInt(item)+ITEM_OFS_EQUIPPED)^<>0) or
            (PLongInt(PtrUInt(item)+ITEM_OFS_SPECIAL)^<>0) then ret:=-2
          else
          begin
            ApplyDef(item,d,PByte(PtrUInt(item)+ITEM_OFS_LEVEL)^,PByte(PtrUInt(item)+ITEM_OFS_OWNER)^);
            ret:=LongInt(d^.Hash);
            Note('EQX_SET',ret,0);
          end;
        end;
      end;
    end;
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

{ SolEquipIs(item, name) -> 1 when the item is a unit of the definition `name`, else 0 }
function Handler_Is(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ret, k: LongInt; nm: WideString; item: Pointer;
begin
  ret := 0;
  if argCount >= 2 then
  begin
    nm := '';
    SvGetStr(argArray[2], @nm);
    item := Pointer(SvGetFlt(argArray[1]));
    k := KindOf(item);
    if (k >= 0) and (nm <> '') and (HashPtr(item, k)^ <> 0) and (HashPtr(item, k)^ = EqNameHash(nm)) then ret := 1;
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

function Handler_Owner(argArray:PPointer;argCount:LongInt;ctx:Pointer):LongInt;register;
var item,owner:Pointer;d:PEqDef;
begin
  owner:=nil;
  if argCount>=1 then
  begin
    item:=Pointer(SvGetFlt(argArray[1]));d:=EquipDefOf(item);
    if d<>nil then owner:=EquipOwnerOf(item,nil,PPointer(gGalaxyCell)^,gPlayerFn());
  end;
  SvSetInt(argArray[0],LongInt(owner));Result:=LongInt(argArray[0]);
end;

function Handler_Installed(argArray:PPointer;argCount:LongInt;ctx:Pointer):LongInt;register;
var item:Pointer;p:TEqPlacement;ret:LongInt;
begin
  ret:=0;
  if argCount>=1 then
  begin
    item:=Pointer(SvGetFlt(argArray[1]));
    if EquipPlacementOf(item,EquipDefOf(item),nil,PPointer(gGalaxyCell)^,gPlayerFn(),p) then
      ret:=Ord(p.Installed);
  end;
  SvSet(argArray[0],ret);Result:=LongInt(argArray[0]);
end;

{ SolEquipShopOffer(planet, itemType) -> a vanilla generated shop item, or 0.
  The caller owns the item and must put a nonzero result into a shop. The
  existing shop-offer hook applies the planet's configured faction variants. }
function Handler_ShopOffer(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var planet, item: Pointer; itemType: LongInt;
begin
  item := nil;
  if (argCount >= 2) and (gOrigOffer <> nil) and (gPlayerFn <> nil) then
  begin
    planet := Pointer(SvGetFlt(argArray[1]));
    itemType := SvGetFlt(argArray[2]);
    if IsObj(planet) and (itemType >= 42) and (itemType <= 50) and
       (gPlayerFn() <> nil) then
      item := HkOffer(planet, gPlayerFn(), Byte(itemType));
  end;
  SvSetInt(argArray[0], LongInt(item));
  Result := LongInt(argArray[0]);
end;

function EquipExtRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolEquipDef', @Handler_Def);
  RegisterScriptFn(registry, 'SolEquipSetDef', @Handler_SetDef);
  RegisterScriptFn(registry, 'SolEquipIs', @Handler_Is);
  RegisterScriptFn(registry, 'SolEquipOwner', @Handler_Owner);
  RegisterScriptFn(registry, 'SolEquipInstalled', @Handler_Installed);
  RegisterScriptFn(registry, 'SolEquipShopOffer', @Handler_ShopOffer);
  Result := 6;
end;

{ ---- install ----------------------------------------------------------------------------------------------------------- }

const
  VMT_SYMS: array[0..EQ_KINDS - 1] of AnsiString = ('VMT_TCargoHook', 'VMT_TEngine', 'VMT_TFuelTanks', 'VMT_TRadar', 'VMT_TScaner',
                                                    'VMT_TRepairRobot', 'VMT_TDefGenerator');

function EquipExt_Install: Boolean;
var cell: PtrUInt; ok: Boolean; k: LongInt;
begin
  Result := False;
  if not GeSymsOk(KIND_SYMS) then begin GeLog('equip_ext: class symbols missing -> no custom equipment'); Exit; end;
  if not GeSymsOk(['TEquipment.Clone', 'TBufEC.AddInt32', 'CalculateGeneratedDefGeneratorCost', 'TPlanet.GenerateEquipmentOffer', 'P_Galaxy', 'F_Player', 'F_TObjectFree',
                   'TBlockParEC.FindBlockByPath', 'TBlockParEC.GetBlockCount', 'TBlockParEC.GetBlockByIndex', 'TBlockParEC.GetBlockNameByIndex',
                   'IsBonusCompatibleWithEquipment', 'ApplySpecialMicroModule', 'RemoveSpecialMicroModule', 'CanCargoHookHandleItem',
                   'G_ItemDB', 'G_ItemDBCount', 'F_nd_localized_text', 'TEquipment.GetBrokenInBattleText',
                   'TEquipment.GetBrokenInUseText', 'TEquipment.GetBrokenByForceText', 'TEquipment.GetConditionText']) then
  begin GeLog('equip_ext: symbols missing -> no custom equipment'); Exit; end;
  FillChar(gK, SizeOf(gK), 0);
  for k := 0 to EQ_KINDS - 1 do
  begin
    gK[k].Vmt := GeSym(VMT_SYMS[k]);
    gK[k].NewSize := KindTab[k].Size + 8;
    cell := gK[k].Vmt - VMT_OFS_INSTANCE_SIZE;
    if PLongWord(cell)^ <> KindTab[k].Size then
    begin GeLogNum('EquipExt', 'EQX_BADSIZE', LongInt(PLongWord(cell)^), LongInt(KindTab[k].Size)); Exit; end;
  end;
  gAddInt32 := TAddInt32Fn(Pointer(GeSym('TBufEC.AddInt32')));
  gFreeDefGenCost := TFreeCostFn(Pointer(GeSym('CalculateGeneratedDefGeneratorCost')));
  gPlayerFn := TPlayerFn(Pointer(GeSym('F_Player')));
  gGalaxyCell := GeSym('P_Galaxy');
  gItemDBCell := GeSym('G_ItemDB');
  gItemDBCountCell := GeSym('G_ItemDBCount');
  ScriptFns_AddRegistrar(@EquipExtRegistrar);
  { the allocation sizes FIRST: the hooks below touch the new fields only when this succeeded (gSizeOk) }
  for k := 0 to EQ_KINDS - 1 do
  begin
    cell := gK[k].Vmt - VMT_OFS_INSTANCE_SIZE;
    if SolHookDataPtr(Api, 'EquipExt.InstanceSize.' + VMT_SYMS[k], GE_OWNER, cell, KindTab[k].Size, Pointer(gK[k].NewSize)) <> GH_OK then
    begin GeLog('equip_ext: an allocation size was not changed -> off'); Exit; end;
    gK[k].Ready := True;
  end;
  gSizeOk := True;
  ok := True;
  for k := 0 to EQ_KINDS - 1 do
    ok := InstallKindHooks(k) and ok;
  { shared }
  ok := (SolHookEntryAuto(Api, 'EquipExt.Clone', GE_OWNER, GeSym('TEquipment.Clone'), '', @HkClone, @gOrigClone) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.ShopOffer', GE_OWNER, GeSym('TPlanet.GenerateEquipmentOffer'), '', @HkOffer, @gOrigOffer) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.Compat', GE_OWNER, GeSym('IsBonusCompatibleWithEquipment'), '', @HkCompat, @gOrigCompat) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.ApplySpecial', GE_OWNER, GeSym('ApplySpecialMicroModule'), '', @HkApplySpecial, @gOrigApply) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.RemoveSpecial', GE_OWNER, GeSym('RemoveSpecialMicroModule'), '', @HkRemoveSpecial, @gOrigRemove) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.CanHandle', GE_OWNER, GeSym('CanCargoHookHandleItem'), '', @HkCanHandle, @gOrigCan) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.LocText', GE_OWNER, GeSym('F_nd_localized_text'), '', @HkLocText, @gOrigLoc) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.BrokenBattle', GE_OWNER, GeSym('TEquipment.GetBrokenInBattleText'), '', @HkBrokenBattle, @gOrigBattle) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.BrokenUse', GE_OWNER, GeSym('TEquipment.GetBrokenInUseText'), '', @HkBrokenUse, @gOrigBrokenUse) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.BrokenForce', GE_OWNER, GeSym('TEquipment.GetBrokenByForceText'), '', @HkBrokenForce, @gOrigForce) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'EquipExt.Condition', GE_OWNER, GeSym('TEquipment.GetConditionText'), '', @HkCondition, @gOrigCond) = GH_OK) and ok;
  if not ok then
  begin
    { a half-installed set must not run: Save without Load would write blocks nobody reads }
    gSizeOk := False;
    GeLog('equip_ext: a hook was not installed -> custom equipment is off (objects stay 8 bytes larger)');
    Exit;
  end;
  Result := True;
end;

end.
