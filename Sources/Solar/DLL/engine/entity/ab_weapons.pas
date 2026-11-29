unit ab_weapons;
(* ============================================================================
  ab_weapons -- weapon modifications and equipment bonuses in ARCADE battles (hyperspace / black-hole fights; mod SolABWeapons).

  Vanilla arcade ignores almost everything of the campaign: TfAB.SyncWeaponInventory builds the arcade weapon from the item type only
  (damage, range, rate, modifications, bonuses of micro-modules are lost), a projectile does not know which weapon fired it, and the
  armor / defence generator of the ship are never read (the arcade damage goes straight into the hull points).

  This unit carries the campaign values over without naming a single modification: everything is taken from the game's own getters.
  The result lives in the arcade weapon record itself (TabWeapon, $30 bytes; the padding dword +$24 is free), so every ship works the same
  way: the player's weapons (SyncWeaponInventory), the weapons of a campaign ship converted by a script (SF_ConvertToABShip) and the
  weapons that another unit (ab_loadout) gives to the synthetic enemies through AbWeapons_ApplyTemplate.

    packed dword TabWeapon+$24   bits 23..30 palette code, 8 bits (the modification's ShotVisual + 1, 0 = none; the dword is the alignment padding before Range, the engine never touches it)
                                 bits 0..6   modification mask: WeaponMods flags ScanBonus, BonusToDamaged, MoreDrop, DropCargo,
                                             ReduceEngine, BlockWeapon, BlockDroid (WeaponDamageFlags bits 13..19)
                                 bits 7..9   extra volleys (bonShots + bonAttacks)
                                 bits 10..21 damage factor * 256 (campaign damage bonuses)
                                 bit 22      the weapon carries a modification / special
    record fields                FireIntervalTicks +$1C: base * delay factor / base delay factor (bonShotSpeed)
                                 Range +$28: base * (range + extras + ship bonus) / (range - baked modules) (bonWRadius)
    TabW_FireAllWeapons          damage scale * packed factor * modification factors (ScanBonus, BonusToDamaged); the extra volleys are
                                 fired again some ticks later (queue, processed in TabShip.Advance of the owner); every projectile of a
                                 volley gets the mask in TabObject+$98 (AmmoRechargeScale, read only for ships)
    TabW01..TabW18 Advance / UpdateVisuals   (VMT slots) the projectile's mask + palette is the current context while the original runs; objects
                                 that appear meanwhile (children, trails) get the mask too.  The volley runs in the same context, so
                                 the images made by Launch are covered
    AB_WorldImage create / set   PALETTES, the way the original campaign does it: the weapon's modification names a palette (the template's
                                 ShotVisual, the index into Main Weapon.<n>.Palettes of the original; TWeapon.GetShotPalette).  While a palette
                                 is current, the sprite path "GAI,Bm.AB.w<NN><variant>_<f|s>" is swapped for
                                 "<ABSprite>_<variant>_<f|s>" when Main ABWeapons.Weapon.<NN-1>.Palettes.<p>.ABSprite names one (CacheData of the
                                 mod holds those GAI, recoloured with the colors of that palette of the weapon).  Any modification of any mod that has a ShotVisual gets the palette; no mod is named.
                                 Without a modification the weapon type's DefaultPalette is used (a custom weapon: SetCustomWeaponSE argument 5, Info+108);
                                 Main ABWeapons.Weapon.<n>.PathPalettes.<ShotEffectPath, '.' -> '_'>_<ShotVisual or DefaultPalette> = <palette | none> maps a custom weapon of another
                                 class (the path Any = every weapon of the class; see PalOfItem);
                                 Main ABWeapons.Weapon.<n>.KindPalettes.<KindGraph> = <palette> gives the modifications of one KindGraph a palette of their own
    TabObject.FindCollision      remembers the projectile; the next ApplyDamage with its owner as Source belongs to it
    TabShipAI.ApplyDamage        victim = player: damage * defence generator factor * (1 - armor %); victim = enemy: MoreDrop / DropCargo
                                 raise its LuckScale (+$AC) for the call (kill reward roll), BlockDroid -> no regeneration;
                                 ReduceEngine -> BonusTicks[slow], BlockWeapon -> BonusTicks[weapon lock] (any victim, EffectsOnPlayer)
    SE_ConvertToABShip           the weapons of the converted game ship are measured with its own items (the ship's bonuses count)
    TabShip.Advance / SyncWeaponInventory   ShipBonuses: the engine speed with every bonus (micro-modules, speed artefacts) divided by the
                                 engine's own speed is a COEFFICIENT for the player's arcade MaxSpeed (+100 on a 400 engine = x1.25)

  bonAmmo is deliberately not carried over.  The campaign condition "scanner power >= target defence" does not exist in the arcade.
  Graphics: the palettes that name an ABSprite (Main ABWeapons.Weapon.<n>.Palettes.<p>.ABSprite); the rest stays vanilla.

  custom_01 (own behaviour of a shot): a custom weapon whose ArcadeType is custom_01 (Lang Items.Weapon.OriginalWeaponType.custom_01 = 19, from this
  mod -> ArcadeWeaponType 68) fires the LASER RING: ABWeapons.Custom01.Spokes (120) pieces of the vanilla W14 class, made by hand, fly out from the
  shooter in a circle up to the weapon's Range (350; the bonuses scale it), and the thin pieces of light look like one expanding ring (sprites
  Main ABWeapons.Custom.custom_01.ABSprite, CacheData Bm.AB.<name>_f/_s/_a_f/_a_s).  A victim takes the damage once per volley.  Record values
  (Lang ABWeapons.Custom01.Damage 80, Interval 50, AmmoCost 6000, Range 350, Speed 30).  Needs ABWeapons.Enable (the record is filled in ApplyItem).

  Lang (switches and numbers; without ABWeapons.Enable the Main palette is dead text):
    ABWeapons.Enable (0), Diag (0: log what is applied), StatBonuses (1), Defence (1), ShipBonuses (1), ConvertedShips (1), EffectsOnPlayer (1), BonusPct (15),
    DamagedPct (33), DropLuckPct (50), CargoLuckPct (25), LockTicks (40), SlowTicks (60), ArmorPct (1 % per armor point),
    ArmorMaxPct (80), VolleyDelay (3 ticks), MaxExtraVolleys (4)
  Main (graphics): ABWeapons.Weapon.<n>.Palettes.<p>.ABSprite = <name>_w<NN>_<modification>, e.g. vanilla_w01_difrod; every variant <ABSprite>[_<variant>]_<f|s> of the weapon must exist in CacheData
  (Bm.AB.<name>) - the build script makes the whole set (an unrecolourable sprite is copied as it is).
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

type
  TAbShipTick = procedure(Ship: Pointer);

var
  { called after the original TabShip.Advance of EVERY arcade ship (ab_tranc watches its ally through it) }
  AbWeapons_ShipTick: TAbShipTick = nil;

function AbWeapons_Install: Boolean;
{ the master switch (Lang ABWeapons.Enable) }
function AbWeapons_Active: Boolean;
{ MicroModule template table: number of templates and the address of template tpl (0-based; 0 = out of range) }
function AbTemplateCount: LongInt;
function AbTemplatePtr(tpl: LongInt): PtrUInt;
{ the weapon record w (kind 0..17) of an arcade ship gets the modification tpl (0-based template index): mask, stat bonuses }
procedure AbWeapons_ApplyTemplate(w: Pointer; kind, tpl: LongInt);
{ the weapon record carries a modification }
function AbWeapons_HasSpecial(w: Pointer): Boolean;
{ the TfAB form (captured at the first weapon sync of a battle) and the player's arcade ship (nil outside a battle) }
function AbWeapons_Form: Pointer;
{ the hooks are installed (the helpers below may be called) }
function AbWeapons_Ready: Boolean;
function AbWeapons_PlayerShip: Pointer;
{ a campaign weapon item -> its arcade weapon record (the record of the item's type; no bonuses) / the bonuses of the item and of its ship }
procedure AbWeapons_InitFromItem(w, item: Pointer);
procedure AbWeapons_ApplyItem(w, item, cship: Pointer);

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang;

const
  DK_FIRST = 13;                    { ScanBonus; variant v = flag bit DK_FIRST + v - 1, mask bit v - 1 }

  VAR_NONE = 0;  VAR_BON = 1;  VAR_DMG = 2;  VAR_DROP = 3;  VAR_CARGO = 4;  VAR_SLOW = 5;  VAR_LOCK = 6;  VAR_DROID = 7;
  VAR_LAST = 7;
  PATH_PREFIX: WideString = 'GAI,Bm.AB.';        { arcade weapon sprites: GAI,Bm.AB.w<NN><a|b|c>_<f|s> }
  MAIN_PALETTE = 'ABWeapons.Weapon.';

  { TfAB: CampaignWeapons[0..4] }
  FORM_CAMPAIGN = 680;
  { TabShip: WeaponCount, Weapons[0..4] (TabWeapon, $30 each) }
  SHIP_WCOUNT = $100;  SHIP_WEAPONS = $108;  WEAPON_SIZE = $30;
  { TabWeapon }
  WEAPON_INTERVAL = $1C;  WEAPON_DATA = $24;  WEAPON_RANGE = $28;
  { packed data }
  PK_MASK = $7F;  PK_EXTRA_SHIFT = 7;  PK_K_SHIFT = 10;  PK_SPECIAL = LongWord(1) shl 22;  PK_PAL_SHIFT = 23;  KIND_MAX = 17;  { the arcade weapon classes W01..W18 = kind 0..17 }
  PK_PAL_MASK = $FF;  PAL_MAX = 254;
  { TabHit / TabShip / TabObject }
  HIT_HEALTH = $B0;
  SHIP_BONUSTICKS = $210;  TICK_REGEN = 0;  TICK_SLOW = 2;  TICK_LOCK = 3;
  SHIP_CONVERTED = 704;
  OBJ_MAXSPEED = $40;
  SHIP_ENGINE = 256;  ENGINE_SPEED = 100;       { campaign TShip.Engine, TEngine.Speed }
  OBJ_NEXT = $08;  OBJ_SOURCE = $78;  OBJ_REGEN = $A4;  OBJ_LUCK = $AC;  OBJ_TAG = $98;  TAG_BASE = 1000.0;
  { campaign TWeapon / TEquipment }
  ITEM_TYPE = 12;  ITEM_MICRO = 80;  ITEM_SPECIAL = 84;  ITEM_EXTRAS = 88;  WPN_RANGE = 100;  WPN_MAXDAMAGE = 108;
  { PWeaponInfo (this build) }
  INFO_MAXDAMAGE = 20;  INFO_AVGRANGE = 28;  INFO_SHOTSPEED = 32;  INFO_DAMAGEFLAGS = 49;  INFO_SHOTTYPE = 53;  INFO_SHOTCOUNT = 54;
  INFO_ATTACKCOUNT = 55;  INFO_DEFPAL = 108;  INFO_PRIMARYSE = 96;
  { TEquipmentBonusKind }
  BON_WENERGY = 9;  BON_WRADIUS = 12;  BON_SHOTS = 32;  BON_SHOTSPEED = 34;  BON_ATTACKS = 39;
  { template table }
  DB_RECORD = 292;  DB_STATBONUS = 20;  DB_FLAGS = 288;  DB_SHOTVISUAL = 276;  DB_KINDGRAPH = 268;
  { the behaviour custom_01 (Lang Items.Weapon.OriginalWeaponType.custom_01 = 19 -> ArcadeWeaponType 68): the weapon record keeps ItemType 68, its
    Kind is that of W14 (sounds, sprite queue); +2 is the padding byte that marks a record we filled }
  CUSTOM_TYPE = 68;  CUSTOM_KIND = 13;  CUSTOM_MARK = $C1;
  WPN_KIND = 0;  WPN_ITYPE = 1;  WPN_MARK = 2;  WPN_AMMO = 8;  WPN_MAXAMMO = $C;  WPN_RECHARGE = $10;  WPN_COST = $14;  WPN_LAST = $18;
  WPN_DAMAGE = $20;
  OBJ_DIST = $50;  W14_PHASE = $B8;  W14_LIMIT = $BC;        { TabObject.DistanceTravelled; TabW14.Phase / ExpireTick (unused by the vanilla class: the piece's max distance) }
  TAG_RING = 32768;  RING_IDS = 250;                          { the tag of a ring piece: ... + 32768 * the id of the volley 1..250 (hit once per victim; a Single holds integers up to 16.7M) }

type
  TFnSync    = procedure(Self: Pointer); register;
  TFnFire    = procedure(Weapon, Owner: Pointer; Scale: Single); register;
  TFnVirt    = procedure(Self: Pointer); register;
  TFnNew     = function(Pos: Pointer; Front, Back: PWideChar; Stop: LongInt): Pointer; register;
  TFnSet     = procedure(Entry, Pos: Pointer; Front, Back: PWideChar); register;
  TFnDamage  = procedure(Self: Pointer; Amount: LongInt; Source: Pointer; Disrupt: LongInt); register;
  TFnFlags   = function(Item: Pointer): LongWord; register;
  TFnNearest = function(Ship, Origin: Pointer): Pointer; register;       { TabShip.FindNearestEnemy(Origin): EAX = ship whose enemies are scanned, EDX = the object the distance is taken from }
  TFnInfo    = function(Item: Pointer): Pointer; register;
  TFnCount   = function(Item: Pointer): LongInt; register;
  TFnDouble  = function(Ship: Pointer): Double; register;
  TFnStat    = function(Ship: Pointer; Kind: Byte): LongInt; register;
  TFnEngine  = function(Ship, Engine: Pointer; Broken: Byte): LongInt; register;
  TFnInitW   = procedure(Weapon, Info: Pointer); register;
  TFnFind    = function(Self: Pointer): Pointer; register;
  TFnPlayer  = function: Pointer; register;
  TFnConvert = function(Args: Pointer; High: LongInt; Code: Pointer): LongInt; register;
  TFnVarGet  = function(Handle: Pointer): Pointer; register;
  TFnFindEq  = function(Ship: Pointer; ItemType: Byte; Slot: LongInt): Pointer; register;
  TFnUsable  = function(Ship, Item: Pointer): Boolean; register;
  TFnCtor    = function(Cls: Pointer; Flag: Byte): Pointer; register;
  TFnLaunch  = procedure(Piece, Owner: Pointer; Damage: LongInt; Angle: Single); register;
  TFnObjAdd  = procedure(Obj: Pointer); register;
  TFnPlay    = procedure(Mgr: Pointer; const Path: WideString); register;

  TQueued = record
    Active: Boolean;
    Owner: Pointer;
    Weapon: Pointer;
    Due: LongInt;
    Mask: LongInt;
    Pal: LongInt;
    Scale: Single;
  end;

var
  gOrigSync, gOrigFire, gOrigNew, gOrigSet, gOrigDamage, gOrigFind, gOrigShipAdv, gOrigConvert: Pointer;
  gGetFlags, gNearest, gPlayerShipVar, gPlayerFn, gGetShots, gGetAttacks, gGetDelay, gTotalBonus, gGetArmor, gGetDefFactor,
    gInitW, gItemDB, gItemCount, gObjFirst, gObjLast, gTickCell, gEngineSpeed, gStaged, gVarGet, gFindEq, gUsable, gInfoOf: PtrUInt;
  gCfgRoot: Pointer = nil;
  gForm: Pointer = nil;
  gEnabled: Boolean = False;
  gDiag: Boolean = False;
  gDiagCount: LongInt = 0;
  gStats: Boolean = True;
  gDefence: Boolean = True;
  gShipBonus: Boolean = True;
  gConverted: Boolean = True;
  gEffectsOnPlayer: Boolean = True;
  gSpeedBase: Double = 0;         { the arcade MaxSpeed the vanilla code set (before our ratio) }
  gSpeedSet: Double = 0;          { what we wrote }
  gBonusPct: LongInt = 15;
  gDamagedPct: LongInt = 33;
  gDropLuckPct: LongInt = 50;
  gCargoLuckPct: LongInt = 25;
  gLockTicks: LongInt = 40;
  gSlowTicks: LongInt = 60;
  gArmorPct: LongInt = 1;
  gArmorMaxPct: LongInt = 80;
  gVolleyDelay: LongInt = 3;
  gMaxExtra: LongInt = 4;
  gCtxPal: LongInt = 0;           { palette code (ShotVisual + 1) of the projectile whose original method is running }
  gCtxMask: LongInt = 0;          { modification mask of that projectile }
  gHitSelf: Pointer = nil;        { the last object that asked for a collision (a projectile right before its ApplyDamage) }
  gQueue: array[0..63] of TQueued;
  gOrigA, gOrigV: array[1..18] of Pointer;        { original Advance / UpdateVisuals of TabW01..TabW18 }
  { custom_01: the laser ring }
  gRingOk: Boolean = False;
  gCtor, gLaunch, gW14Class, gObjAdd, gSndCell, gFirstSndCell, gPlay: PtrUInt;
  gCtxRing: Boolean = False;      { the ring piece whose original method (or Launch) is running: its sprites are swapped for the ring's }
  gRingSeq: LongInt = 0;
  gRingPos: LongInt = 0;
  gRingHit: array[0..255] of record Id: LongInt; Victim: Pointer; end;
  gC1Damage: LongInt = 80;
  gC1Interval: LongInt = 50;
  gC1Cost: LongInt = 6000;
  gC1Range: LongInt = 350;
  gC1Speed: LongInt = 30;
  gC1Spokes: LongInt = 120;

function MainStr(const path: WideString): WideString;
var p: Pointer;
begin
  p := MainDataGetStr(path);
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;

function Clamp(v, lo, hi: LongInt): LongInt;
begin
  Result := v;
  if Result < lo then Result := lo;
  if Result > hi then Result := hi;
end;

procedure EnsureCfg;
begin
  if (gCfgRoot <> nil) and (LangRoot = gCfgRoot) then Exit;
  gCfgRoot := LangRoot;
  gEnabled := LangGetInt('ABWeapons.Enable', 0) <> 0;
  gDiag := LangGetInt('ABWeapons.Diag', 0) <> 0;
  gStats := LangGetInt('ABWeapons.StatBonuses', 1) <> 0;
  gDefence := LangGetInt('ABWeapons.Defence', 1) <> 0;
  gShipBonus := LangGetInt('ABWeapons.ShipBonuses', 1) <> 0;
  gConverted := LangGetInt('ABWeapons.ConvertedShips', 1) <> 0;
  gEffectsOnPlayer := LangGetInt('ABWeapons.EffectsOnPlayer', 1) <> 0;
  gBonusPct := Clamp(LangGetInt('ABWeapons.BonusPct', 15), 0, 300);
  gDamagedPct := Clamp(LangGetInt('ABWeapons.DamagedPct', 33), 0, 300);
  gDropLuckPct := Clamp(LangGetInt('ABWeapons.DropLuckPct', 50), 0, 500);
  gCargoLuckPct := Clamp(LangGetInt('ABWeapons.CargoLuckPct', 25), 0, 500);
  gLockTicks := Clamp(LangGetInt('ABWeapons.LockTicks', 40), 0, 2000);
  gSlowTicks := Clamp(LangGetInt('ABWeapons.SlowTicks', 60), 0, 2000);
  gArmorPct := Clamp(LangGetInt('ABWeapons.ArmorPct', 1), 0, 20);
  gArmorMaxPct := Clamp(LangGetInt('ABWeapons.ArmorMaxPct', 80), 0, 95);
  gVolleyDelay := Clamp(LangGetInt('ABWeapons.VolleyDelay', 3), 1, 40);
  gMaxExtra := Clamp(LangGetInt('ABWeapons.MaxExtraVolleys', 4), 0, 7);
  gC1Damage := Clamp(LangGetInt('ABWeapons.Custom01.Damage', 80), 1, 100000);
  gC1Interval := Clamp(LangGetInt('ABWeapons.Custom01.Interval', 50), 1, 1000);
  gC1Cost := Clamp(LangGetInt('ABWeapons.Custom01.AmmoCost', 6000), 0, 10000);
  gC1Range := Clamp(LangGetInt('ABWeapons.Custom01.Range', 350), 50, 3000);
  gC1Speed := Clamp(LangGetInt('ABWeapons.Custom01.Speed', 30), 5, 100);
  gC1Spokes := Clamp(LangGetInt('ABWeapons.Custom01.Spokes', 120), 24, 240);
end;

{ the proof that modifications work: one line per applied weapon / fired volley / hit effect in the plugin log (Lang ABWeapons.Diag = 1) }
procedure Dbg(const s: AnsiString);
begin
  if (not gDiag) or (gDiagCount >= 600) then Exit;
  Inc(gDiagCount);
  GeLog('ab_weapons diag: ' + s);
end;

function Who(b: Boolean): AnsiString;
begin
  if b then Result := 'player' else Result := 'enemy';
end;

function Fx(v: Double): AnsiString;
begin
  Result := AnsiString(FloatToStrF(v, ffFixed, 8, 3));
end;

function AbWeapons_Active: Boolean;
begin
  EnsureCfg;
  Result := gEnabled;
end;

function PlayerArcadeShip: Pointer;
begin
  Result := PPointer(gPlayerShipVar)^;
end;

function ArcadeTick: LongInt;
var cell: Pointer;
begin
  Result := 0;
  cell := PPointer(gTickCell)^;
  if cell <> nil then Result := PLongInt(cell)^;
end;

function MaskOfFlags(flags: LongWord): LongInt;
begin
  Result := LongInt((flags shr DK_FIRST) and $7F);
end;

{ the tag of a projectile: TAG_BASE + mask + 128 * palette code (8 bits, 0 = none) [+ 32768 * ring id] (0 = untagged) }
function ObjTag(obj: Pointer): LongInt;
var v: Single;
begin
  Result := 0;
  if obj = nil then Exit;
  v := PSingle(PtrUInt(obj) + OBJ_TAG)^;
  if (v >= TAG_BASE + 0.5) and (v <= TAG_BASE + 9000000) then Result := Round(v - TAG_BASE);
end;

function ObjMask(obj: Pointer): LongInt;
begin
  Result := ObjTag(obj) and $7F;
end;

{ ---- packed weapon data ---------------------------------------------------------------------------------------------- }

function PackData(mask, extra: LongInt; k: Double; special: Boolean; pal: LongInt): LongWord;
var kk: LongInt;
begin
  kk := Clamp(Round(k * 256), 1, 4095);
  Result := LongWord(mask and PK_MASK) or (LongWord(Clamp(extra, 0, 7)) shl PK_EXTRA_SHIFT) or (LongWord(kk) shl PK_K_SHIFT) or
            (LongWord(Clamp(pal, 0, PK_PAL_MASK)) shl PK_PAL_SHIFT);
  if special then Result := Result or PK_SPECIAL;
end;

procedure UnpackData(v: LongWord; out mask, extra: LongInt; out k: Single; out pal: LongInt);
var kk: LongInt;
begin
  pal := LongInt((v shr PK_PAL_SHIFT) and PK_PAL_MASK);
  mask := LongInt(v and PK_MASK);
  extra := LongInt((v shr PK_EXTRA_SHIFT) and 7);
  kk := LongInt((v shr PK_K_SHIFT) and $FFF);
  if kk = 0 then k := 1 else k := kk / 256;
end;

function AbWeapons_HasSpecial(w: Pointer): Boolean;
begin
  Result := (PLongWord(PtrUInt(w) + WEAPON_DATA)^ and PK_SPECIAL) <> 0;
end;

function AbWeapons_Form: Pointer;
begin
  Result := gForm;
end;

function AbWeapons_Ready: Boolean;
begin
  Result := (gInitW <> 0) and (gGetFlags <> 0);
end;

function AbWeapons_PlayerShip: Pointer;
begin
  Result := PlayerArcadeShip;
end;

{ ---- the template table (the campaign's micro-module / modification templates) --------------------------------------- }

function AbTemplateCount: LongInt;
begin
  Result := PLongInt(gItemCount)^;
end;

function AbTemplatePtr(tpl: LongInt): PtrUInt;
var base: PtrUInt;
begin
  Result := 0;
  base := PtrUInt(PPointer(gItemDB)^);
  if (base = 0) or (tpl < 0) or (tpl >= AbTemplateCount) then Exit;
  Result := base + PtrUInt(DB_RECORD) * PtrUInt(tpl);
end;

{ the palette code of a template: its ShotVisual + 1 (ShotVisual = -1 / out of range: 0 = the default palette, nothing is recoloured) }
function PalOfTemplate(tp: PtrUInt): LongInt;
var sv: LongInt;
begin
  Result := 0;
  if tp = 0 then Exit;
  sv := PLongInt(tp + DB_SHOTVISUAL)^;
  if (sv >= 0) and (sv <= PAL_MAX) then Result := sv + 1;
end;

{ the KindGraph string of a template ('' when it does not look like one) }
function TemplateKindGraph(tp: PtrUInt): WideString;
var p: PtrUInt;
begin
  Result := '';
  if tp = 0 then Exit;
  p := PtrUInt(PPointer(tp + DB_KINDGRAPH)^);
  if (p = 0) or (PLongInt(p - 4)^ <= 0) or (PLongInt(p - 4)^ > 128) then Exit;
  Result := WideString(PWideChar(p));
end;

{ one rule of Main ABWeapons.Weapon.<kind>.PathPalettes.<key>: a palette number, 'none' (= no recolour) or nothing (-1 = no such rule, -2 = none) }
function PathRule(kind: LongInt; const key: WideString): LongInt;
var s: AnsiString;
begin
  s := AnsiString(MainStr(MAIN_PALETTE + IntToStr(kind) + '.PathPalettes.' + key));
  if s = '' then Result := -1
  else if LowerCase(s) = 'none' then Result := -2
  else
  begin
    Result := StrToIntDef(s, -1);
    if Result > PAL_MAX then Result := -1;
  end;
end;

{ the palette code of a campaign weapon, like TWeapon.GetShotPalette: n = the special module's ShotVisual, else the weapon type's own DefaultPalette
  (SetCustomWeaponSE argument 5; the originals have 0 = no recolour).  The palette is then
    1. Main ...Weapon.<kind>.PathPalettes.<ShotEffectPath, '.' -> '_'>_<n>  (the path 'Any' = every weapon of the kind; 'none' = no recolour): the space game
       picks the palette by the weapon's ShotEffectPath, the arcade by its class, so a custom weapon of another class is told by its path,
    2. else the palette n of the class itself (Weapon.<kind>.Palettes.<n>),
    3. Main ...Weapon.<kind>.KindPalettes.<KindGraph> = <palette> overrides it for the modifications of that KindGraph (two modifications of one weapon that
       share a ShotVisual) }
function PalOfItem(item, info: Pointer; kind: LongInt): LongInt;
var tp: PtrUInt; n, v, i: LongInt; kg, se: WideString; p: Pointer;
begin
  tp := AbTemplatePtr(PLongInt(PtrUInt(item) + ITEM_SPECIAL)^ - 1);
  Result := PalOfTemplate(tp);
  if (info <> nil) and (kind >= 0) and (kind <= KIND_MAX) then
  begin
    n := PLongInt(PtrUInt(info) + INFO_DEFPAL)^;
    if Result > 0 then n := Result - 1;
    if n >= 0 then
    begin
      v := -1;
      p := PPointer(PtrUInt(info) + INFO_PRIMARYSE)^;
      if p <> nil then
      begin
        se := WideString(PWideChar(p));
        for i := 1 to Length(se) do if se[i] = '.' then se[i] := '_';
        v := PathRule(kind, se + '_' + IntToStr(n));
      end;
      if v = -1 then v := PathRule(kind, 'Any_' + IntToStr(n));
      if v >= 0 then Result := v + 1
      else if v = -2 then Result := 0
      else if (Result = 0) and (n > 0) and (n <= PAL_MAX) then Result := n + 1;
    end;
  end;
  if (tp <> 0) and (kind >= 0) and (kind <= KIND_MAX) then
  begin
    kg := TemplateKindGraph(tp);
    if kg <> '' then
    begin
      v := StrToIntDef(AnsiString(MainStr(MAIN_PALETTE + IntToStr(kind) + '.KindPalettes.' + LowerCase(kg))), -1);
      if (v >= 0) and (v <= PAL_MAX) then Result := v + 1;
    end;
  end;
end;

{ stat bonus k of the template idx (1-based like the item's module index; 0 = none) }
function ItemBonus(idx, k: LongInt): LongInt;
var tp: PtrUInt;
begin
  Result := 0;
  if idx <= 0 then Exit;
  tp := AbTemplatePtr(idx - 1);
  if tp = 0 then Exit;
  Result := PLongInt(tp + DB_STATBONUS + 4 * PtrUInt(k))^;
end;

{ bonus k of the modules baked into the item fields (micro-module + special) and of the extra specials (not baked) }
procedure ModSums(item: Pointer; k: LongInt; out baked, extra: LongInt);
var list, data, e: Pointer; i, n: LongInt;
begin
  baked := ItemBonus(PLongInt(PtrUInt(item) + ITEM_MICRO)^, k) + ItemBonus(PLongInt(PtrUInt(item) + ITEM_SPECIAL)^, k);
  extra := 0;
  list := PPointer(PtrUInt(item) + ITEM_EXTRAS)^;
  if list = nil then Exit;
  n := PLongInt(PtrUInt(list) + 8)^;
  data := PPointer(PtrUInt(list) + 4)^;
  if (n <= 0) or (n > 64) or (data = nil) then Exit;
  for i := 0 to n - 1 do
  begin
    e := PPointer(PtrUInt(data) + 4 * PtrUInt(i))^;
    if e <> nil then Inc(extra, ItemBonus(PLongInt(e)^, k) * PLongInt(PtrUInt(e) + 4)^);
  end;
end;

{ (field + extras + ship bonus) / (field without the baked modules): the effect of all bonuses of kind k on the item field }
function StatFactor(item, ship: Pointer; k, cur: LongInt): Double;
var baked, extra, baseV, eff: LongInt;
begin
  ModSums(item, k, baked, extra);
  baseV := cur - baked;  if baseV < 1 then baseV := 1;
  eff := cur + extra + TFnStat(Pointer(gTotalBonus))(ship, Byte(k));
  if eff < 1 then eff := 1;
  Result := eff / baseV;
  if Result < 0.2 then Result := 0.2;
  if Result > 4 then Result := 4;
end;

function ItemInfo(item: Pointer): Pointer;
begin
  Result := TFnInfo(PPointer(PtrUInt(PPointer(item)^) + $50)^)(item);
end;

{ the WeaponInfo of an arcade weapon kind: the getter reads only the item type byte }
function InfoOfKind(kind: LongInt): Pointer;
var fake: array[0..15] of Byte;
begin
  FillChar(fake, SizeOf(fake), 0);
  fake[ITEM_TYPE] := Byte(50 + kind);
  Result := TFnInfo(Pointer(gInfoOf))(@fake);
end;

function DamageClass(info: Pointer): LongInt;
var flagsB: Byte;
begin
  flagsB := PByte(PtrUInt(info) + INFO_DAMAGEFLAGS)^;
  if (flagsB and 4) <> 0 then Result := 2 else if (flagsB and 2) <> 0 then Result := 1 else Result := 0;
end;

{ ArcadeWeaponType 68 = the behaviour custom_01: the vanilla initialiser knows no such type and leaves the record empty; the base values are ours
  (Lang ABWeapons.Custom01.*).  Interval / range are then scaled by the bonuses like every weapon's }
procedure Custom01Fill(w: Pointer);
var first: Boolean;
begin
  first := PByte(PtrUInt(w) + WPN_MARK)^ <> CUSTOM_MARK;
  PByte(PtrUInt(w) + WPN_KIND)^ := CUSTOM_KIND;
  PByte(PtrUInt(w) + WPN_ITYPE)^ := CUSTOM_TYPE;
  PByte(PtrUInt(w) + WPN_MARK)^ := CUSTOM_MARK;
  PLongInt(PtrUInt(w) + WPN_MAXAMMO)^ := 10000;
  PLongInt(PtrUInt(w) + WPN_RECHARGE)^ := 10;
  PLongInt(PtrUInt(w) + WPN_COST)^ := gC1Cost;
  PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^ := gC1Interval;
  PLongInt(PtrUInt(w) + WPN_DAMAGE)^ := gC1Damage;
  PDouble(PtrUInt(w) + WEAPON_RANGE)^ := gC1Range;
  if first then
  begin
    PLongInt(PtrUInt(w) + WPN_AMMO)^ := 10000;
    PLongInt(PtrUInt(w) + WPN_LAST)^ := 0;
  end
  else if (PLongInt(PtrUInt(w) + WPN_AMMO)^ < 0) or (PLongInt(PtrUInt(w) + WPN_AMMO)^ > 10000) then
    PLongInt(PtrUInt(w) + WPN_AMMO)^ := 10000;
end;

{ the vanilla initialiser + custom_01 }
procedure InitRecord(w, info: Pointer);
begin
  TFnInitW(Pointer(gInitW))(w, info);
  if PByte(PtrUInt(w) + WPN_ITYPE)^ = CUSTOM_TYPE then Custom01Fill(w);
end;

procedure AbWeapons_InitFromItem(w, item: Pointer);
begin
  EnsureCfg;
  InitRecord(w, ItemInfo(item));
end;

procedure ApplyItem(w, item, cship: Pointer); forward;

procedure AbWeapons_ApplyItem(w, item, cship: Pointer);
begin
  EnsureCfg;
  if gEnabled then ApplyItem(w, item, cship);
end;

{ a campaign weapon item (of the campaign ship cship) -> the arcade weapon record w }
procedure ApplyItem(w, item, cship: Pointer);
var
  info: Pointer;
  tmp: array[0..11] of LongInt;
  pct, n, extra: LongInt;
  baseDelay, ratio, k, oldRng: Double;
  oldInt: LongInt;
begin
  k := 1;  extra := 0;
  if PByte(PtrUInt(w) + WPN_ITYPE)^ = CUSTOM_TYPE then Custom01Fill(w);
  oldInt := PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^;
  oldRng := PDouble(PtrUInt(w) + WEAPON_RANGE)^;
  info := ItemInfo(item);
  if gStats and (info <> nil) and (cship <> nil) then
  begin
    { fire rate }
    pct := Clamp(PLongInt(PtrUInt(info) + INFO_SHOTSPEED)^, 0, 100);
    baseDelay := 1 - pct / 100;  if baseDelay < 0.05 then baseDelay := 0.05;
    ratio := TFnDouble(Pointer(gGetDelay))(item) / baseDelay;
    if ratio < 0.2 then ratio := 0.2;
    if ratio > 3 then ratio := 3;
    FillChar(tmp, SizeOf(tmp), 0);
    InitRecord(@tmp, info);
    if tmp[WEAPON_INTERVAL div 4] > 0 then
    begin
      n := Round(tmp[WEAPON_INTERVAL div 4] * ratio);  if n < 1 then n := 1;
      PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^ := n;
    end;
    { range }
    PDouble(PtrUInt(w) + WEAPON_RANGE)^ :=
      PDouble(PtrUInt(@tmp) + WEAPON_RANGE)^ * StatFactor(item, cship, BON_WRADIUS, PLongInt(PtrUInt(item) + WPN_RANGE)^);
    { damage: the class of the weapon decides which bonus counts }
    k := StatFactor(item, cship, BON_WENERGY + DamageClass(info), PLongInt(PtrUInt(item) + WPN_MAXDAMAGE)^);
    { extra volleys }
    n := TFnCount(Pointer(gGetShots))(item) - PByte(PtrUInt(info) + INFO_SHOTCOUNT)^;
    if n < 0 then n := 0;
    Inc(n, TFnCount(Pointer(gGetAttacks))(item) - PByte(PtrUInt(info) + INFO_ATTACKCOUNT)^);
    extra := Clamp(n, 0, gMaxExtra);
  end;
  { the palette is the special module's, like TWeapon.GetShotPalette }
  PLongWord(PtrUInt(w) + WEAPON_DATA)^ :=
    PackData(MaskOfFlags(TFnFlags(gGetFlags)(item)), extra, k,
             (PLongInt(PtrUInt(item) + ITEM_SPECIAL)^ <> 0) or (PLongInt(PtrUInt(item) + ITEM_MICRO)^ <> 0),
             PalOfItem(item, info, PByte(w)^));
  Dbg('item weapon type ' + IntToStr(PByte(PtrUInt(item) + ITEM_TYPE)^) + ' special ' + IntToStr(PLongInt(PtrUInt(item) + ITEM_SPECIAL)^) +
      ' micro ' + IntToStr(PLongInt(PtrUInt(item) + ITEM_MICRO)^) + ' -> mask ' + IntToStr(PLongWord(PtrUInt(w) + WEAPON_DATA)^ and PK_MASK) +
      ' palette ' + IntToStr(LongInt((PLongWord(PtrUInt(w) + WEAPON_DATA)^ shr PK_PAL_SHIFT) and PK_PAL_MASK) - 1) +
      ' damage x' + Fx(k) + ' volleys +' + IntToStr(extra) + ' interval ' + IntToStr(oldInt) + '->' + IntToStr(PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^) +
      ' range ' + Fx(oldRng) + '->' + Fx(PDouble(PtrUInt(w) + WEAPON_RANGE)^));
end;

{ a template (no item exists: the synthetic weapon of an arcade enemy) -> the arcade weapon record w of the given kind;
  the bonuses are measured against the base values of the weapon type }
procedure AbWeapons_ApplyTemplate(w: Pointer; kind, tpl: LongInt);
var
  tp: PtrUInt;
  info: Pointer;
  base, ratio, k: Double;
  n, extra, mask, shotType, pct0, pct: LongInt;
begin
  EnsureCfg;
  if (not gEnabled) or (kind < 0) or (kind > KIND_MAX) then Exit;
  tp := AbTemplatePtr(tpl);
  if tp = 0 then Exit;
  info := InfoOfKind(kind);
  mask := MaskOfFlags(PLongWord(tp + DB_FLAGS)^);
  k := 1;  extra := 0;
  if gStats and (info <> nil) then
  begin
    base := PLongInt(PtrUInt(info) + INFO_MAXDAMAGE)^;  if base < 1 then base := 1;
    k := (base + ItemBonus(tpl + 1, BON_WENERGY + DamageClass(info))) / base;
    if k < 0.2 then k := 0.2;
    if k > 4 then k := 4;
    base := PLongInt(PtrUInt(info) + INFO_AVGRANGE)^;  if base < 1 then base := 1;
    ratio := (base + ItemBonus(tpl + 1, BON_WRADIUS)) / base;
    if ratio < 0.3 then ratio := 0.3;
    if ratio > 4 then ratio := 4;
    PDouble(PtrUInt(w) + WEAPON_RANGE)^ := PDouble(PtrUInt(w) + WEAPON_RANGE)^ * ratio;
    pct0 := Clamp(PLongInt(PtrUInt(info) + INFO_SHOTSPEED)^, 0, 100);
    pct := Clamp(pct0 + ItemBonus(tpl + 1, BON_SHOTSPEED), 0, 100);
    base := 1 - pct0 / 100;  if base < 0.05 then base := 0.05;
    ratio := (1 - pct / 100) / base;
    if ratio < 0.2 then ratio := 0.2;
    if ratio > 3 then ratio := 3;
    n := Round(PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^ * ratio);
    if n < 1 then n := 1;
    PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^ := n;
    { the native getters add bonShots only to chain / missile / rocket shots }
    shotType := PByte(PtrUInt(info) + INFO_SHOTTYPE)^;
    if (shotType = 1) or (shotType = 6) or (shotType = 7) then Inc(extra, ItemBonus(tpl + 1, BON_SHOTS));
    Inc(extra, ItemBonus(tpl + 1, BON_ATTACKS));
    if extra < 0 then extra := 0;
    extra := Clamp(extra, 0, gMaxExtra);
  end;
  PLongWord(PtrUInt(w) + WEAPON_DATA)^ := PackData(mask, extra, k, True, PalOfTemplate(tp));
  Dbg('template ' + IntToStr(tpl) + ' on arcade weapon kind ' + IntToStr(kind) + ' -> mask ' + IntToStr(mask) + ' palette ' + IntToStr(PalOfTemplate(tp) - 1) + ' damage x' + Fx(k) +
      ' volleys +' + IntToStr(extra) + ' interval ' + IntToStr(PLongInt(PtrUInt(w) + WEAPON_INTERVAL)^) + ' range ' + Fx(PDouble(PtrUInt(w) + WEAPON_RANGE)^));
end;

{ the engine speed with every bonus (micro-modules, artefacts) / the engine's own speed: a coefficient, never an added number }
procedure ShipSpeed(ship: Pointer);
var player, engine: Pointer; spd, calc: LongInt; ratio, cur: Double;
begin
  player := TFnPlayer(Pointer(gPlayerFn))();
  if player = nil then Exit;
  engine := PPointer(PtrUInt(player) + SHIP_ENGINE)^;
  if engine = nil then Exit;
  spd := PLongInt(PtrUInt(engine) + ENGINE_SPEED)^;
  if spd < 1 then Exit;
  calc := TFnEngine(Pointer(gEngineSpeed))(player, engine, 0);
  ratio := calc / spd;
  if ratio < 0.5 then ratio := 0.5;
  if ratio > 2.5 then ratio := 2.5;
  cur := PDouble(PtrUInt(ship) + OBJ_MAXSPEED)^;
  if Abs(cur - gSpeedSet) > 1e-9 then gSpeedBase := cur;         { a fresh ship (or somebody else changed it) }
  gSpeedSet := gSpeedBase * ratio;
  PDouble(PtrUInt(ship) + OBJ_MAXSPEED)^ := gSpeedSet;
  Dbg('engine speed ' + IntToStr(spd) + ' with bonuses ' + IntToStr(calc) + ' -> arcade MaxSpeed ' + Fx(gSpeedBase) + ' x' + Fx(ratio) + ' = ' + Fx(gSpeedSet));
end;

{ ---- player's weapons (after the vanilla sync) ---- }

procedure HkSync(Self: Pointer); register;
var ship, item, w: Pointer; i, n: LongInt;
begin
  gForm := Self;
  TFnSync(gOrigSync)(Self);
  try
    EnsureCfg;
    ship := PlayerArcadeShip;
    if ship = nil then Exit;
    for i := 0 to High(gQueue) do
      if gQueue[i].Owner = ship then gQueue[i].Active := False;
    if gEnabled and gShipBonus then ShipSpeed(ship);
    n := PLongInt(PtrUInt(ship) + SHIP_WCOUNT)^;
    if (n < 0) or (n > 5) then Exit;
    for i := 0 to n - 1 do
    begin
      w := Pointer(PtrUInt(ship) + SHIP_WEAPONS + PtrUInt(i) * WEAPON_SIZE);
      PLongWord(PtrUInt(w) + WEAPON_DATA)^ := 0;
      if not gEnabled then Continue;
      item := PPointer(PtrUInt(Self) + FORM_CAMPAIGN + 4 * PtrUInt(i))^;
      if item = nil then Continue;
      ApplyItem(w, item, TFnPlayer(Pointer(gPlayerFn))());
    end;
  except
    GeLog('ab_weapons: exception while reading the campaign weapons -> vanilla values');
  end;
end;

{ ---- a campaign ship converted into an arcade ship by a script ---- }

function HkConvert(Args: Pointer; High: LongInt; Code: Pointer): LongInt; register;
var list, data, source, ship, item: Pointer; n0, n1, j: LongInt;
begin
  list := PPointer(gStaged)^;
  n0 := 0;
  if list <> nil then n0 := PLongInt(PtrUInt(list) + 8)^;
  Result := TFnConvert(gOrigConvert)(Args, High, Code);
  try
    EnsureCfg;
    if (not gEnabled) or (not gConverted) or (High < 1) or (list = nil) then Exit;
    n1 := PLongInt(PtrUInt(list) + 8)^;
    if n1 <= n0 then Exit;                                   { nothing was staged (no source ship) }
    data := PPointer(PtrUInt(list) + 4)^;
    ship := PPointer(PtrUInt(data) + 4 * PtrUInt(n1 - 1))^;
    if (ship = nil) or (PByte(PtrUInt(ship) + SHIP_CONVERTED)^ = 0) then Exit;
    source := TFnVarGet(Pointer(gVarGet))(PPointer(PtrUInt(Args) + 4)^);
    if source = nil then Exit;
    for j := 0 to 4 do
    begin
      item := TFnFindEq(Pointer(gFindEq))(source, 50, j);
      if (item = nil) or (PByte(PtrUInt(item) + ITEM_TYPE)^ < 50) or (PByte(PtrUInt(item) + ITEM_TYPE)^ > 68) then Continue;
      if not TFnUsable(Pointer(gUsable))(source, item) then Continue;
      Dbg('converted ship, slot ' + IntToStr(j));
      ApplyItem(Pointer(PtrUInt(ship) + SHIP_WEAPONS + PtrUInt(j) * WEAPON_SIZE), item, source);
    end;
  except
    GeLog('ab_weapons: exception while reading the weapons of a converted ship -> vanilla values');
  end;
end;

{ ---- the shot ---- }

{ the objects that were added to the arcade object list after last0 (nil = from the start) carry the mask in TabObject+$98 }
procedure TagNew(last0: Pointer; mask, pal: LongInt);
var p: Pointer; guard: LongInt;
begin
  if (mask = 0) and (pal = 0) then Exit;
  if last0 = nil then p := PPointer(gObjFirst)^ else p := PPointer(PtrUInt(last0) + OBJ_NEXT)^;
  guard := 0;
  while (p <> nil) and (guard < 4000) do
  begin
    { only projectiles (they all store their owner in SourceObject); ships and items keep their own AmmoRechargeScale }
    if PPointer(PtrUInt(p) + OBJ_SOURCE)^ <> nil then PSingle(PtrUInt(p) + OBJ_TAG)^ := TAG_BASE + mask + 128 * pal;
    p := PPointer(PtrUInt(p) + OBJ_NEXT)^;
    Inc(guard);
  end;
end;

{ the sound of the palette: Main ABWeapons.Weapon.<kind>.Palettes.<p>.AB_Sound = a sound name of CacheData (Sound.<name>, like the original
  ABSound.WeaponFirst values); '' = the weapon's own }
function PalSound(kind, pal: LongInt): WideString;
begin
  Result := '';
  if (pal <= 0) or (kind < 0) or (kind > KIND_MAX) then Exit;
  Result := MainStr(MAIN_PALETTE + IntToStr(kind) + '.Palettes.' + IntToStr(pal - 1) + '.AB_Sound');
end;

{ one volley: the original fire (in the graphics context of the mask); the projectiles it created are tagged.
  The first-shot sound is played by the original fire from ArcadeWeaponFirstSounds[Kind]: for this volley the entry is the palette's AB_Sound }
procedure DoFire(weapon, owner: Pointer; scale: Single; mask, pal: LongInt);
var
  last0: Pointer;
  arr: ^WideString;
  kind: LongInt;
  snd, old: WideString;
  swapped: Boolean;
begin
  gCtxMask := mask;
  gCtxPal := pal;
  swapped := False;
  kind := PByte(weapon)^;
  snd := PalSound(kind, pal);
  if (snd <> '') and (gFirstSndCell <> 0) and (PPointer(gFirstSndCell)^ <> nil) then
  begin
    arr := Pointer(PtrUInt(PPointer(gFirstSndCell)^) + 4 * PtrUInt(kind));
    old := arr^;
    arr^ := snd;
    swapped := True;
  end;
  last0 := PPointer(gObjLast)^;
  try
    TFnFire(gOrigFire)(weapon, owner, scale);
  finally
    if swapped then arr^ := old;
    gCtxPal := 0;
    gCtxMask := 0;
  end;
  TagNew(last0, mask, pal);
end;

{ ---- custom_01: the laser ring.  Like W14 (a circle of pieces that fly out from the shooter) but a thin, whole line of light: many short
  pieces, each one a TabW14 made by hand (same constructor / Launch the vanilla fire calls), with the ring's own sprites (Main
  ABWeapons.Custom.custom_01.ABSprite).  The vanilla class flies until half the sphere's circumference; the piece's max distance (the weapon's
  range, 600) lives in its ExpireTick, which TabW14 never reads: RingStep ends the flight there.  A victim is hit once per volley (HkDamage) ---- }

procedure FireRing(weapon, owner: Pointer; scale: Single; mask, pal: LongInt);
var
  i, n, rid, dmg, lim: LongInt;
  piece: Pointer;
  tag: Single;
  range: Double;
  snd: Pointer;
  sound: WideString;
begin
  gRingSeq := gRingSeq mod RING_IDS + 1;
  rid := gRingSeq;
  n := gC1Spokes;
  dmg := Round(PLongInt(PtrUInt(weapon) + WPN_DAMAGE)^ * scale);
  if dmg < 1 then dmg := 1;
  range := PDouble(PtrUInt(weapon) + WEAPON_RANGE)^;
  lim := Clamp(Round(range), 50, 3000);
  tag := TAG_BASE + mask + 128 * pal + TAG_RING * rid;
  for i := 0 to n - 1 do
  begin
    piece := TFnCtor(gCtor)(Pointer(gW14Class), 1);
    TFnObjAdd(gObjAdd)(piece);
    gCtxRing := True;
    gCtxPal := pal;
    try
      TFnLaunch(gLaunch)(piece, owner, dmg, 360.0 * i / n);
    finally
      gCtxRing := False;
      gCtxPal := 0;
    end;
    PDouble(PtrUInt(piece) + OBJ_MAXSPEED)^ := gC1Speed;
    PLongInt(PtrUInt(piece) + W14_LIMIT)^ := lim;
    PSingle(PtrUInt(piece) + OBJ_TAG)^ := tag;
  end;
  { the first-shot sound of W14 (the vanilla fire plays it before it makes the projectiles) }
  { palette sound > the behaviour's own (Main ABWeapons.Custom.custom_01.AB_Sound) > the first-shot sound of W14 }
  sound := '';
  if pal > 0 then sound := MainStr('ABWeapons.Custom.custom_01.Palettes.' + IntToStr(pal - 1) + '.AB_Sound');
  if sound = '' then sound := PalSound(CUSTOM_KIND, pal);
  if sound = '' then sound := MainStr('ABWeapons.Custom.custom_01.AB_Sound');
  if sound = '' then
  begin
    snd := PPointer(PtrUInt(PPointer(gFirstSndCell)^) + 4 * CUSTOM_KIND)^;
    if snd <> nil then sound := WideString(PWideChar(snd));
  end;
  if sound <> '' then TFnPlay(gPlay)(PPointer(PPointer(gSndCell)^)^, sound);
  Dbg('ring ' + IntToStr(rid) + ' pieces ' + IntToStr(n) + ' damage ' + IntToStr(dmg) + ' range ' + IntToStr(lim) + ' palette ' + IntToStr(pal - 1) +
      ' sprite [' + AnsiString(MainStr('ABWeapons.Custom.custom_01.Palettes.' + IntToStr(pal - 1) + '.ABSprite')) + '] sound [' + AnsiString(sound) + ']');
end;

{ before the original Advance of a ring piece: past its max distance the vanilla end of flight (explosion, deletion) is triggered }
procedure RingStep(obj: Pointer);
begin
  if (PLongInt(PtrUInt(obj) + W14_PHASE)^ = 0) and (PDouble(PtrUInt(obj) + OBJ_DIST)^ >= PLongInt(PtrUInt(obj) + W14_LIMIT)^) then
    PDouble(PtrUInt(obj) + OBJ_DIST)^ := 1e9;
end;

function RingSeen(rid: LongInt; victim: Pointer): Boolean;
var i: LongInt;
begin
  Result := False;
  for i := 0 to High(gRingHit) do
    if (gRingHit[i].Id = rid) and (gRingHit[i].Victim = victim) then begin Result := True; Exit; end;
end;

procedure RingMark(rid: LongInt; victim: Pointer);
begin
  gRingHit[gRingPos].Id := rid;
  gRingHit[gRingPos].Victim := victim;
  gRingPos := (gRingPos + 1) and High(gRingHit);
end;

{ one volley of a weapon record: custom_01 makes the ring, everything else is the original fire }
procedure DoVolley(weapon, owner: Pointer; scale: Single; mask, pal: LongInt);
begin
  if gRingOk and (PByte(PtrUInt(weapon) + WPN_ITYPE)^ = CUSTOM_TYPE) then FireRing(weapon, owner, scale, mask, pal)
  else DoFire(weapon, owner, scale, mask, pal);
end;

procedure HkFire(Weapon, Owner: Pointer; Scale: Single); register;
var
  target: Pointer;
  data: LongWord;
  mask, extra, pal, hp, mx, j, q: LongInt;
  kf: Single;
  k: Double;
begin
  EnsureCfg;
  data := 0;
  if gEnabled and (Weapon <> nil) and (Owner <> nil) then data := PLongWord(PtrUInt(Weapon) + WEAPON_DATA)^;
  if data = 0 then
  begin
    TFnFire(gOrigFire)(Weapon, Owner, Scale);
    Exit;
  end;
  UnpackData(data, mask, extra, kf, pal);
  try
    Scale := Scale * kf;
    if (mask and (1 shl (VAR_BON - 1))) <> 0 then Scale := Scale * (1 + gBonusPct / 100);
    if (mask and (1 shl (VAR_DMG - 1))) <> 0 then
    begin
      target := TFnNearest(gNearest)(Owner, Owner);
      if target <> nil then
      begin
        hp := PLongInt(PtrUInt(target) + HIT_HEALTH)^;
        mx := PLongInt(PtrUInt(target) + HIT_HEALTH + 4)^;
        if mx > 0 then
        begin
          k := 1 - hp / mx;
          if k < 0 then k := 0;
          if k > 1 then k := 1;
          Scale := Scale * (1 + k * gDamagedPct / 100);
        end;
      end;
    end;
  except
    GeLog('ab_weapons: exception while preparing the shot -> vanilla scale');
  end;
  gHitSelf := nil;
  if (mask <> 0) or (extra > 0) then
    Dbg('fire ' + Who(Owner = PlayerArcadeShip) + ' mask ' + IntToStr(mask) + ' scale ' + Fx(Scale) + ' extra volleys ' + IntToStr(extra));
  DoVolley(Weapon, Owner, Scale, mask, pal);
  { bonShots / bonAttacks: the volleys that follow }
  if extra > 0 then
    for j := 1 to extra do
      for q := 0 to High(gQueue) do
        if not gQueue[q].Active then
        begin
          gQueue[q].Active := True;
          gQueue[q].Owner := Owner;
          gQueue[q].Weapon := Weapon;
          gQueue[q].Due := ArcadeTick + j * gVolleyDelay;
          gQueue[q].Mask := mask;
          gQueue[q].Pal := pal;
          gQueue[q].Scale := Scale;
          Break;
        end;
end;

{ per tick of every ship: the delayed volleys of this ship }
procedure HkShipAdvance(Self: Pointer); register;
var q, tick: LongInt;
begin
  TFnVirt(gOrigShipAdv)(Self);
  if Assigned(AbWeapons_ShipTick) then AbWeapons_ShipTick(Self);
  if not gEnabled then Exit;
  tick := ArcadeTick;
  for q := 0 to High(gQueue) do
    if gQueue[q].Active then
    begin
      if tick - gQueue[q].Due > 60 then begin gQueue[q].Active := False; Continue; end;   { the owner is gone }
      if (gQueue[q].Owner = Self) and (gQueue[q].Due <= tick) then
      begin
        gQueue[q].Active := False;
        if PLongInt(PtrUInt(Self) + HIT_HEALTH)^ > 0 then
        begin
          gHitSelf := nil;
          DoVolley(gQueue[q].Weapon, Self, gQueue[q].Scale, gQueue[q].Mask, gQueue[q].Pal);
        end;
      end;
    end;
end;

{ ---- the projectile's own life (graphics + hit): the VMT hooks of all weapon classes ---- }

procedure RunProj(Self, Orig: Pointer);
var tag: LongInt; last0: Pointer;
begin
  tag := ObjTag(Self);
  if tag = 0 then begin TFnVirt(Orig)(Self); Exit; end;
  gCtxMask := tag and $7F;
  gCtxPal := (tag shr 7) and PK_PAL_MASK;
  gCtxRing := (tag shr 15) <> 0;
  if gCtxRing and (Orig = gOrigA[14]) then RingStep(Self);
  last0 := PPointer(gObjLast)^;
  try
    TFnVirt(Orig)(Self);
  finally
    gCtxPal := 0;
    gCtxMask := 0;
    gCtxRing := False;
  end;
  TagNew(last0, tag and $7F, (tag shr 7) and PK_PAL_MASK);
end;

{$I ab_weapons_slots.inc}

{ ---- sprite path swap ---- }

function Recolour(p: PWideChar): WideString;
var s, nm, base, tail: WideString;
    w: LongInt;
begin
  Result := '';
  if p = nil then Exit;
  if (gCtxPal = 0) and (not gCtxRing) then Exit;
  s := WideString(p);
  if Copy(s, 1, Length(PATH_PREFIX)) <> PATH_PREFIX then Exit;
  nm := LowerCase(Copy(s, Length(PATH_PREFIX) + 1, 40));          { w01a_f: weapon number, variant, front / shadow }
  if gCtxRing then
  begin
    { the ring piece (a TabW14): w14_f / w14_s / w14a_f / w14a_s -> <ABSprite>_f / _s / _a_f / _a_s }
    if Copy(nm, 1, 3) <> 'w14' then Exit;
    base := '';
    if gCtxPal > 0 then base := LowerCase(MainStr('ABWeapons.Custom.custom_01.Palettes.' + IntToStr(gCtxPal - 1) + '.ABSprite'));
    if base = '' then base := LowerCase(MainStr('ABWeapons.Custom.custom_01.ABSprite'));
    if base = '' then Exit;
    tail := Copy(nm, 4, 40);
    if (tail <> '') and (tail[1] <> '_') then tail := '_' + tail;
    Result := Copy(s, 1, Length(PATH_PREFIX)) + base + tail;
    Exit;
  end;
  if (Length(nm) < 4) or (nm[1] <> 'w') or (nm[2] < '0') or (nm[2] > '9') or (nm[3] < '0') or (nm[3] > '9') then Exit;
  w := (Ord(nm[2]) - 48) * 10 + Ord(nm[3]) - 48 - 1;
  { the palette names its sprite like the original names its colors: Weapon.<n>.Palettes.<p>.ABSprite = vanilla_w01_difrod }
  base := LowerCase(MainStr(MAIN_PALETTE + IntToStr(w) + '.Palettes.' + IntToStr(gCtxPal - 1) + '.ABSprite'));
  if (base = '') or (Pos('_' + Copy(nm, 1, 3) + '_', base) = 0) then Exit;       { it must belong to this weapon }
  tail := Copy(nm, 4, 40);                                                       { a_f / _f }
  if (tail <> '') and (tail[1] <> '_') then tail := '_' + tail;
  Result := Copy(s, 1, Length(PATH_PREFIX)) + base + tail;                       { vanilla_w01_difrod_a_f }
end;

function HkNew(Pos: Pointer; Front, Back: PWideChar; Stop: LongInt): Pointer; register;
var f, b: WideString;
begin
  f := Recolour(Front);  b := Recolour(Back);
  if f <> '' then Front := PWideChar(f);
  if b <> '' then Back := PWideChar(b);
  Result := TFnNew(gOrigNew)(Pos, Front, Back, Stop);
end;

procedure HkSet(Entry, Pos: Pointer; Front, Back: PWideChar); register;
var f, b: WideString;
begin
  f := Recolour(Front);  b := Recolour(Back);
  if f <> '' then Front := PWideChar(f);
  if b <> '' then Back := PWideChar(b);
  TFnSet(gOrigSet)(Entry, Pos, Front, Back);
end;

{ ---- collisions: which projectile hits ---- }

function HkFind(Self: Pointer): Pointer; register;
begin
  Result := TFnFind(gOrigFind)(Self);
  gHitSelf := Self;
end;

{ ---- damage: the player's armor / defence generator, the victim's reaction to the modification ---- }

procedure SetTicks(ship: Pointer; kind, ticks: LongInt);
var p: PLongInt;
begin
  p := PLongInt(PtrUInt(ship) + SHIP_BONUSTICKS + 4 * PtrUInt(kind));
  if p^ < ticks then p^ := ticks;
end;

procedure HkDamage(Self: Pointer; Amount: LongInt; Source: Pointer; Disrupt: LongInt); register;
var
  luck: Single; raised: Boolean; mask, rid: LongInt; ship, player: Pointer; armor, apct: LongInt; defK, mult: Double; isPlayer: Boolean;
begin
  raised := False;  luck := 1;  mask := gCtxMask;  rid := 0;
  if (mask = 0) and (gHitSelf <> nil) and (Source <> nil) and (PPointer(PtrUInt(gHitSelf) + OBJ_SOURCE)^ = Source) then
    mask := ObjMask(gHitSelf);
  { a piece of the laser ring: the victim is hurt once per volley (the other pieces that touch it in the same moment are absorbed) }
  if (gHitSelf <> nil) and (Source <> nil) and (PPointer(PtrUInt(gHitSelf) + OBJ_SOURCE)^ = Source) then rid := ObjTag(gHitSelf) shr 15;
  gHitSelf := nil;
  if rid <> 0 then
  begin
    if RingSeen(rid, Self) then Exit;
    RingMark(rid, Self);
  end;
  ship := PlayerArcadeShip;
  isPlayer := (Self = ship) and (ship <> nil);
  try
    EnsureCfg;
    if gEnabled and gDefence and isPlayer and (Source <> nil) and (Disrupt = 0) and (Amount > 0) then
    begin
      player := TFnPlayer(Pointer(gPlayerFn))();
      if player <> nil then
      begin
        defK := TFnDouble(Pointer(gGetDefFactor))(player);
        if defK < 0.1 then defK := 0.1;
        if defK > 1.5 then defK := 1.5;
        armor := TFnCount(Pointer(gGetArmor))(player);
        apct := Clamp(armor * gArmorPct, 0, gArmorMaxPct);
        Dbg('player hit: damage ' + IntToStr(Amount) + ' defence x' + Fx(defK) + ' armor ' + IntToStr(armor) + ' (' + IntToStr(apct) + '%)');
        Amount := Round(Amount * defK * (1 - apct / 100));
        if Amount < 1 then Amount := 1;
      end;
    end;
    if gEnabled and (mask <> 0) and (not isPlayer) then
    begin
      mult := 1;
      if (mask and (1 shl (VAR_DROP - 1))) <> 0 then mult := mult * (1 + gDropLuckPct / 100);
      if (mask and (1 shl (VAR_CARGO - 1))) <> 0 then mult := mult * (1 + gCargoLuckPct / 100);
      if mult <> 1 then
      begin
        luck := PSingle(PtrUInt(Self) + OBJ_LUCK)^;
        PSingle(PtrUInt(Self) + OBJ_LUCK)^ := luck * mult;
        raised := True;
      end;
    end;
  except
    GeLog('ab_weapons: exception while preparing the damage');
  end;
  try
    TFnDamage(gOrigDamage)(Self, Amount, Source, Disrupt);
  finally
    if raised then PSingle(PtrUInt(Self) + OBJ_LUCK)^ := luck;
  end;
  try
    if gEnabled and (mask <> 0) and (PLongInt(PtrUInt(Self) + HIT_HEALTH)^ > 0) and (gEffectsOnPlayer or (not isPlayer)) then
    begin
      Dbg('hit mask ' + IntToStr(mask) + ' victim ' + Who(isPlayer));
      if (mask and (1 shl (VAR_SLOW - 1))) <> 0 then SetTicks(Self, TICK_SLOW, gSlowTicks);
      if (mask and (1 shl (VAR_LOCK - 1))) <> 0 then SetTicks(Self, TICK_LOCK, gLockTicks);
      if ((mask and (1 shl (VAR_DROID - 1))) <> 0) and (not isPlayer) then
      begin
        PSingle(PtrUInt(Self) + OBJ_REGEN)^ := 0;
        PLongInt(PtrUInt(Self) + SHIP_BONUSTICKS + 4 * TICK_REGEN)^ := 0;
      end;
    end;
  except
    GeLog('ab_weapons: exception while applying the modification effects');
  end;
end;

function AbWeapons_Install: Boolean;
var n: LongInt;
begin
  Result := False;
  for n := 1 to 18 do
    if not GeSymsOk([Format('TabW%.2d.Advance', [n]), Format('TabW%.2d.Advance.slot', [n]),
                     Format('TabW%.2d.UpdateVisuals', [n]), Format('TabW%.2d.UpdateVisuals.slot', [n])]) then
    begin GeLog('ab_weapons: symbols of TabW' + IntToStr(n) + ' missing -> vanilla arcade weapons'); Exit; end;
  if not GeSymsOk(['TfAB.SyncWeaponInventory', 'TabW_FireAllWeapons', 'AB_WorldImage_New', 'AB_WorldImage_Set',
                   'TabShipAI.ApplyDamage', 'TabShip.FindNearestEnemy', 'TWeapon.GetDamageFlags', 'G_PlayerArcadeShip',
                   'TWeapon.GetShotCount', 'TWeapon.GetAttackCount', 'TWeapon.GetShotDelayFactor', 'TShip.GetTotalStatBonus',
                   'TShip.GetArmor', 'TShip.GetDefenseDamageFactor', 'AB_WeaponInitFromInfo', 'TabObject.FindCollision',
                   'TabShip.Advance', 'TShip.CalculateEngineSpeed', 'G_ItemDB', 'G_ItemDBCount', 'G_ArcadeObjFirst',
                   'G_ArcadeObjLast', 'G_ArcadeTickCell', 'G_StagedABShips', 'SE_ConvertToABShip', 'TShip.FindEquippedItemInSlot',
                   'F_TShip_IsEquipmentUsable', 'F_VarGetFloat', 'TWeapon.GetWeaponInfo', 'F_Player']) then
  begin GeLog('ab_weapons: symbols missing -> vanilla arcade weapons'); Exit; end;
  gGetFlags := GeSym('TWeapon.GetDamageFlags');
  gNearest := GeSym('TabShip.FindNearestEnemy');
  gPlayerShipVar := GeSym('G_PlayerArcadeShip');
  gPlayerFn := GeSym('F_Player');
  gGetShots := GeSym('TWeapon.GetShotCount');
  gGetAttacks := GeSym('TWeapon.GetAttackCount');
  gGetDelay := GeSym('TWeapon.GetShotDelayFactor');
  gTotalBonus := GeSym('TShip.GetTotalStatBonus');
  gGetArmor := GeSym('TShip.GetArmor');
  gGetDefFactor := GeSym('TShip.GetDefenseDamageFactor');
  gInitW := GeSym('AB_WeaponInitFromInfo');
  gEngineSpeed := GeSym('TShip.CalculateEngineSpeed');
  gItemDB := GeSym('G_ItemDB');
  gItemCount := GeSym('G_ItemDBCount');
  gObjFirst := GeSym('G_ArcadeObjFirst');
  gObjLast := GeSym('G_ArcadeObjLast');
  gTickCell := GeSym('G_ArcadeTickCell');
  gStaged := GeSym('G_StagedABShips');
  gVarGet := GeSym('F_VarGetFloat');
  gFindEq := GeSym('TShip.FindEquippedItemInSlot');
  gUsable := GeSym('F_TShip_IsEquipmentUsable');
  gInfoOf := GeSym('TWeapon.GetWeaponInfo');
  { custom_01 needs a few more symbols; without them it is simply not offered (the other 18 classes are unaffected) }
  gRingOk := GeSymsOk(['TabW14', 'TabW14.Create', 'TabW14.Launch', 'AB_ObjectAdd', 'F_MB_TSoundManager_Play', 'G_SoundManagerCell',
                       'G_ArcadeFirstSoundsCell']);
  if gRingOk then
  begin
    gW14Class := GeSym('TabW14');
    gCtor := GeSym('TabW14.Create');
    gLaunch := GeSym('TabW14.Launch');
    gObjAdd := GeSym('AB_ObjectAdd');
    gPlay := GeSym('F_MB_TSoundManager_Play');
    gSndCell := GeSym('G_SoundManagerCell');
    gFirstSndCell := GeSym('G_ArcadeFirstSoundsCell');
  end
  else GeLog('ab_weapons: symbols of custom_01 missing -> the weapon type 68 is not available');
  for n := 1 to 18 do
    if (PtrUInt(PPointer(GeSym(Format('TabW%.2d.Advance.slot', [n])))^) <> GeSym(Format('TabW%.2d.Advance', [n]))) or
       (PtrUInt(PPointer(GeSym(Format('TabW%.2d.UpdateVisuals.slot', [n])))^) <> GeSym(Format('TabW%.2d.UpdateVisuals', [n]))) then
    begin GeLog('ab_weapons: TabW' + IntToStr(n) + ' VMT slots are not vanilla (foreign hook?) -> not installed'); Exit; end;
  Result := True;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.Sync', GE_OWNER, GeSym('TfAB.SyncWeaponInventory'), '', @HkSync, @gOrigSync) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.Fire', GE_OWNER, GeSym('TabW_FireAllWeapons'), '', @HkFire, @gOrigFire) = GH_OK) and Result;
  for n := 1 to 18 do
  begin
    Result := (SolHookPtr(Api, 'AbWeapons.Advance' + IntToStr(n), GE_OWNER, GeSym(Format('TabW%.2d.Advance.slot', [n])),
                          GeSym(Format('TabW%.2d.Advance', [n])), HookA[n], @gOrigA[n]) = GH_OK) and Result;
    Result := (SolHookPtr(Api, 'AbWeapons.Visuals' + IntToStr(n), GE_OWNER, GeSym(Format('TabW%.2d.UpdateVisuals.slot', [n])),
                          GeSym(Format('TabW%.2d.UpdateVisuals', [n])), HookV[n], @gOrigV[n]) = GH_OK) and Result;
  end;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.ImageNew', GE_OWNER, GeSym('AB_WorldImage_New'), '', @HkNew, @gOrigNew) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.ImageSet', GE_OWNER, GeSym('AB_WorldImage_Set'), '', @HkSet, @gOrigSet) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.Damage', GE_OWNER, GeSym('TabShipAI.ApplyDamage'), '', @HkDamage, @gOrigDamage) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.Find', GE_OWNER, GeSym('TabObject.FindCollision'), '', @HkFind, @gOrigFind) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.ShipAdvance', GE_OWNER, GeSym('TabShip.Advance'), '', @HkShipAdvance, @gOrigShipAdv) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbWeapons.Convert', GE_OWNER, GeSym('SE_ConvertToABShip'), '', @HkConvert, @gOrigConvert) = GH_OK) and Result;
end;

end.
