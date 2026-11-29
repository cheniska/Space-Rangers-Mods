unit edit_sectors;
{ ============================================================================
  edit_sectors -- script-driven editing of the galaxy's SECTORS:
    CreateSector(ClusterIndex[, Name])  add an empty sector to a cluster and rebuild that cluster's Voronoi diagram
                                        (returns the new TConstellation pointer, or 0)
    SetSectorName(sector, Name)         a sector has NO name field: its displayed name is resolved by list index from
                                        Lang via Galaxy_SectorToString_new (the chokepoint of 40+ call sites); added
                                        arms use Constellations.Name.<text ID>.<local index>, and runtime custom names
                                        are kept here (con -> WideString) with priority over Lang
  Session-scoped. Transcribed from the legacy GalaxyGrowth.pas (growgalaxy.cpp); the resolver hook is a SolHook
  detour (the displaced 6-byte prologue runs in SolHook's trampoline).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function EditSectors_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, gg_resolve, galaxy_geometry,
     arms_config, script_fns;

var
  gOrigSecName: Pointer = nil;     { trampoline: displaced `push ebp; mov ebp,esp; add esp,-18h` }

{ ============================================================================
  Custom sector names. A sector (TConstellation) has NO name field -- its
  displayed name is resolved purely by list index from Lang via
  Galaxy_SectorToString_new (the sole chokepoint for every sector-name
  display -- 40+ call sites), so a runtime-created/renamed sector's custom
  name is kept here (con -> WideString) and that resolver is hooked: if con
  is in the table, its name overrides the Lang lookup. Session-scoped, like
  the sets above.
  ============================================================================ }
const
  MAX_SEC_NAMES = 512;
type
  TSecNameEntry = record con, name: Pointer; end;
var
  gSecNames: array[0..MAX_SEC_NAMES-1] of TSecNameEntry;
  gSecNameCount: LongInt = 0;
  gSecNamesLock: TRTLCriticalSection;
  gOrigSectorDestroy: Pointer = nil;

type TFnSectorDestroy = procedure(Self: Pointer; Flags: Byte); register;

procedure SetSectorName(con, nameWStr: Pointer);
var i: LongInt;
begin
  if (con = nil) or (nameWStr = nil) then Exit;
  EnterCriticalSection(gSecNamesLock);
  try
    for i := 0 to gSecNameCount - 1 do
      if gSecNames[i].con = con then begin WStrAsg(@gSecNames[i].name, nameWStr); Exit; end;
    if gSecNameCount < MAX_SEC_NAMES then
    begin
      gSecNames[gSecNameCount].con := con;
      gSecNames[gSecNameCount].name := nil;
      WStrAsg(@gSecNames[gSecNameCount].name, nameWStr);
      Inc(gSecNameCount);
    end;
  finally
    LeaveCriticalSection(gSecNamesLock);
  end;
end;

procedure HkSectorDestroy(Self: Pointer; Flags: Byte); register;
var i: LongInt;
begin
  EnterCriticalSection(gSecNamesLock);
  try
    for i := 0 to gSecNameCount - 1 do
      if gSecNames[i].con = Self then
      begin
        WStrClr(@gSecNames[i].name);
        Dec(gSecNameCount);
        gSecNames[i] := gSecNames[gSecNameCount];
        gSecNames[gSecNameCount].con := nil;
        gSecNames[gSecNameCount].name := nil;
        Break;
      end;
  finally
    LeaveCriticalSection(gSecNamesLock);
  end;
  TFnSectorDestroy(gOrigSectorDestroy)(Self, Flags);
end;

procedure ResetSectorNames(A, B: PtrUInt); cdecl;
begin
  EnterCriticalSection(gSecNamesLock);
  try
    while gSecNameCount > 0 do
    begin
      Dec(gSecNameCount);
      WStrClr(@gSecNames[gSecNameCount].name);
      gSecNames[gSecNameCount].con := nil;
    end;
  finally
    LeaveCriticalSection(gSecNamesLock);
  end;
end;

function LookupSectorName(con: Pointer): Pointer; register;
var i, n, arm, localIndex: LongInt; gal, cons, current: Pointer; id: WideString;
begin
  Result := nil;
  { A named arm owns its own sector-name pool. The stock resolver uses the
    absolute Constellations list index, which changes when other mods add arms. }
  if (PtrUInt(con) < $10000) or (GgGetGalaxyCount < 2) then Exit;
  arm := GgArmIndexForX(ConXP(con)^, MAPXVal);
  if arm <= 0 then Exit;
  id := GgGetArmId(arm);
  if id = '' then Exit;  { legacy numeric arms keep the stock resolver }
  gal := LiveGalaxy;
  if PtrUInt(gal) < $10000 then Exit;
  cons := GalCons(gal);
  if PtrUInt(cons) < $10000 then Exit;
  n := LCount(cons);
  if (n <= 0) or (n > 4096) then Exit;
  localIndex := 0;
  for i := 0 to n - 1 do
  begin
    current := LGet(cons, i);
    if PtrUInt(current) < $10000 then Continue;
    if GgArmIndexForX(ConXP(current)^, MAPXVal) = arm then Inc(localIndex);
    if current = con then
    begin
      Result := LangGetStr('Constellations.Name.' + id + '.' + GeIntToWS(localIndex));
      Exit;  { absent text falls back to the stock numeric lookup }
    end;
  end;
end;

function TryCopySectorName(con, outName: Pointer): Boolean; register;
var i: LongInt; name: Pointer;
begin
  EnterCriticalSection(gSecNamesLock);
  try
    for i := 0 to gSecNameCount - 1 do
      if gSecNames[i].con = con then
      begin
        WStrAsg(outName, gSecNames[i].name);
        Exit(True);
      end;
  finally
    LeaveCriticalSection(gSecNamesLock);
  end;
  name := LookupSectorName(con);
  Result := name <> nil;
  if Result then WStrAsg(outName, name);
end;

{ Native arguments: EAX=sector, EDX=out WideString. }
procedure SectorNameHook; assembler; nostackframe;
asm
  push edx
  push eax
  call TryCopySectorName
  test al, al
  pop eax
  pop edx
  jz @passthru
  xor eax, eax
  ret
@passthru:
  jmp dword ptr [gOrigSecName]
end;

{ origin-space snapshot of the cluster's existing stars, gathered before seed
  placement: position (minus the cluster base-X) and the distance to the
  star's OWN seed. A candidate new seed N "captures" star S iff
  dist(S,N) < S's own seed distance. }
const MAX_CLUSTER_STARS = 8192;
var
  gCsX, gCsY, gCsOwn: array[0..MAX_CLUSTER_STARS-1] of Single;
  gCsN: LongInt = 0;

procedure GatherClusterStars(gal, cons: Pointer; nExisting: LongInt; baseX: Single);
var stars, st, con: Pointer; ns, i, k, own: LongInt; sx, sy: Single;
begin
  gCsN := 0;
  stars := GalStars(gal);
  if stars = nil then Exit;
  ns := LCount(stars);
  i := 0;
  while (i < ns) and (gCsN < MAX_CLUSTER_STARS) do
  begin
    st := LGet(stars, i);
    con := nil;
    if st <> nil then con := StarCon(st);
    if con <> nil then
    begin
      own := -1;
      for k := 0 to nExisting - 1 do
        if LGet(cons, k) = con then begin own := k; Break; end;
      if own >= 0 then
      begin
        sx := StarXP(st)^ - baseX;
        sy := StarYP(st)^;
        gCsX[gCsN] := sx; gCsY[gCsN] := sy;
        gCsOwn[gCsN] := FDist(sx, sy, ConXP(con)^, ConYP(con)^);
        Inc(gCsN);
      end;
    end;
    Inc(i);
  end;
end;

{ count cluster stars a seed at (px,py) would pull into its cell (captured
  when strictly nearer than the star's own seed; a small relative margin
  absorbs the region-growing discretisation vs. an ideal Voronoi). }
function SeedSteals(px, py: Double): LongInt;
var i: LongInt; d: Extended;
begin
  Result := 0;
  for i := 0 to gCsN - 1 do
  begin
    d := FDist(Single(px), Single(py), gCsX[i], gCsY[i]);
    if d < gCsOwn[i] * 1.05 then Inc(Result);
  end;
end;

{ choose a seed centre for a new sector: prefer a point that steals no
  existing cluster star, then the clearest from existing seeds. Returns the
  number of stars the chosen seed still captures (0 = clean). Call
  GatherClusterStars first. }
function PlaceNewSeed(newCon, cons: Pointer; nExisting, mapx, mapy: LongInt): LongInt;
var nSec: LongInt; cs, border: Extended; spanX, spanY: LongInt;
    bestX, bestY, bestMin, mind, px, py, d: Extended;
    bestSteals, steals, t, k: LongInt; c: Pointer;
begin
  nSec := nExisting + 1;
  cs := Sqrt(Extended(mapy) * mapy / nSec) * 0.75;
  border := cs * 0.4; if border < 2.0 then border := 2.0;
  spanX := mapx - 1 - 2 * Trunc(border); if spanX < 1 then spanX := 1;
  spanY := mapy - 1 - 2 * Trunc(border); if spanY < 1 then spanY := 1;

  bestX := mapx * 0.5; bestY := mapy * 0.5; bestMin := -1.0;
  bestSteals := $7FFFFFFF;
  for t := 0 to 399 do
  begin
    px := border + RandIntC(0, spanX);
    py := border + RandIntC(0, spanY);
    if nExisting = 0 then begin bestX := px; bestY := py; bestSteals := 0; Break; end;
    mind := 1e30;
    for k := 0 to nExisting - 1 do
    begin
      c := LGet(cons, k);
      d := FDist(Single(px), Single(py), ConXP(c)^, ConYP(c)^);
      if d < mind then mind := d;
    end;
    steals := SeedSteals(px, py);
    if (steals < bestSteals) or ((steals = bestSteals) and (mind > bestMin)) then
    begin bestSteals := steals; bestMin := mind; bestX := px; bestY := py; end;
    if (steals = 0) and (mind >= cs) and (mind >= 7.0) then Break;
  end;
  ConXP(newCon)^ := bestX;
  ConYP(newCon)^ := bestY;
  if bestSteals = $7FFFFFFF then Result := 0 else Result := bestSteals;
end;

{ ============================================================================
  CreateSector(ClusterIndex[, Name]): add an empty sector to a cluster and
  rebuild its Voronoi diagram. Returns the new sector's TConstellation
  pointer (the engine's script representation of a sector), or 0 on failure.
  ============================================================================ }
function GgCreateSector(clusterIdx: LongInt; nameWStr: Pointer): LongInt; register;
var gal, masterCons, storyCon, tempCons, newCon, c, stars, st, con: Pointer;
    gc, mapx, mapy, homeX, homeY, baseX, mc, i, nExisting, newIdx, tc, ns, k, wouldSteal: LongInt;
    cc: LongInt;
begin
  Result := -1;
  gal := LiveGalaxy;
  if gal = nil then Exit;
  masterCons := GalCons(gal);
  if (masterCons = nil) or (LClass(masterCons) = nil) then Exit;

  gc := GgGetGalaxyCount;
  if (clusterIdx < 0) or (clusterIdx >= gc) then Exit;

  homeX := MAPXVal; homeY := MAPYVal;
  mapx := GgGetArmSizeX(clusterIdx, homeX);
  mapy := GgGetArmSizeY(clusterIdx, homeY);
  baseX := GgArmOriginX(clusterIdx, homeX);

  storyCon := StorySectorCon(masterCons);
  tempCons := TObjectCreateC(LClass(masterCons));
  try
    mc := LCount(masterCons);
    for i := 0 to mc - 1 do
    begin
      c := LGet(masterCons, i);
      if c = storyCon then Continue;
      cc := GgArmIndexForX(ConXP(c)^, MAPXVal);
      if cc = clusterIdx then TListAddC(tempCons, c);
    end;
    nExisting := LCount(tempCons);

    newCon := TConsCreateC;
    try
      TListAddC(masterCons, newCon);
    except
      ObjFreeC(newCon);
      raise;
    end;
    TListAddC(tempCons, newCon);
    newIdx := LCount(masterCons) - 1;

    tc := LCount(tempCons);
    for i := 0 to tc - 1 do ClearListsC(LGet(tempCons, i));

    TranslateSeeds(tempCons, 0, nExisting, -baseX);
    GatherClusterStars(gal, tempCons, nExisting, baseX);
    wouldSteal := PlaceNewSeed(newCon, tempCons, nExisting, mapx, mapy);

    try
      PLongInt(P_LangMapX)^ := mapx;
      PLongInt(P_LangMapY)^ := mapy;
      GalConsP(gal)^ := tempCons;
      GalNSecP(gal)^ := LCount(tempCons);
      RebuildVoronoi(gal, tempCons, mapx, mapy);
    finally
      GalConsP(gal)^ := masterCons;
      GalNSecP(gal)^ := LCount(masterCons);
      PLongInt(P_LangMapX)^ := homeX;
      PLongInt(P_LangMapY)^ := homeY;
    end;

    TranslateFull(tempCons, 0, LCount(tempCons), baseX);

    stars := GalStars(gal);
    if stars <> nil then
    begin
      ns := LCount(stars);
      for i := 0 to ns - 1 do
      begin
        st := LGet(stars, i);
        con := nil;
        if st <> nil then con := StarCon(st);
        if con = nil then Continue;
        for k := 0 to nExisting - 1 do
          if LGet(tempCons, k) = con then begin InitStarsC(con, st); Break; end;
      end;
    end;

    BuildDistListC(gal);

    for i := 0 to LCount(tempCons) - 1 do BuildConLinesC(LGet(tempCons, i));

    { verify the new cell stole no foreign star (diagnostic only; place_new_seed
      already keeps this at 0 when the cluster has room) }
    k := 0;
    if stars <> nil then
    begin
      ns := LCount(stars);
      for i := 0 to ns - 1 do
      begin
        st := LGet(stars, i);
        if (st = nil) or (StarCon(st) = newCon) then Continue;
        if PtInSectorC(newCon, StarXP(st)) then Inc(k);
      end;
    end;

    SetSectorName(newCon, nameWStr);

    { HomeDistanceTier is only computed at new-game; the new sector would stay at 0
      ("next to home") and neighbours' borders changed. The routine is the sole
      writer of the field and reads Player.HomePlanet -> guard on a live player. }
    if PlayerShipC <> nil then GalConTiersC(gal);

    Result := LongInt(newCon);
  finally
    { The view holds borrowed constellations, even if its class is TObjectList. }
    if LCount(tempCons) <> 0 then
      FillChar(LBase(tempCons)^, LCount(tempCons) * SizeOf(Pointer), 0);
    ObjFreeC(tempCons);
  end;
end;

function Handler_CreateSector(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var cluster: LongInt; name: WideString; res: LongInt;
begin
  if argCount >= 1 then cluster := SvGet(argArray[1]) else cluster := 0;
  if argCount >= 2 then SvGetStr(argArray[2], @name);
  res := GgCreateSector(cluster, Pointer(name));
  SvSetInt(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function Handler_SetSectorName(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var sector: LongInt; name: WideString; gal, con: Pointer;
begin
  if argCount >= 1 then sector := SvGetFlt(argArray[1]) else sector := -1;
  if argCount >= 2 then SvGetStr(argArray[2], @name);
  gal := LiveGalaxy;
  con := nil;
  if gal <> nil then con := ResolveSector(gal, sector);
  if con <> nil then SetSectorName(con, Pointer(name));
  SvSetInt(argArray[0], LongInt(con));
  Result := LongInt(argArray[0]);
end;

function SectorsRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'CreateSector',  @Handler_CreateSector);
  RegisterScriptFn(registry, 'SetSectorName', @Handler_SetSectorName);
  Result := 2;
end;

function EditSectors_Install: Boolean;
begin
  Result := False;
  if not GgSymsResolve(['F_BuildConLines', 'F_BuildDistList', 'F_ClearLists', 'F_GalConTiers',
    'F_InitStars', 'F_Player', 'F_PointInSector', 'F_RandInt', 'F_TListAdd', 'F_TObjectCreate', 'F_TObjectFree',
    'F_TPoly2DCreate', 'F_TConsCreate', 'F_WStrAsg', 'F_WStrClr', 'P_Galaxy',
    'P_LangMapX', 'P_LangMapY', 'P_META_CONS', 'P_META_POLY', 'SITE_SECTORNAME_ADDR']) then
  begin GeLog('edit_sectors: symbols missing -> no sector editing'); Exit; end;
  Result := SolHookEntryAuto(Api, 'EditSectors.SectorToString', GE_OWNER, SITE_SECTORNAME_ADDR, '',
                             @SectorNameHook, @gOrigSecName) = GH_OK;
  if (gOrigSectorDestroy = nil) and (GeSym('TConstellation.Destroy') <> 0) then
    SolHookEntryAuto(Api, 'EditSectors.Destroy', GE_OWNER, GeSym('TConstellation.Destroy'), '',
      @HkSectorDestroy, @gOrigSectorDestroy);
  if gOrigSectorDestroy = nil then
  begin
    GeOn(EV_NEWGAME_THREAD, @ResetSectorNames);
    GeOn(EV_GALAXY_LOADED, @ResetSectorNames);
  end;
  ScriptFns_AddRegistrar(@SectorsRegistrar);
end;

initialization
  InitializeCriticalSection(gSecNamesLock);
finalization
  DeleteCriticalSection(gSecNamesLock);
end.
