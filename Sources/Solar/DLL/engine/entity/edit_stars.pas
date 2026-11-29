unit edit_stars;
{ ============================================================================
  edit_stars -- script-driven creation of STARS:
    CreateStar(Constellation[, Name][, Race][, nInhabited][, nUninhabited])
  adds a fully-initialised star (position inside the sector, properties, planets - some colonized by a race, relations
  to every ranger, distance tables) to a sector. A small sector value (< Cons.Count) is an INDEX, a large one a
  TConstellation POINTER. Transcribed from the legacy GalaxyGrowth.pas (growgalaxy.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

procedure EditStars_Install;

implementation

uses Windows, sol_engine, gg_syms, gg_types, gg_calls, galaxy_geometry, script_fns;

{ ============================================================================
  CreateStar(Constellation[, Name][, Race][, nInhabited][, nUninhabited]):
  add a fully-initialised star to a sector. sectorRef is accepted the same
  way as SectorToString / GalaxySectors: a small value (< Cons.Count) is a
  sector INDEX, a large value is a TConstellation POINTER.
  ============================================================================ }
{ "<StarName> <k>" via the engine's OLE allocator (SysReAllocStringLen), so
  the BSTR frees/serialises exactly like an engine name. }
procedure SetPlanetNameIndexed(planet, star: Pointer; idx1: LongInt);
var buf: array[0..159] of WideChar; n: LongInt; sn: PWideChar; slen: LongWord;
    i: LongWord; tmp: array[0..11] of WideChar; t, v: LongInt;
begin
  n := 0;
  sn := PWideChar(StarNameP(star)^);
  if sn <> nil then
  begin
    slen := PLongWord(PtrUInt(sn) - 4)^ shr 1;
    if slen > 140 then slen := 140;
    for i := 0 to slen - 1 do begin buf[n] := sn[i]; Inc(n); end;
  end;
  if n = 0 then
  begin
    buf[0] := 'P'; buf[1] := 'l'; buf[2] := 'a'; buf[3] := 'n'; buf[4] := 'e'; buf[5] := 't';
    n := 6;
  end;
  buf[n] := ' '; Inc(n);
  if idx1 > 0 then v := idx1 else v := 1;
  t := 0;
  while (v > 0) and (t < 11) do
  begin tmp[t] := WideChar(Ord('0') + (v mod 10)); Inc(t); v := v div 10; end;
  while t > 0 do begin Dec(t); buf[n] := tmp[t]; Inc(n); end;
  SysReallocBstr(Pointer(PtrUInt(planet) + $14), @buf[0], LongWord(n));
end;

{ the tail of TPlanet_InitAfterCreate: fill AttitudeList[rangerIdx] for every
  ranger that post-dates this planet's creation (a mid-game CreateStar/
  CreatePlanet skips the engine's own later fill pass -- see growgalaxy.cpp's
  long comment). Tops up only the missing tail (no-op if already sized). }
procedure InitPlanetRelations(planet: Pointer);
var gal, rangers, attList, ranger: Pointer; need, have, po, ro, i: LongInt; val: Byte;
begin
  gal := LiveGalaxy;
  if gal = nil then Exit;
  rangers := GalRangers(gal);
  attList := PlanetAttList(planet);
  if (rangers = nil) or (attList = nil) then Exit;
  need := LCount(rangers);
  have := LCount(attList);
  po := PlanetRaceP(planet)^; if LongWord(po) > 4 then po := 0;
  for i := have to need - 1 do
  begin
    ranger := LGet(rangers, i);
    ro := RangerRaceP(ranger)^; if LongWord(ro) > 4 then ro := 0;
    val := PByte(ADR_RaceAttitude + PtrUInt(8 * po + ro))^;
    TListAddC(attList, Pointer(PtrUInt(val)));
  end;
end;

{ turn an (uninhabited, Owner=None) CreatePlanet planet into a race-owned
  world: ownership + a valid government, refresh InNormalOwner, rebuild the
  ranger-relation list with the real race. }
procedure ColonizePlanet(planet: Pointer; race: LongInt);
var rel: Pointer;
begin
  if LongWord(race) > 4 then race := 0;
  PlanetOwnerP(planet)^ := Byte(race);
  PlanetRaceP(planet)^  := Byte(race);
  if PlanetGovP(planet)^ = 0 then PlanetGovP(planet)^ := 1;
  PlanetCalcParamC(planet);
  rel := PlanetAttList(planet);
  if rel <> nil then begin SetLCount(rel, 0); InitPlanetRelations(planet); end;
end;

function GgCreateStar(sectorRef: LongInt; nameWStr: Pointer; race, nInhab, nUninhab: LongInt): LongInt; register;
var gal, cons, stars, con, starCls, star, sp, galPlanetsList, p, sk: Pointer;
    ccount, i, found, total, k, rx, ry, sx, sy, placed, a, px, py, tooClose, ns, np: LongInt;
    seedR: Extended;
    published: Boolean;
begin
  Result := 0;
  if LongWord(race) > 4 then race := 0;
  if nInhab < 0 then nInhab := 0; if nInhab > 32 then nInhab := 32;
  if nUninhab < 0 then nUninhab := 0; if nUninhab > 32 then nUninhab := 32;
  total := nInhab + nUninhab;
  if total > 32 then begin total := 32; if nInhab > total then nInhab := total; end;
  if total < 1 then begin total := 1; nInhab := 0; nUninhab := 1; end;

  gal := LiveGalaxy;
  if gal = nil then Exit;
  cons := GalCons(gal);
  stars := GalStars(gal);
  if (cons = nil) or (stars = nil) or (LClass(stars) = nil) then Exit;
  if LCount(stars) <= 0 then Exit;

  ccount := LCount(cons);
  if LongWord(sectorRef) < LongWord(ccount) then
    con := LGet(cons, sectorRef)
  else
  begin
    con := Pointer(PtrUInt(sectorRef));
    found := 0;
    for i := 0 to ccount - 1 do if LGet(cons, i) = con then begin found := 1; Break; end;
    if found = 0 then Exit;
  end;
  starCls := PPointer(LGet(stars, 0))^;

  star := DConstruct(starCls, Pointer(F_TStarCreate));
  try
    TListAddC(stars, star);
  except
    ObjFreeC(star);
    raise;
  end;
  InitStarsC(con, star);

  rx := ConRectXP(con)^; ry := ConRectYP(con)^;
  sx := ConSizeXP(con)^; sy := ConSizeYP(con)^;
  placed := 0;
  a := 0;
  while (a < 200) and (placed = 0) do
  begin
    if sx > 0 then px := rx + RandIntC(0, sx - 1) else px := rx;
    if sy > 0 then py := ry + RandIntC(0, sy - 1) else py := ry;
    StarXP(star)^ := px; StarYP(star)^ := py;
    if not PtInSectorC(con, StarXP(star)) then begin Inc(a); Continue; end;
    if PtNearBndC(con, StarXP(star)) then begin Inc(a); Continue; end;
    tooClose := 0; ns := LCount(stars);
    for i := 0 to ns - 1 do
    begin
      sk := LGet(stars, i);
      if sk = star then Continue;
      if FDist(StarXP(star)^, StarYP(star)^, StarXP(sk)^, StarYP(sk)^) < 5.0 then
      begin tooClose := 1; Break; end;
    end;
    if tooClose = 0 then placed := 1;
    Inc(a);
  end;
  if placed = 0 then begin StarXP(star)^ := ConXP(con)^; StarYP(star)^ := ConYP(con)^; end;

  StarFonP(star)^ := RandIntC(0, 15);

  StarInitPropsC(star, 0);

  sp := StarPlanets(star);
  if sp <> nil then
  begin
    np := LCount(sp);
    for i := 0 to np - 1 do begin p := LGet(sp, i); if p <> nil then ObjFreeC(p); end;
    SetLCount(sp, 0);
  end;

  galPlanetsList := GalPlanets(gal);
  seedR := StarSafeRadius(star);
  if not (seedR > 0.0) then seedR := 150.0;
  for k := 0 to total - 1 do
  begin
    p := TPlanetCreateC;
    published := False;
    try
      if k = 0 then
      begin
        PlanetOrbitP(p)^ := seedR;
        if sp <> nil then
        begin
          TListAddC(sp, p);
          published := True;
        end;
      end;
      PlanetInitAfterC(p, star);
      if (k <> 0) and (sp <> nil) then
      begin
        TListAddC(sp, p);
        published := True;
      end;
      if galPlanetsList <> nil then TListAddC(galPlanetsList, p);
    except
      if not published then
      begin
        { Native TList.Add publishes before its notification callback. }
        if (sp = nil) or (TListIndexOfC(sp, p) < 0) then ObjFreeC(p);
      end;
      raise;
    end;
    SetPlanetNameIndexed(p, star, k + 1);
    if k < nInhab then ColonizePlanet(p, race);
  end;

  StarPrepareDayC(star);

  if nameWStr <> nil then WStrAsg(StarNameP(star), nameWStr);

  PLongInt(P_GalCntStars)^ := LCount(stars);

  { Star.StarDistances (+0x94) is a dynarray sized to Stars.Count at build time and
    consumers loop 0..Galaxy.Stars.Count-1 -> must be rebuilt for every star, else
    TTransport.BuildReachablePlanetQueue etc. read past the end (nil star, AV +0x2C). }
  GalRebuildStarDistC(gal);

  BuildConLinesC(con);

  Result := LongInt(star);
end;

function Handler_CreateStar(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var sector, race, nInhab, nUninhab, res: LongInt; name: Pointer;
begin
  if argCount >= 1 then sector := SvGetFlt(argArray[1]) else sector := -1;
  name := nil;
  try
    if argCount >= 2 then SvGetStr(argArray[2], @name);
    if argCount >= 3 then race := SvGet(argArray[3]) else race := 0;
    if argCount >= 4 then nInhab := SvGet(argArray[4]) else nInhab := 1;
    if argCount >= 5 then nUninhab := SvGet(argArray[5]) else nUninhab := 1;
    res := GgCreateStar(sector, name, race, nInhab, nUninhab);
  finally
    WStrClr(@name);
  end;
  SvSetInt(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function StarsRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'CreateStar', @Handler_CreateStar);
  Result := 1;
end;

procedure EditStars_Install;
begin
  ScriptFns_AddRegistrar(@StarsRegistrar);
end;

end.
