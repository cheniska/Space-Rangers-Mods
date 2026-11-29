unit ab_loadout;
(* ============================================================================
  ab_loadout -- modifications (acrins) on the weapons of the SYNTHETIC enemies of arcade battles (mod SolABLoadouts).

  The enemies of the hyperspace bubbles and of the black holes are built from nothing (TabSpace: TabShipAI.Create + TabShip.AddWeapon(Kind)):
  no items, so no acrins.  The campaign gives its NPC ships modifications when they are equipped (TPlanet.GenerateWeaponOffer ->
  SelectWeaponOfferSpecialMicroModule, gated by TShip.CanGenerateMicroModuleForLoadout); this unit applies the same rules to every weapon
  that TabShip.AddWeapon puts on an arcade ship of the AI:

    gate     share of modified weapons:  specials * 100 < Remap(Galaxy.TechLevel, 1..8 -> 0..100) * equipped       (Lang TechShare)
    roll     random 1..100 <= ChancePct (the campaign threshold, 30)
    pool     templates with Special=1, OnPlanets=1, allowed for the weapon type and for the owner (Lang Owner, 7 = pirate clan),
             Priority <= Ceiling (Galaxy.TechLevel / 8 * 100)
    pick     up to 11 random tries for a template whose Priority >= (highest priority in the pool - 40), like the planet

  The chosen template goes to the arcade weapon record through ab_weapons (AbWeapons_ApplyTemplate): the mask of WeaponMods flags and the
  stat bonuses relative to the weapon type.  Needs ABWeapons.Enable (mod SolABWeapons): without it nothing happens.

  Lang: ABLoadouts.Enable (0), ChancePct (30), Owner (7), TechShare (1), OnPlanetsOnly (1)
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function AbLoadout_Install: Boolean;

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, ab_weapons;

const
  SHIP_WCOUNT = $100;  SHIP_WEAPONS = $108;  WEAPON_SIZE = $30;
  OBJ_RANDOM = $80;
  { MicroModule template }
  TPL_SPECIALONLY = 0;  TPL_PRIORITY = 216;  TPL_OWNERMASK = 217;  TPL_ITEMTYPES = 229;  TPL_ONPLANETS = 252;
  GAL_TECH = 240;

type
  TFnAdd = procedure(Ship: Pointer; Kind: Byte); register;

var
  gOrigAdd: Pointer;
  gPlayerShipVar, gGalaxyVar: PtrUInt;
  gCfgRoot: Pointer = nil;
  gEnabled: Boolean = False;
  gChance: LongInt = 30;
  gOwner: LongInt = 7;
  gTechShare: Boolean = True;
  gOnPlanets: Boolean = True;
  gRng: LongWord = 2463534242;

procedure EnsureCfg;
begin
  if (gCfgRoot <> nil) and (LangRoot = gCfgRoot) then Exit;
  gCfgRoot := LangRoot;
  gEnabled := LangGetInt('ABLoadouts.Enable', 0) <> 0;
  gChance := LangGetInt('ABLoadouts.ChancePct', 30);
  if gChance < 0 then gChance := 0;
  if gChance > 100 then gChance := 100;
  gOwner := LangGetInt('ABLoadouts.Owner', 7);
  if gOwner < 0 then gOwner := 0;
  if gOwner > 7 then gOwner := 7;
  gTechShare := LangGetInt('ABLoadouts.TechShare', 1) <> 0;
  gOnPlanets := LangGetInt('ABLoadouts.OnPlanetsOnly', 1) <> 0;
end;

{ xorshift32; the state is seeded per weapon from the ship's own random state (which is only read, never advanced) }
function Rnd(lo, hi: LongInt): LongInt;
begin
  gRng := gRng xor (gRng shl 13);
  gRng := gRng xor (gRng shr 17);
  gRng := gRng xor (gRng shl 5);
  Result := lo + LongInt(gRng mod LongWord(hi - lo + 1));
end;

function Compatible(tp: PtrUInt; kind: LongInt; ceiling: LongInt): Boolean;
var itype: LongInt;
begin
  Result := False;
  if PByte(tp + TPL_SPECIALONLY)^ = 0 then Exit;
  if gOnPlanets and (PByte(tp + TPL_ONPLANETS)^ = 0) then Exit;
  if ((PByte(tp + TPL_OWNERMASK)^ shr gOwner) and 1) = 0 then Exit;
  itype := 50 + kind;
  if ((PByte(tp + TPL_ITEMTYPES + PtrUInt(itype shr 3))^ shr (itype and 7)) and 1) = 0 then Exit;
  if PByte(tp + TPL_PRIORITY)^ > ceiling then Exit;
  Result := True;
end;

procedure Decide(ship, w: Pointer; kind, idx: LongInt);
var
  galaxy: Pointer;
  tl, specials, i, n, cnt, ceiling, maxPri, minPri, tries, cand, chosen: LongInt;
  pct: Double;
  pool: array of LongInt;
  tp: PtrUInt;
begin
  galaxy := PPointer(gGalaxyVar)^;
  if galaxy = nil then Exit;
  tl := PByte(PtrUInt(galaxy) + GAL_TECH)^;
  if gTechShare then
  begin
    specials := 0;
    for i := 0 to idx - 1 do
      if AbWeapons_HasSpecial(Pointer(PtrUInt(ship) + SHIP_WEAPONS + PtrUInt(i) * WEAPON_SIZE)) then Inc(specials);
    pct := (tl - 1) / 7 * 100;
    if pct < 0 then pct := 0;
    if pct > 100 then pct := 100;
    if not (specials * 100 < pct * (idx + 1)) then Exit;
  end;
  gRng := PLongWord(PtrUInt(ship) + OBJ_RANDOM)^ xor (LongWord(idx + 1) * 2654435761) xor (LongWord(kind) * 40503);
  if gRng = 0 then gRng := 2463534242;
  if Rnd(1, 100) > gChance then Exit;
  ceiling := Round(tl * 100 / 8);
  cnt := AbTemplateCount;
  SetLength(pool, 0);
  n := 0;
  maxPri := 0;
  for i := 0 to cnt - 1 do
  begin
    tp := AbTemplatePtr(i);
    if (tp <> 0) and Compatible(tp, kind, ceiling) then
    begin
      SetLength(pool, n + 1);
      pool[n] := i;
      Inc(n);
      if PByte(tp + TPL_PRIORITY)^ > maxPri then maxPri := PByte(tp + TPL_PRIORITY)^;
    end;
  end;
  if n = 0 then Exit;
  minPri := maxPri - 40;
  if minPri < 0 then minPri := 0;
  chosen := -1;
  for tries := 0 to 10 do
  begin
    cand := pool[Rnd(0, n - 1)];
    if PByte(AbTemplatePtr(cand) + TPL_PRIORITY)^ >= minPri then begin chosen := cand; Break; end;
  end;
  if chosen >= 0 then AbWeapons_ApplyTemplate(w, kind, chosen);
end;

procedure HkAddWeapon(Ship: Pointer; Kind: Byte); register;
var before, after: LongInt;
begin
  before := PLongInt(PtrUInt(Ship) + SHIP_WCOUNT)^;
  TFnAdd(gOrigAdd)(Ship, Kind);
  try
    EnsureCfg;
    if (not gEnabled) or (not AbWeapons_Active) then Exit;
    if Ship = PPointer(gPlayerShipVar)^ then Exit;
    after := PLongInt(PtrUInt(Ship) + SHIP_WCOUNT)^;
    if (after <> before + 1) or (after < 1) or (after > 5) or (Kind > 17) then Exit;       { the original refused (5 weapons) }
    Decide(Ship, Pointer(PtrUInt(Ship) + SHIP_WEAPONS + PtrUInt(before) * WEAPON_SIZE), Kind, before);
  except
    GeLog('ab_loadout: exception while giving a modification to an arcade weapon -> vanilla weapon');
  end;
end;

function AbLoadout_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['TabShip.AddWeapon', 'G_PlayerArcadeShip', 'P_Galaxy']) then
  begin GeLog('ab_loadout: symbols missing -> vanilla enemies'); Exit; end;
  gPlayerShipVar := GeSym('G_PlayerArcadeShip');
  gGalaxyVar := GeSym('P_Galaxy');
  Result := SolHookEntryAuto(Api, 'AbLoadout.AddWeapon', GE_OWNER, GeSym('TabShip.AddWeapon'), '', @HkAddWeapon, @gOrigAdd) = GH_OK;
end;

end.
