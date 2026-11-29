unit equip_variant;
{ Variants retain the native item class and save format. Per-slot statistics may
  be overridden on the item; shot visuals use a private copy of TWeaponInfo. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function EquipVariantName(item: Pointer): WideString;
procedure EquipVariantJump(item: Pointer; out gatePath, effectPath: WideString);
procedure EquipVariantOffer(planet, item: Pointer);
procedure EquipVariantShop(planet: Pointer);
procedure EquipVariantShip(ship: Pointer; const tag: WideString);
function EquipVariantAcceptShopOffer(planet, item: Pointer): Boolean;
function EquipVariant_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function EquipVariant_TestFactionList: LongInt;
function EquipVariant_TestWeaponRules: LongInt;
{$ENDIF}

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, equip_logic,
     faction_info, faction_logic, gg_types, lang_reload;

const
  ITEM_TYPE_OFS = $0C;
  ITEM_ID_OFS = $08;
  ITEM_NAME_OFS = $24;
  ITEM_CONFIG_OFS = $38;
  ITEM_FACTION_OFS = $3C;
  ITEM_SPECIAL_OFS = $54;
  ITEM_SCRIPT_OFS = $2C;
  ITEM_WEIGHT_OFS = $18;
  ITEM_COST_OFS = $20;
  PLANET_SHOP_OFS = $110;
  LIST_ITEMS_OFS = $04;
  LIST_COUNT_OFS = $08;
  PLAYER_PLANET_OFS = $1C;
  SHIP_INVENTORY_OFS = $3B8;
  { aItem.pas: THull.TechLevel=$64; other utility equipment TechLevel=$60 }
  HULL_LEVEL_OFS = $64;
  EQUIP_LEVEL_OFS = $60;
  ITEM_HULL = 42;
  ITEM_FUEL = 43;
  ITEM_ENGINE = 44;
  ITEM_RADAR = 45;
  ITEM_SCANER = 46;
  ITEM_REPAIR = 47;
  ITEM_HOOK = 48;
  ITEM_DEF = 49;
  ITEM_WEAPON_FIRST = 50;
  ITEM_WEAPON_LAST = 67;
  WEAPON_RANGE_OFS = $64;
  WEAPON_MIN_DAMAGE_OFS = $68;
  WEAPON_MAX_DAMAGE_OFS = $6C;
  WEAPON_AMMO_OFS = $78;
  WEAPON_AMMO_CAP_OFS = $7C;
  { aItem.pas: per-class fields. Hull Weight is cargo capacity. }
  HULL_ARMOR_OFS = $65;
  FUEL_AMOUNT_OFS = $64;
  FUEL_CAPACITY_OFS = $68;
  ENGINE_SPEED_OFS = $64;
  ENGINE_JUMP_RANGE_OFS = $68;
  RADAR_RANGE_OFS = $64;
  SCAN_POWER_OFS = $61;
  REPAIR_POINTS_OFS = $61;
  HOOK_PICKUP_OFS = $64;
  HOOK_RANGE_OFS = $68;
  HOOK_MIN_SPEED_OFS = $6C;
  HOOK_MAX_SPEED_OFS = $70;
  DEF_DAMAGE_FACTOR_OFS = $64;
  WEAPON_INFO_SIZE = $78;
  WEAPON_INFO_PRIMARY_SE_OFS = $60;
  WEAPON_INFO_PALETTE_OFS = $6C;
  VARIANT_PREFIX: WideString = 'SolVar_';

type
  TFindResourceFn = function(root, path: Pointer): Pointer; register;
  TBitmapFn = procedure(item, res: Pointer); register;
  TPlayerFn = function: Pointer; register;
  TWeaponInfoFn = function(item: Pointer): Pointer; register;
  TWeaponVisual = record
    Marker, PrimarySE: WideString;
    Original, ConfigRoot: Pointer;
    Revision: LongWord;
    Data: array[0..WEAPON_INFO_SIZE - 1] of Byte;
  end;
  TWeaponVisualRule = record
    Marker: WideString;
    Graph, Palette, VisualIndex: LongInt;
    HasGraph, HasPalette: Boolean;
  end;
  PWeaponVisualRule = ^TWeaponVisualRule;
  TWeaponVisualRules = array of TWeaponVisualRule;

var
  gCacheCell, gFindResource, gPlayer: PtrUInt;
  gOrigBitmap, gOrigHullBitmap, gOrigName, gOrigHullName: Pointer;
  gOrigPlanetOpen: Pointer;
  gOrigWeaponName, gOrigWeaponShortName, gOrigWeaponBitmap: Pointer;
  gOrigWeaponInfo: Pointer;
  gShopListDelete: PtrUInt;
  gFreeShopItem: PtrUInt;
  gWeaponVisuals: array[0..255] of TWeaponVisual;
  gWeaponVisualCount: LongInt;
  gWeaponRules: array[ITEM_WEAPON_FIRST..ITEM_WEAPON_LAST, 1..8] of TWeaponVisualRules;
  gWeaponRulesRoot: Pointer;
  gWeaponRulesRevision: LongWord;
  gWeaponRulesSubscribed, gWeaponRulesReady, gWeaponRulesUsable, gWeaponRulesEnabled: Boolean;
  gWeaponRulesLock: TRTLCriticalSection;

type
  TPlanetOpenFn = procedure(form: Pointer); register;
  TListDeleteFn = procedure(list: Pointer; index: LongInt); register;
  TObjectFreeFn = procedure(obj: Pointer); register;

function ResourceExists(const path: WideString): Boolean;
var cell, root: Pointer;
begin
  Result := False;
  if (gCacheCell = 0) or (gFindResource = 0) then Exit;
  cell := PPointer(gCacheCell)^;
  if cell = nil then Exit;
  root := PPointer(cell)^;
  if root = nil then Exit;
  Result := TFindResourceFn(Pointer(gFindResource))(root, Pointer(path)) <> nil;
end;

function HasImageKey(const base: WideString): Boolean;
var i: LongInt;
const suffixes: array[0..2] of WideString = ('a', 'i', 's');
begin
  Result := False;
  for i := 0 to 2 do
    if not ResourceExists('Bm.Items.' + base + suffixes[i]) or
       not ResourceExists('Bm.Items.2' + base + suffixes[i]) then Exit;
  Result := True;
end;

function IsVariantMarker(item: Pointer): Boolean;
var cfg: PWideString;
begin
  Result := False;
  if item = nil then Exit;
  cfg := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS);
  Result := (Length(cfg^) >= Length(VARIANT_PREFIX)) and
    CompareMem(Pointer(cfg^), Pointer(VARIANT_PREFIX), Length(VARIANT_PREFIX) * SizeOf(WideChar));
end;

function Param(blk: Pointer; const key: WideString): WideString;
var p: Pointer;
begin
  p := BlkGetStr(blk, key);
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;

function FactionListed(const names, tag: WideString): Boolean;
var first, last: LongInt;
begin
  Result := False;
  if (names = '') or (tag = '') then Exit;
  first := 1;
  while first <= Length(names) do
  begin
    last := first;
    while (last <= Length(names)) and (names[last] <> ',') do Inc(last);
    if Trim(Copy(names, first, last - first)) = tag then Exit(True);
    first := last + 1;
  end;
end;

{ Market membership is shared by all definitions of a faction group. Legacy
  per-definition PlanetFactions still works when no market rule is present. }
function MarketSlot(const tag, slot: WideString): Pointer;
var root, market, group, factions: Pointer; i, j: LongInt; name, groupName: WideString;
begin
  Result := nil;
  if (tag = '') or (slot = '') then Exit;
  root := MainDataBlock('Data.Equipment.Markets');
  for i := 0 to BlkCount(root) - 1 do
  begin
    market := BlkChild(root, i);
    groupName := Param(market, 'Group');
    if groupName = '' then Continue;
    group := MainDataBlock('Data.Equipment.Groups.' + groupName);
    factions := MainDataBlock('Data.Equipment.Groups.' + groupName + '.Factions');
    if (group = nil) or (factions = nil) then Continue;
    for j := 0 to 31 do
      if Param(factions, GeIntToWS(j)) = tag then
      begin
        name := BlkChildName(root, i);
        Exit(MainDataBlock('Data.Equipment.Markets.' + name + '.' + slot));
      end;
  end;
end;

function PlanetOwnsVariant(blk, market: Pointer; const name, tag: WideString): Boolean;
var owners: WideString;
begin
  owners := Param(blk, 'PlanetFactions');
  if owners <> '' then Exit(FactionListed(owners, tag));
  owners := Param(blk, 'PlanetFaction');
  if owners <> '' then Exit(owners = tag); { existing single-owner configs }
  Result := (market <> nil) and FactionListed(Param(market, 'Definitions'), name);
end;

{ The planet's own landable faction takes precedence over its star's faction.
  Both use the same CanBeLanded rule as landing and the planet UI. }
function ShopFaction(planet: Pointer): WideString;
var tag, star: Pointer;
begin
  Result := '';
  if not IsObj(planet) then Exit;
  tag := PlanetTagP(planet)^;
  if TagCanBeLanded(tag) then Exit(TagText(tag));
  { A planet explicitly tagged by another mod must not inherit the star's
    market merely because that planet tag is not landable. }
  if TagText(tag) <> '' then Exit;
  star := PlanetStarP(planet)^;
  if not IsObj(star) then Exit;
  tag := StarTagP(star)^;
  if TagCanBeLanded(tag) then Result := TagText(tag);
end;

function SlotOf(item: Pointer): WideString;
begin
  Result := '';
  if item = nil then Exit;
  case PByte(PtrUInt(item) + ITEM_TYPE_OFS)^ of
    ITEM_HULL: Result := 'Hull';
    ITEM_FUEL: Result := 'FuelTanks';
    ITEM_ENGINE: Result := 'Engine';
    ITEM_RADAR: Result := 'Radar';
    ITEM_SCANER: Result := 'Scaner';
    ITEM_REPAIR: Result := 'RepairRobot';
    ITEM_HOOK: Result := 'CargoHook';
    ITEM_DEF: Result := 'DefGenerator';
    ITEM_WEAPON_FIRST..ITEM_WEAPON_LAST: Result := 'Weapon';
  end;
end;

function LevelOf(item: Pointer): LongInt;
begin
  if PByte(PtrUInt(item) + ITEM_TYPE_OFS)^ = ITEM_HULL then
    Result := PByte(PtrUInt(item) + HULL_LEVEL_OFS)^
  else
    Result := PByte(PtrUInt(item) + EQUIP_LEVEL_OFS)^;
end;

function VariantKeyOf(item: Pointer): WideString;
var cfg, suffix: WideString;
begin
  Result := '';
  if not IsVariantMarker(item) then Exit;
  cfg := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^;
  suffix := '_' + GeIntToWS(LevelOf(item));
  if (Length(cfg) <= Length(VARIANT_PREFIX) + Length(suffix)) or
     (Copy(cfg, Length(cfg) - Length(suffix) + 1, Length(suffix)) <> suffix) then Exit;
  Result := Copy(cfg, Length(VARIANT_PREFIX) + 1,
                 Length(cfg) - Length(VARIANT_PREFIX) - Length(suffix));
end;

{ A variant's identity and graphic key are <definition>_<level>. Thus no hidden
  special bonus is needed, and one definition covers the eight vanilla levels. }
function DefinitionOf(item: Pointer): Pointer;
var root, blk: Pointer; i, lv: LongInt; name, cfg, slot: WideString;
begin
  Result := nil;
  slot := SlotOf(item);
  if (item = nil) or (slot = '') or
     (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0) then Exit;
  cfg := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^;
  if cfg = '' then Exit;
  lv := LevelOf(item);
  if (lv < 1) or (lv > 8) then Exit;
  root := LangBlock('VariantEquipment');
  for i := 0 to BlkCount(root) - 1 do
  begin
    blk := BlkChild(root, i);
    name := BlkChildName(root, i);
    if (blk <> nil) and (VARIANT_PREFIX + name + '_' + GeIntToWS(lv) = cfg) and
       (Param(blk, 'Slot') = slot) and
       ((slot <> 'Weapon') or
        (BlkGetInt(blk, 'BaseWeapon', 0) = PByte(PtrUInt(item) + ITEM_TYPE_OFS)^ - ITEM_WEAPON_FIRST + 1)) then Exit(blk);
  end;
end;

function EquipVariantName(item: Pointer): WideString;
var blk: Pointer; lv: LongInt;
begin
  Result := '';
  blk := DefinitionOf(item);
  if blk = nil then Exit;
  lv := LevelOf(item);
  Result := Param(blk, 'Name.' + GeIntToWS(lv));
  if Result = '' then Result := Param(blk, 'Name');
end;

{ Item fields are saved by the game's ordinary equipment serializers. Missing keys
  retain generated values. Apply only at the first conversion to avoid stacking. }
function VariantStat(blk: Pointer; const key: WideString; level: LongInt;
                    out value: LongInt): Boolean;
var setting: WideString;
begin
  setting := key + '.' + GeIntToWS(level);
  Result := BlkTryGetInt(blk, setting, value) or BlkTryGetInt(blk, key, value);
end;

{ Apply absolute values once, on first assignment of the SolVar marker. Keys
  are shared across slots; unsupported keys are ignored for that item type. }
procedure ApplyVariantStats(item, blk: Pointer);
var n, oldCap, oldAmount, level, itemType: LongInt;
    minSpeed, maxSpeed: Single;
begin
  level := LevelOf(item);
  itemType := PByte(PtrUInt(item) + ITEM_TYPE_OFS)^;
  if VariantStat(blk, 'Weight', level, n) and (n > 0) then
    PLongInt(PtrUInt(item) + ITEM_WEIGHT_OFS)^ := n;
  if VariantStat(blk, 'Cost', level, n) and (n >= 0) then
    PLongInt(PtrUInt(item) + ITEM_COST_OFS)^ := n;
  case itemType of
    ITEM_HULL:
      if VariantStat(blk, 'Armor', level, n) and (n >= 0) and (n <= 127) then
        PShortInt(PtrUInt(item) + HULL_ARMOR_OFS)^ := n;
    ITEM_FUEL:
      if VariantStat(blk, 'Capacity', level, n) and (n >= 1) and (n <= 255) then
      begin
        oldCap := PByte(PtrUInt(item) + FUEL_CAPACITY_OFS)^;
        oldAmount := PLongInt(PtrUInt(item) + FUEL_AMOUNT_OFS)^;
        PByte(PtrUInt(item) + FUEL_CAPACITY_OFS)^ := n;
        if oldCap > 0 then
          PLongInt(PtrUInt(item) + FUEL_AMOUNT_OFS)^ :=
            (Int64(oldAmount) * n + oldCap div 2) div oldCap;
      end;
    ITEM_ENGINE:
      begin
        if VariantStat(blk, 'Speed', level, n) and (n > 0) then
          PLongInt(PtrUInt(item) + ENGINE_SPEED_OFS)^ := n;
        if VariantStat(blk, 'JumpRange', level, n) and (n >= 0) and (n <= 127) then
          PShortInt(PtrUInt(item) + ENGINE_JUMP_RANGE_OFS)^ := n;
      end;
    ITEM_RADAR:
      if VariantStat(blk, 'Range', level, n) and (n > 0) then
        PLongInt(PtrUInt(item) + RADAR_RANGE_OFS)^ := n;
    ITEM_SCANER:
      if VariantStat(blk, 'ScanPower', level, n) and (n >= 0) and (n <= 127) then
        PShortInt(PtrUInt(item) + SCAN_POWER_OFS)^ := n;
    ITEM_REPAIR:
      if VariantStat(blk, 'RepairPoints', level, n) and (n >= 0) and (n <= 255) then
        PByte(PtrUInt(item) + REPAIR_POINTS_OFS)^ := n;
    ITEM_HOOK:
      begin
        if VariantStat(blk, 'PickupPower', level, n) and (n > 0) then
          PLongInt(PtrUInt(item) + HOOK_PICKUP_OFS)^ := n;
        if VariantStat(blk, 'Range', level, n) and (n > 0) then
          PLongInt(PtrUInt(item) + HOOK_RANGE_OFS)^ := n;
        minSpeed := PSingle(PtrUInt(item) + HOOK_MIN_SPEED_OFS)^;
        maxSpeed := PSingle(PtrUInt(item) + HOOK_MAX_SPEED_OFS)^;
        if VariantStat(blk, 'MinPullSpeed100', level, n) and (n > 0) then
          minSpeed := n * 0.01;
        if VariantStat(blk, 'MaxPullSpeed100', level, n) and (n > 0) then
          maxSpeed := n * 0.01;
        if minSpeed <= maxSpeed then
        begin
          PSingle(PtrUInt(item) + HOOK_MIN_SPEED_OFS)^ := minSpeed;
          PSingle(PtrUInt(item) + HOOK_MAX_SPEED_OFS)^ := maxSpeed;
        end;
      end;
    ITEM_DEF:
      if VariantStat(blk, 'AbsorptionPercent', level, n) and
         (n >= 0) and (n <= 100) then
        PSingle(PtrUInt(item) + DEF_DAMAGE_FACTOR_OFS)^ := (100 - n) * 0.01;
    ITEM_WEAPON_FIRST..ITEM_WEAPON_LAST:
      begin
        if VariantStat(blk, 'MinDamage', level, n) and (n >= 0) then
          PLongInt(PtrUInt(item) + WEAPON_MIN_DAMAGE_OFS)^ := n;
        if VariantStat(blk, 'MaxDamage', level, n) and (n >= 0) then
          PLongInt(PtrUInt(item) + WEAPON_MAX_DAMAGE_OFS)^ := n;
        if VariantStat(blk, 'Range', level, n) and (n > 0) then
          PLongInt(PtrUInt(item) + WEAPON_RANGE_OFS)^ := n;
        oldCap := PLongInt(PtrUInt(item) + WEAPON_AMMO_CAP_OFS)^;
        if (oldCap > 0) and VariantStat(blk, 'AmmoCapacity', level, n) and (n > 0) then
        begin
          oldAmount := PLongInt(PtrUInt(item) + WEAPON_AMMO_OFS)^;
          PLongInt(PtrUInt(item) + WEAPON_AMMO_CAP_OFS)^ := n;
          PLongInt(PtrUInt(item) + WEAPON_AMMO_OFS)^ :=
            (Int64(oldAmount) * n + oldCap div 2) div oldCap;
        end;
      end;
  end;
end;

procedure EquipVariantJump(item: Pointer; out gatePath, effectPath: WideString);
var blk: Pointer;
begin
  gatePath := '';
  effectPath := '';
  blk := DefinitionOf(item);
  if blk = nil then Exit;
  gatePath := Param(blk, 'HyperJumpVisual');
  effectPath := Param(blk, 'HyperJumpEffect');
end;

procedure EquipVariantForTag(const tag: WideString; item: Pointer);
var root, blk, chosen, market: Pointer; i, lv, chance, roll, part: LongInt;
    slot, name, itemFaction: WideString; id: LongWord;
begin
  if (tag = '') or (item = nil) or
     (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0) then Exit;
  slot := SlotOf(item);
  if slot = '' then Exit;
  market := MarketSlot(tag, slot);
  { Keep every existing special item and any other mod's graphic assignment. }
  if PLongInt(PtrUInt(item) + ITEM_SPECIAL_OFS)^ <> 0 then Exit;
  itemFaction := PWideString(PtrUInt(item) + ITEM_FACTION_OFS)^;
  if (itemFaction <> '') and (itemFaction <> tag) then Exit;
  if IsVariantMarker(item) then
  begin
    blk := DefinitionOf(item);
    if (blk <> nil) and PlanetOwnsVariant(blk, market, VariantKeyOf(item), tag) then
      PWideString(PtrUInt(item) + ITEM_FACTION_OFS)^ := tag;
    Exit;
  end;
  if PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ <> '' then Exit;
  lv := LevelOf(item);
  if (lv < 1) or (lv > 8) then Exit;
  root := LangBlock('VariantEquipment');
  chosen := nil;
  id := PLongWord(PtrUInt(item) + ITEM_ID_OFS)^;
  { Entries for one faction/slot are cumulative probabilities. The item id
    supplies a stable roll without consuming the game's random stream. }
  roll := Trunc(EqRoll(id) * 10000);
  chance := 0;
  for i := 0 to BlkCount(root) - 1 do
  begin
    blk := BlkChild(root, i);
    name := BlkChildName(root, i);
    if (blk = nil) or (Param(blk, 'Slot') <> slot) or
       not PlanetOwnsVariant(blk, market, name, tag) then Continue;
    if (slot = 'Weapon') and
       (BlkGetInt(blk, 'BaseWeapon', 0) <> PByte(PtrUInt(item) + ITEM_TYPE_OFS)^ - ITEM_WEAPON_FIRST + 1) then Continue;
    if (Param(blk, 'Name.' + GeIntToWS(lv)) = '') and
       (Param(blk, 'Name') = '') then Continue;
    { BitmapCall uses the vanilla icon until all six variant images exist. }
    part := BlkGetInt(blk, 'Chance', 0);
    if part < 0 then part := 0;
    if part > 100 then part := 100;
    chance := chance + part * 100;
    if (roll < chance) and (chosen = nil) then chosen := blk;
  end;
  if chosen = nil then Exit;
  name := BlkChildName(root, 0);
  for i := 0 to BlkCount(root) - 1 do
    if BlkChild(root, i) = chosen then
    begin name := BlkChildName(root, i); Break; end;
  if name = '' then Exit;
  PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ := VARIANT_PREFIX + name + '_' + GeIntToWS(lv);
  ApplyVariantStats(item, chosen);
  { GetOwnerConfigName prefers CustomFaction over the vanilla numeric OwnerId.
    Keep OwnerId and stats intact; the custom tag supplies the right emblem. }
  PWideString(PtrUInt(item) + ITEM_FACTION_OFS)^ := tag;
end;

procedure EquipVariantOffer(planet, item: Pointer);
begin
  EquipVariantForTag(ShopFaction(planet), item);
end;

function EquipVariantAcceptShopOffer(planet, item: Pointer): Boolean;
var slot, tag, key: WideString; market: Pointer;
begin
  Result := True;
  if (item = nil) or (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0) then Exit;
  if PPointer(PtrUInt(item) + ITEM_SCRIPT_OFS)^ <> nil then Exit;
  slot := SlotOf(item);
  tag := ShopFaction(planet);
  market := MarketSlot(tag, slot);
  if (market = nil) or (Param(market, 'Mode') <> 'LocalOnly') then Exit;
  key := VariantKeyOf(item);
  Result := (key <> '') and (DefinitionOf(item) <> nil) and
            FactionListed(Param(market, 'Definitions'), key);
end;

{ Spawned faction ships use the same faction variants as their planet's shop. }
procedure EquipVariantShip(ship: Pointer; const tag: WideString);
var inventory, items, item: Pointer; i, count: LongInt;
begin
  if not IsObj(ship) or (tag = '') or
     (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0) then Exit;
  inventory := PPointer(PtrUInt(ship) + SHIP_INVENTORY_OFS)^;
  if not IsObj(inventory) then Exit;
  count := PLongInt(PtrUInt(inventory) + LIST_COUNT_OFS)^;
  items := PPointer(PtrUInt(inventory) + LIST_ITEMS_OFS)^;
  if (count <= 0) or (items = nil) then Exit;
  for i := 0 to count - 1 do
  begin
    item := PPointer(PtrUInt(items) + PtrUInt(i) * SizeOf(Pointer))^;
    if (item <> nil) and (PPointer(PtrUInt(item) + ITEM_SCRIPT_OFS)^ = nil) then
      EquipVariantForTag(tag, item);
  end;
end;

{ Initial equipment stock is created before scripts assign CustomFaction.
  Mark its ordinary, unscripted items when the player first opens the shop;
  LocalOnly also removes offers outside the configured line. }
procedure EquipVariantShop(planet: Pointer);
var shop, items, item: Pointer; i, count: LongInt; tag: WideString;
begin
  tag := ShopFaction(planet);
  if (tag = '') or
     (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0) then Exit;
  shop := PPointer(PtrUInt(planet) + PLANET_SHOP_OFS)^;
  if shop = nil then Exit;
  count := PLongInt(PtrUInt(shop) + LIST_COUNT_OFS)^;
  items := PPointer(PtrUInt(shop) + LIST_ITEMS_OFS)^;
  if (count <= 0) or (items = nil) then Exit;
  for i := count - 1 downto 0 do
  begin
    items := PPointer(PtrUInt(shop) + LIST_ITEMS_OFS)^;
    if items = nil then Break;
    item := PPointer(PtrUInt(items) + PtrUInt(i) * SizeOf(Pointer))^;
    if (item <> nil) and (PPointer(PtrUInt(item) + ITEM_SCRIPT_OFS)^ = nil) then
    begin
      EquipVariantForTag(tag, item);
      if (gShopListDelete <> 0) and not EquipVariantAcceptShopOffer(planet, item) then
      begin
        TListDeleteFn(Pointer(gShopListDelete))(shop, i);
        TObjectFreeFn(Pointer(gFreeShopItem))(item);
      end;
    end;
  end;
end;

{ TfPlanet.OnOpen builds TemporaryShopSlots before the government screen opens.
  Assign the planet's variants while its stock is still in EquipmentShop. }
procedure HkPlanetOpen(form: Pointer); register;
var player: Pointer;
begin
  player := TPlayerFn(Pointer(gPlayer))();
  if player <> nil then
    EquipVariantShop(PPointer(PtrUInt(player) + PLAYER_PLANET_OFS)^);
  TPlanetOpenFn(gOrigPlanetOpen)(form);
end;

{$IFDEF GE_TESTHOOKS}
function EquipVariant_TestFactionList: LongInt;
const
  Owners = 'SubFactionAgillCanBeLandedFixedStanding,' +
           'SubFactionIntelCanBeLandedFixedStanding,' +
           'SubFactionMediumCanBeLandedFixedStanding,' +
           'SubFactionMensolCanBeLandedFixedStanding,' +
           'SubFactionStrongCanBeLandedFixedStanding';
var item: array[0..ITEM_CONFIG_OFS + SizeOf(Pointer) - 1] of Byte;
    marker: WideString;
begin
  Result := 1;
  if not FactionListed(Owners, 'SubFactionAgillCanBeLandedFixedStanding') then Exit;
  Result := 2;
  if not FactionListed(Owners, 'SubFactionStrongCanBeLandedFixedStanding') then Exit;
  Result := 3;
  if FactionListed(Owners, 'SubFactionStrongCanBeLandedFixedStandingExtra') then Exit;
  Result := 4;
  if FactionListed(Owners, 'SubFaction') then Exit;
  Result := 5;
  if not FactionListed(' SubFactionAgillCanBeLandedFixedStanding , SubFactionStrongCanBeLandedFixedStanding ',
                       'SubFactionStrongCanBeLandedFixedStanding') then Exit;
  FillChar(item, SizeOf(item), 0);
  Result := 6;
  if IsVariantMarker(@item) then Exit;
  marker := 'SolVar';
  PPointer(@item[ITEM_CONFIG_OFS])^ := Pointer(marker);
  Result := 7;
  if IsVariantMarker(@item) then Exit;
  marker := 'SolVar_Test_4';
  PPointer(@item[ITEM_CONFIG_OFS])^ := Pointer(marker);
  Result := 8;
  if not IsVariantMarker(@item) then Exit;
  Result := 0;
end;
{$ENDIF}

{ Use NameOverride only for the duration of the game's name builder. This
  preserves locale changes, the native MM suffix and acrin name priority. }
procedure NameCall(item, res, original: Pointer);
var saved, variantName: WideString;
begin
  if (item <> nil) and (PLongInt(PtrUInt(item) + ITEM_SPECIAL_OFS)^ = 0) and
     (PWideString(PtrUInt(item) + ITEM_NAME_OFS)^ = '') then
  begin
    variantName := EquipVariantName(item);
    if variantName <> '' then
    begin
      saved := PWideString(PtrUInt(item) + ITEM_NAME_OFS)^;
      PWideString(PtrUInt(item) + ITEM_NAME_OFS)^ := variantName;
      try TBitmapFn(original)(item, res);
      finally PWideString(PtrUInt(item) + ITEM_NAME_OFS)^ := saved; end;
      Exit;
    end;
  end;
  TBitmapFn(original)(item, res);
end;

procedure HkName(item, res: Pointer); register;
begin NameCall(item, res, gOrigName); end;

procedure HkHullName(item, res: Pointer); register;
begin NameCall(item, res, gOrigHullName); end;

procedure HkWeaponName(item, res: Pointer); register;
begin NameCall(item, res, gOrigWeaponName); end;

procedure HkWeaponShortName(item, res: Pointer); register;
begin NameCall(item, res, gOrigWeaponShortName); end;

{ A variant that later receives an acrin uses the original acrin icon. The
  graphic key is hidden only while the vanilla bitmap-name method runs. }
procedure BitmapCall(item, res, original: Pointer);
var saved, number, base: WideString; blk: Pointer; graphic: LongInt;
begin
  if IsVariantMarker(item) and (SlotOf(item) = 'Weapon') and
     (PLongInt(PtrUInt(item) + ITEM_SPECIAL_OFS)^ = 0) then
  begin
    blk := DefinitionOf(item);
    if (blk <> nil) and VariantStat(blk, 'GraphicNumber', LevelOf(item), graphic) then
    begin
      if (graphic >= 1) and (graphic <= 18) then
      begin
        number := GeIntToWS(graphic);
        if graphic < 10 then number := '0' + number;
        base := 'W' + number;
        if HasImageKey(base) then
        begin
          { The caller requests a/i/s and 1x/2x independently. Keep its
            native suffix, replace only the source weapon family number. }
          saved := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^;
          PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ := '';
          try TBitmapFn(original)(item, res);
          finally PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ := saved; end;
          saved := PWideString(res)^;
          graphic := Pos('W', saved);
          if (graphic > 0) and (graphic + 2 <= Length(saved)) then
            PWideString(res)^ := Copy(saved, 1, graphic) + number +
                                Copy(saved, graphic + 3, MaxInt);
          Exit;
        end;
      end;
    end;
  end;
  if IsVariantMarker(item) and
     ((PLongInt(PtrUInt(item) + ITEM_SPECIAL_OFS)^ <> 0) or
      (DefinitionOf(item) = nil) or
      not HasImageKey(PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^)) then
  begin
    saved := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^;
    PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ := '';
    try TBitmapFn(original)(item, res);
    finally PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^ := saved; end;
  end
  else TBitmapFn(original)(item, res);
end;

procedure HkBitmap(item, res: Pointer); register;
begin BitmapCall(item, res, gOrigBitmap); end;

procedure HkHullBitmap(item, res: Pointer); register;
begin BitmapCall(item, res, gOrigHullBitmap); end;

procedure HkWeaponBitmap(item, res: Pointer); register;
begin BitmapCall(item, res, gOrigWeaponBitmap); end;

{ The vanilla weapon table is shared by all items. Never patch it: the copy is
  stable for the process lifetime and selected only for a marked weapon. }
function LookupWeaponVisualLegacy(item, original: Pointer): Pointer;
var blk, configRoot: Pointer; marker: WideString; i, shotGraph, palette: LongInt;
    visual: ^TWeaponVisual; hasGraph, hasPalette: Boolean;
begin
  Result := original;
  if LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) = 0 then Exit;
  configRoot := LangBlock('VariantEquipment');
  marker := PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^;
  visual := nil;
  for i := 0 to gWeaponVisualCount - 1 do
    if gWeaponVisuals[i].Marker = marker then
    begin visual := @gWeaponVisuals[i]; Break; end;
  if visual = nil then
  begin
    blk := DefinitionOf(item);
    if (blk = nil) or (Param(blk, 'Slot') <> 'Weapon') or
       (gWeaponVisualCount >= Length(gWeaponVisuals)) then Exit;
    hasGraph := VariantStat(blk, 'ShotGraph', LevelOf(item), shotGraph);
    hasPalette := VariantStat(blk, 'ShotPalette', LevelOf(item), palette);
    if not hasGraph and not hasPalette then Exit;
    visual := @gWeaponVisuals[gWeaponVisualCount];
    Inc(gWeaponVisualCount);
    visual^.Marker := marker;
  end;
  if (visual^.Original <> Result) or (visual^.ConfigRoot <> configRoot) then
  begin
    blk := DefinitionOf(item);
    if blk = nil then Exit;
    visual^.Original := Result;
    visual^.ConfigRoot := configRoot;
    visual^.Revision := 0;
    Move(Result^, visual^.Data[0], WEAPON_INFO_SIZE);
    if VariantStat(blk, 'ShotGraph', LevelOf(item), shotGraph) then
    begin
      if (shotGraph >= 0) and (shotGraph <= 17) then
      begin
        visual^.PrimarySE := 'Weapon.' + GeIntToWS(shotGraph);
        PPointer(@visual^.Data[WEAPON_INFO_PRIMARY_SE_OFS])^ := Pointer(visual^.PrimarySE);
      end;
    end;
    if VariantStat(blk, 'ShotPalette', LevelOf(item), palette) then
    begin
      if (palette >= 0) and (palette <= 255) then
        PLongInt(@visual^.Data[WEAPON_INFO_PALETTE_OFS])^ := palette;
    end;
  end;
  Result := @visual^.Data[0];
end;

procedure InvalidateWeaponRules;
begin
  EnterCriticalSection(gWeaponRulesLock);
  try
    gWeaponRulesReady := False;
  finally
    LeaveCriticalSection(gWeaponRulesLock);
  end;
end;

procedure BuildWeaponRules(root: Pointer);
var blocks, blk: Pointer; i, level, kind, n: LongInt;
    name: WideString; rule: PWeaponVisualRule;
begin
  gWeaponRulesRoot := root;
  gWeaponRulesReady := True;
  gWeaponRulesUsable := False;
  Inc(gWeaponRulesRevision);
  for kind := ITEM_WEAPON_FIRST to ITEM_WEAPON_LAST do
    for level := 1 to 8 do SetLength(gWeaponRules[kind, level], 0);
  try
    gWeaponRulesEnabled := (root <> nil) and (LangGetInt('DLLSettings.EquipmentVariants.Enable', 0) <> 0);
    if gWeaponRulesEnabled then
    begin
      blocks := LangBlock('VariantEquipment');
      for i := 0 to BlkCount(blocks) - 1 do
      begin
        blk := BlkChild(blocks, i);
        if (blk = nil) or (Param(blk, 'Slot') <> 'Weapon') then Continue;
        kind := BlkGetInt(blk, 'BaseWeapon', 0);
        if (kind < 1) or (kind > ITEM_WEAPON_LAST - ITEM_WEAPON_FIRST + 1) then Continue;
        Inc(kind, ITEM_WEAPON_FIRST - 1);
        name := VARIANT_PREFIX + BlkChildName(blocks, i) + '_';
        for level := 1 to 8 do
        begin
          n := Length(gWeaponRules[kind, level]);
          SetLength(gWeaponRules[kind, level], n + 1);
          rule := @gWeaponRules[kind, level][n];
          rule^.Marker := name + GeIntToWS(level);
          rule^.HasGraph := VariantStat(blk, 'ShotGraph', level, rule^.Graph);
          rule^.HasPalette := VariantStat(blk, 'ShotPalette', level, rule^.Palette);
          rule^.VisualIndex := -1;
        end;
      end;
    end;
    gWeaponRulesUsable := True;
  except
    GeLog('EquipVariant: could not build weapon rules; using the original lookup');
  end;
end;

function FindWeaponRule(kind, level: LongInt; const marker: WideString): PWeaponVisualRule;
var i, count: LongInt; rule: PWeaponVisualRule;
begin
  Result := nil;
  if (kind < ITEM_WEAPON_FIRST) or (kind > ITEM_WEAPON_LAST) or
     (level < 1) or (level > 8) then Exit;
  count := Length(marker);
  for i := 0 to High(gWeaponRules[kind, level]) do
  begin
    rule := @gWeaponRules[kind, level][i];
    if (count = Length(rule^.Marker)) and
       CompareMem(Pointer(marker), Pointer(rule^.Marker), count * SizeOf(WideChar)) then Exit(rule);
  end;
end;

function LookupWeaponVisual(item, original: Pointer): Pointer;
var root: Pointer; rule: PWeaponVisualRule; visual: ^TWeaponVisual; i: LongInt;
begin
  Result := original;
  if not gWeaponRulesSubscribed then Exit(LookupWeaponVisualLegacy(item, original));
  root := LangRoot;
  if not gWeaponRulesReady or (gWeaponRulesRoot <> root) then BuildWeaponRules(root);
  if not gWeaponRulesUsable then Exit(LookupWeaponVisualLegacy(item, original));
  if not gWeaponRulesEnabled then Exit;

  rule := FindWeaponRule(PByte(PtrUInt(item) + ITEM_TYPE_OFS)^, LevelOf(item),
    PWideString(PtrUInt(item) + ITEM_CONFIG_OFS)^);
  if (rule = nil) or not (rule^.HasGraph or rule^.HasPalette) then Exit;

  if rule^.VisualIndex < 0 then
  begin
    for i := 0 to gWeaponVisualCount - 1 do
      if gWeaponVisuals[i].Marker = rule^.Marker then
      begin
        rule^.VisualIndex := i;
        Break;
      end;
    if rule^.VisualIndex < 0 then
    begin
      if gWeaponVisualCount >= Length(gWeaponVisuals) then Exit;
      gWeaponVisuals[gWeaponVisualCount].Marker := rule^.Marker;
      rule^.VisualIndex := gWeaponVisualCount;
      Inc(gWeaponVisualCount);
    end;
  end;
  visual := @gWeaponVisuals[rule^.VisualIndex];
  if (visual^.Original <> original) or (visual^.Revision <> gWeaponRulesRevision) then
  begin
    Move(original^, visual^.Data[0], WEAPON_INFO_SIZE);
    if rule^.HasGraph and (rule^.Graph >= 0) and (rule^.Graph <= 17) then
    begin
      visual^.PrimarySE := 'Weapon.' + GeIntToWS(rule^.Graph);
      PPointer(@visual^.Data[WEAPON_INFO_PRIMARY_SE_OFS])^ := Pointer(visual^.PrimarySE);
    end;
    if rule^.HasPalette and (rule^.Palette >= 0) and (rule^.Palette <= 255) then
      PLongInt(@visual^.Data[WEAPON_INFO_PALETTE_OFS])^ := rule^.Palette;
    visual^.Original := original;
    visual^.ConfigRoot := nil;
    visual^.Revision := gWeaponRulesRevision;
  end;
  Result := @visual^.Data[0];
end;

function HkWeaponInfo(item: Pointer): Pointer; register;
begin
  Result := TWeaponInfoFn(gOrigWeaponInfo)(item);
  if (Result = nil) or not IsVariantMarker(item) or
     (PLongInt(PtrUInt(item) + ITEM_SPECIAL_OFS)^ <> 0) then Exit;
  EnterCriticalSection(gWeaponRulesLock);
  try
    Result := LookupWeaponVisual(item, Result);
  finally
    LeaveCriticalSection(gWeaponRulesLock);
  end;
end;

function EquipVariant_Install: Boolean;
begin
  Result := GeSymsOk(['F_Player', 'Cfg.CacheDataRootCell', 'TDataEC.FindEntryByPath',
                      'TEquipment.GetBitmapResourceName', 'THull.GetBitmapResourceName',
                      'TEquipment.GetDisplayName', 'THull.GetDisplayName', 'F_TListDelete', 'F_TObjectFree']);
  if not Result then Exit;
  gCacheCell := GeSym('Cfg.CacheDataRootCell');
  gFindResource := GeSym('TDataEC.FindEntryByPath');
  gPlayer := GeSym('F_Player');
  gShopListDelete := GeSym('F_TListDelete');
  gFreeShopItem := GeSym('F_TObjectFree');
  Result := SolHookEntryAuto(Api, 'EquipVariant.Bitmap', GE_OWNER,
    GeSym('TEquipment.GetBitmapResourceName'), '', @HkBitmap, @gOrigBitmap) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'EquipVariant.HullBitmap', GE_OWNER,
    GeSym('THull.GetBitmapResourceName'), '', @HkHullBitmap, @gOrigHullBitmap) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EquipVariant.Name', GE_OWNER,
    GeSym('TEquipment.GetDisplayName'), '', @HkName, @gOrigName) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EquipVariant.HullName', GE_OWNER,
    GeSym('THull.GetDisplayName'), '', @HkHullName, @gOrigHullName) = GH_OK) and Result;
  if GeSym('TfPlanet.OnOpen') <> 0 then
    Result := (SolHookEntryAuto(Api, 'EquipVariant.PlanetOpen', GE_OWNER,
      GeSym('TfPlanet.OnOpen'), '', @HkPlanetOpen, @gOrigPlanetOpen) = GH_OK) and Result;
  if GeSymsOk(['TWeapon.GetDisplayName', 'TWeapon.GetShortName',
               'TWeapon.GetBitmapResourceName', 'TWeapon.GetWeaponInfo']) then
  begin
    Result := (SolHookEntryAuto(Api, 'EquipVariant.WeaponName', GE_OWNER,
      GeSym('TWeapon.GetDisplayName'), '', @HkWeaponName, @gOrigWeaponName) = GH_OK) and Result;
    Result := (SolHookEntryAuto(Api, 'EquipVariant.WeaponShortName', GE_OWNER,
      GeSym('TWeapon.GetShortName'), '', @HkWeaponShortName, @gOrigWeaponShortName) = GH_OK) and Result;
    Result := (SolHookEntryAuto(Api, 'EquipVariant.WeaponBitmap', GE_OWNER,
      GeSym('TWeapon.GetBitmapResourceName'), '', @HkWeaponBitmap, @gOrigWeaponBitmap) = GH_OK) and Result;
    Result := (SolHookEntryAuto(Api, 'EquipVariant.WeaponInfo', GE_OWNER,
      GeSym('TWeapon.GetWeaponInfo'), '', @HkWeaponInfo, @gOrigWeaponInfo) = GH_OK) and Result;
    if gOrigWeaponInfo <> nil then
      gWeaponRulesSubscribed := LangReload_Subscribe(@InvalidateWeaponRules);
  end;
end;

{$IFDEF GE_TESTHOOKS}
function EquipVariant_TestWeaponRules: LongInt;
var item: array[0..EQUIP_LEVEL_OFS] of Byte;
    original: array[0..WEAPON_INFO_SIZE - 1] of Byte;
    marker: WideString; visual: Pointer; rule: PWeaponVisualRule;
begin
  if not gWeaponRulesSubscribed or (gWeaponVisualCount <> 0) or gWeaponRulesReady then Exit(1);
  FillChar(item, SizeOf(item), 0);
  FillChar(original, SizeOf(original), 0);
  item[ITEM_TYPE_OFS] := ITEM_WEAPON_FIRST;
  item[EQUIP_LEVEL_OFS] := 4;
  marker := 'SolVar_Test_4';
  PPointer(@item[ITEM_CONFIG_OFS])^ := Pointer(marker);
  gWeaponRulesRoot := LangRoot;
  gWeaponRulesReady := True;
  gWeaponRulesUsable := True;
  gWeaponRulesEnabled := True;
  gWeaponRulesRevision := 1;
  try
    SetLength(gWeaponRules[ITEM_WEAPON_FIRST, 4], 2);
    rule := @gWeaponRules[ITEM_WEAPON_FIRST, 4][0];
    rule^.Marker := marker;
    rule^.VisualIndex := -1;
    gWeaponRules[ITEM_WEAPON_FIRST, 4][1].Marker := marker;
    gWeaponRules[ITEM_WEAPON_FIRST, 4][1].HasGraph := True;
    if LookupWeaponVisual(@item, @original) <> @original then Exit(2);
    if gWeaponVisualCount <> 0 then Exit(3);

    rule^.HasGraph := True;
    rule^.Graph := 5;
    rule^.HasPalette := True;
    rule^.Palette := 210;
    visual := LookupWeaponVisual(@item, @original);
    if (visual = @original) or (gWeaponVisualCount <> 1) then Exit(4);
    if WideString(PWideChar(PPointer(PtrUInt(visual) + WEAPON_INFO_PRIMARY_SE_OFS)^)) <> 'Weapon.5' then Exit(5);
    if PLongInt(PtrUInt(visual) + WEAPON_INFO_PALETTE_OFS)^ <> 210 then Exit(6);
    Inc(item[EQUIP_LEVEL_OFS]);
    if LookupWeaponVisual(@item, @original) <> @original then Exit(7);
    Dec(item[EQUIP_LEVEL_OFS]);
    InvalidateWeaponRules;
    if gWeaponRulesReady then Exit(8);
    gWeaponRulesReady := True;
    Inc(gWeaponRulesRevision);
    rule^.Palette := 87;
    if LookupWeaponVisual(@item, @original) <> visual then Exit(9);
    if PLongInt(PtrUInt(visual) + WEAPON_INFO_PALETTE_OFS)^ <> 87 then Exit(10);
    Result := 0;
  finally
    SetLength(gWeaponRules[ITEM_WEAPON_FIRST, 4], 0);
    gWeaponVisuals[0] := Default(TWeaponVisual);
    gWeaponVisualCount := 0;
    gWeaponRulesReady := False;
  end;
end;
{$ENDIF}

initialization
  InitCriticalSection(gWeaponRulesLock);
finalization
  DoneCriticalSection(gWeaponRulesLock);
end.
