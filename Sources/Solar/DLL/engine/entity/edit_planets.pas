unit edit_planets;
{ ============================================================================
  edit_planets -- script-driven removal of PLANETS:
    DeletePlanet(planet[, ships])   remove a planet (by pointer) from its star and free it; 1 on success, 0 if
                                    ignored/failed. Guards: the last planet of a star, the player's current planet,
                                    quest planets. Ships on the planet are launched (default) or destroyed; ships
                                    elsewhere that referenced it get a replacement planet / a reset order.
  Transcribed from the legacy GalaxyGrowth.pas (growgalaxy.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

procedure EditPlanets_Install;

implementation

uses Windows, sol_engine, gg_syms, gg_types, gg_calls, script_fns;

{ ============================================================================
  DeletePlanet(planet[, ships]): remove a planet (addressed by pointer) from
  its star and free it. Returns 1 on success, 0 if ignored/failed -- see
  growgalaxy.cpp's long header comment for the full model (why star.Planets
  compaction needs no separate reindex, which dangling ship references get
  fixed and which do not, the single-planet/player/quest guards).
  ============================================================================ }
const
  GG_DP_LAUNCH  = 0;
  GG_DP_DESTROY = 1;

procedure ShipForceTakeoff(sh, star, planet: Pointer);
var pos: array[0..1] of Single;
begin
  ShipCurPlanetP(sh)^ := nil;
  ShipCurRuinsP(sh)^  := nil;
  ShipCurStarP(sh)^   := star;
  ShipChangeStateC(sh, 0);
  OrbitPosC(planet, @pos[0]);
  ShipPosP(sh)[0] := pos[0];
  ShipPosP(sh)[1] := pos[1];
end;

function GgDeletePlanet(planetRef, mode: LongInt): LongInt; register;
var gal, stars, planet, star, planets, pl, replacement, thisShips, warr, rangers: Pointer;
    sh, st, ships: Pointer;
    nst, idx, i, nw, affected, fixHome, fixOrd, fixTarg, s, ns, nr: LongInt;
begin
  Result := 0;
  gal := LiveGalaxy;
  if gal = nil then Exit;
  stars := GalStars(gal);
  if stars = nil then Exit;
  nst := LCount(stars);

  planet := Pointer(PtrUInt(planetRef));
  if PtrUInt(planet) <= $10000 then Exit;
  { A script can keep a deleted planet's pointer. Compare it against live
    list entries before passing it to any engine routine that reads it. }
  star := nil;
  planets := nil;
  idx := -1;
  for i := 0 to nst - 1 do
  begin
    star := LGet(stars, i);
    if star = nil then Continue;
    planets := StarPlanets(star);
    if planets = nil then Continue;
    idx := TListIndexOfC(planets, planet);
    if idx >= 0 then Break;
  end;
  if idx < 0 then Exit;
  if LCount(planets) <= 1 then Exit;                       { single-planet guard }

  pl := PlayerShipC;
  if (pl <> nil) and (ShipCurPlanetP(pl)^ = planet) then Exit;   { player guard }

  if PlanetQuestNum(planet) >= 0 then Exit;                 { quest guard }

  if idx = 0 then replacement := LGet(planets, 1) else replacement := LGet(planets, idx - 1);

  { (1) evacuate every ship physically on the planet }
  thisShips := StarShips(star);
  warr := PlanetWarriors(planet);
  if (warr <> nil) and (thisShips <> nil) then
  begin
    nw := LCount(warr);
    for i := 0 to nw - 1 do
    begin
      sh := LGet(warr, i);
      if (sh <> nil) and (ShipCurPlanetP(sh)^ = planet) and (TListIndexOfC(thisShips, sh) < 0) then
        TListAddC(thisShips, sh);
    end;
  end;
  affected := 0;
  if thisShips <> nil then
  begin
    if mode = GG_DP_DESTROY then
    begin
      for i := LCount(thisShips) - 1 downto 0 do
      begin
        sh := LGet(thisShips, i);
        if (sh <> nil) and (ShipCurPlanetP(sh)^ = planet) then
        begin TListDeleteC(thisShips, i); ObjFreeC(sh); Inc(affected); end;
      end;
    end
    else
    begin
      ns := LCount(thisShips);
      for i := 0 to ns - 1 do
      begin
        sh := LGet(thisShips, i);
        if (sh <> nil) and (ShipCurPlanetP(sh)^ = planet) then
        begin ShipForceTakeoff(sh, star, planet); Inc(affected); end;
      end;
    end;
  end;

  { (2) galaxy-wide DATA-reference fix for ships NOT on this planet }
  fixHome := 0; fixOrd := 0; fixTarg := 0;
  for s := 0 to nst - 1 do
  begin
    st := LGet(stars, s);
    ships := nil;
    if st <> nil then ships := StarShips(st);
    if ships = nil then Continue;
    ns := LCount(ships);
    for i := 0 to ns - 1 do
    begin
      sh := LGet(ships, i);
      if sh = nil then Continue;
      if ShipHomePlanetP(sh)^ = planet then begin ShipHomePlanetP(sh)^ := replacement; Inc(fixHome); end;
      if ShipOrderObjP(sh)^   = planet then begin ShipOrderObjP(sh)^   := nil; ShipChangeStateC(sh, 0); Inc(fixOrd); end;
      if ShipTargPlanetP(sh)^ = planet then begin ShipTargPlanetP(sh)^ := replacement; Inc(fixTarg); end;
    end;
  end;
  { (3) rangers roam the whole galaxy (space, hyperspace, prison) }
  rangers := GalRangers(gal);
  if rangers <> nil then
  begin
    nr := LCount(rangers);
    for i := 0 to nr - 1 do
    begin
      sh := LGet(rangers, i);
      if sh = nil then Continue;
      if ShipHomePlanetP(sh)^ = planet then begin ShipHomePlanetP(sh)^ := replacement; Inc(fixHome); end;
      if ShipOrderObjP(sh)^   = planet then begin ShipOrderObjP(sh)^   := nil; ShipChangeStateC(sh, 0); Inc(fixOrd); end;
      if ShipTargPlanetP(sh)^ = planet then begin ShipTargPlanetP(sh)^ := replacement; Inc(fixTarg); end;
    end;
  end;

  { unlink from star.Planets -- TList.Delete COMPACTS, keeping the survivors
    contiguously indexed (the requested reindex); free via TObject's own VMT
    destructor. }
  TListDeleteC(planets, idx);
  ObjFreeC(planet);

  Result := 1;
end;

function Handler_DeletePlanet(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var planetRef, mode, res: LongInt;
begin
  if argCount >= 1 then planetRef := SvGetFlt(argArray[1]) else planetRef := 0;
  if argCount >= 2 then mode := SvGet(argArray[2]) else mode := 0;
  res := GgDeletePlanet(planetRef, mode);
  SvSet(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function PlanetsRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'DeletePlanet', @Handler_DeletePlanet);
  Result := 1;
end;

procedure EditPlanets_Install;
begin
  ScriptFns_AddRegistrar(@PlanetsRegistrar);
end;

end.
