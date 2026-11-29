unit map_hide;
{ ============================================================================
  map_hide -- remove a sector (cell + teal grid + LinesColor figure + name) or a star (icon + name) from the
  galaxy-map render (script-driven, reversible, session-scoped):  HideSector(sector, on)  HideStar(star, on).
  con+0x9 cannot be repurposed (60+ unrelated gameplay callers), so three render hooks skip a hidden item:
    * the sector fill/grid/lines loop   * the sector NAME loop   * the star-icon loop (the call of the star's
      "visible" predicate: a hidden star answers 0).
  On every toggle the geometry is REBUILT too (a hidden sector's neighbours grow into its space, a hidden star's
  connecting line disappears): RebuildClusterHidden / RebuildConLinesVisible.
  The sector hooks are SolHook detours (7 displaced bytes, no relative operands) with a second target for the
  hidden case (a symbol of the table); the star hook is a call-site replacement.
  Transcribed from the legacy GalaxyGrowth.pas.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function MapHide_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, gg_syms, gg_types, gg_calls, gg_resolve, ptr_sets,
     galaxy_geometry, arms_config, script_fns;

const
  MAX_ISO = 1024;

var
  gHideStars: array[0..MAX_ISO - 1] of Pointer; gHideStarsN: LongInt = 0;
  gHideSecs:  array[0..MAX_ISO - 1] of Pointer; gHideSecsN: LongInt = 0;
  gOrigBody: Pointer = nil;        { trampoline: displaced `mov eax,[ebp-18h]; cmp byte ptr [eax+9],0` @ the body loop }
  gOrigName: Pointer = nil;        { ... @ the name loop }
  gSkipBody: Pointer = nil;        { where a hidden sector's body continues }
  gSkipName: Pointer = nil;        { where a hidden sector's name continues }
  gStarVisibleOrig: Pointer = nil; { the engine's star "visible" predicate }

{ ============================================================================
  Hide: remove a sector (cell + teal grid + LinesColor figure + name) or a
  star (icon + name) from the galaxy-map render. Reversible + session-scoped,
  exactly like isolation. See growgalaxy.cpp's long header comment for why
  con+0x9 cannot be repurposed (60+ unrelated gameplay callers).
  ============================================================================ }
function SectorHidden(con: Pointer): LongBool; register;
begin Result := (gHideSecsN > 0) and SetHas(gHideSecs, gHideSecsN, con); end;

function StarHidden(star: Pointer): LongBool; register;
var con: Pointer;
begin
  Result := False;
  if star = nil then Exit;
  if (gHideStarsN > 0) and SetHas(gHideStars, gHideStarsN, star) then begin Result := True; Exit; end;
  if gHideSecsN > 0 then
  begin
    con := StarCon(star);
    if (con <> nil) and SetHas(gHideSecs, gHideSecsN, con) then Result := True;
  end;
end;

{ sector fill/grid/lines loop: con is already in the frame slot [ebp-30h] (BUILD-SPECIFIC FACT, 2026-10-06 O+: it was [ebp-18h]
  before; the install pattern pins the slot: `mov eax,[ebp-30h]; cmp byte [eax+9],0`). }
procedure HideSectorBodyHook; assembler; nostackframe;
asm
  mov  eax, [ebp-030h]
  call SectorHidden
  test eax, eax
  jnz  @hide_it
  jmp  dword ptr [gOrigBody]       { the trampoline redoes the cmp (flags for the following jz) and resumes }
@hide_it:
  jmp  dword ptr [gSkipBody]       { skip the whole sector body }
end;

{ sector NAME loop (same 7-byte shape, same slot). }
procedure HideSectorNameHook; assembler; nostackframe;
asm
  mov  eax, [ebp-030h]
  call SectorHidden
  test eax, eax
  jnz  @hide_it
  jmp  dword ptr [gOrigName]
@hide_it:
  jmp  dword ptr [gSkipName]
end;

{ star icon loop: replaces `call StarVisible` (star in EAX, AL = visible). A hidden star answers 0 so the jz after
  the call skips it; every other star goes to the engine's own predicate with registers/stack intact. }
procedure HideStarHook; assembler; nostackframe;
asm
  push eax
  call StarHidden                 { EAX = star }
  test eax, eax
  pop  eax                        { restore the star (flags untouched by pop) }
  jnz  @hidden
  jmp  dword ptr [gStarVisibleOrig]
@hidden:
  xor  eax, eax
  ret
end;

{ rebuild a sector's constellation lines (con+0x44) from its CURRENTLY
  VISIBLE stars: BuildConLines draws segments from con.Stars (con+0x18), so a
  temporary con.Stars omitting hidden stars drops their segments; the real
  list is restored after. }
procedure RebuildConLinesVisible(con: Pointer);
var stars, tmp, st: Pointer; n, i, hidden: LongInt;
begin
  if con = nil then Exit;
  stars := ConStars(con);
  if stars = nil then Exit;
  n := LCount(stars);
  hidden := 0;
  for i := 0 to n - 1 do
    if StarHidden(LGet(stars, i)) then begin hidden := 1; Break; end;
  if hidden = 0 then begin BuildConLinesC(con); Exit; end;   { all visible -> normal build }

  tmp := TObjectCreateC(LClass(stars));
  try
    for i := 0 to n - 1 do
    begin
      st := LGet(stars, i);
      if not StarHidden(st) then TListAddC(tmp, st);
    end;
    TGgCon(con).Stars := tmp;
    BuildConLinesC(con);
  finally
    TGgCon(con).Stars := stars;
    ObjFreeC(tmp);
  end;
end;

{ rebuild a cluster's Voronoi from its CURRENTLY VISIBLE sectors -- same
  origin-space rebuild as GgCreateSector, but the seed set EXCLUDES hidden
  sectors and no new seed is placed. A hidden sector keeps its (never-drawn)
  stale geometry and its stars keep Constellation(+0xD0)=itself, so they stay
  icon-hidden. Run on every HideSector toggle to re-derive the cluster. }
procedure RebuildClusterHidden(clusterIdx: LongInt);
var gal, masterCons, storyCon, tempCons, c, stars, st, con: Pointer;
    mapx, mapy, homeX, homeY, baseX, mc, masterCount, i, n, ns, k, cc: LongInt;
begin
  gal := LiveGalaxy;
  if gal = nil then Exit;
  masterCons := GalCons(gal);
  if (masterCons = nil) or (LClass(masterCons) = nil) then Exit;

  homeX := MAPXVal; homeY := MAPYVal;
  mapx := GgGetArmSizeX(clusterIdx, homeX);
  mapy := GgGetArmSizeY(clusterIdx, homeY);
  baseX := GgArmOriginX(clusterIdx, homeX);

  storyCon := StorySectorCon(masterCons);          { never rebuild Дицея }
  tempCons := TObjectCreateC(LClass(masterCons));
  try
    mc := LCount(masterCons);
    for i := 0 to mc - 1 do
    begin
      c := LGet(masterCons, i);
      if c = storyCon then Continue;
      cc := GgArmIndexForX(ConXP(c)^, MAPXVal);
      if (cc = clusterIdx) and (not SectorHidden(c)) then TListAddC(tempCons, c);
    end;
    n := LCount(tempCons);
    if n < 1 then Exit;                             { whole cluster hidden }

    for i := 0 to n - 1 do ClearListsC(LGet(tempCons, i));
    TranslateSeeds(tempCons, 0, n, -baseX);

    masterCount := GalNSecP(gal)^;
    try
      PLongInt(P_LangMapX)^ := mapx;
      PLongInt(P_LangMapY)^ := mapy;
      GalConsP(gal)^ := tempCons;
      GalNSecP(gal)^ := n;
      RebuildVoronoi(gal, tempCons, mapx, mapy);
    finally
      GalConsP(gal)^ := masterCons;
      GalNSecP(gal)^ := masterCount;
      PLongInt(P_LangMapX)^ := homeX;
      PLongInt(P_LangMapY)^ := homeY;
    end;

    TranslateFull(tempCons, 0, n, baseX);

    { restore each visible cluster star's sector membership via its +0xD0
      (hidden sectors' stars are absent from tempCons, so they stay assigned
      to their hidden sector and remain icon-hidden) }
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
        for k := 0 to n - 1 do
          if LGet(tempCons, k) = con then begin InitStarsC(con, st); Break; end;
      end;
    end;
    BuildDistListC(gal);
    for i := 0 to n - 1 do RebuildConLinesVisible(LGet(tempCons, i));
  finally
    ObjFreeC(tempCons);
  end;
end;

function Handler_HideSector(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var sector, on_, clusterIdx: LongInt; gal, con: Pointer;
begin
  if argCount < 2 then begin Result := LongInt(argArray[0]); Exit; end;
  sector := SvGetFlt(argArray[1]);
  on_ := SvGet(argArray[2]);
  gal := LiveGalaxy;
  con := nil;
  if gal <> nil then con := ResolveSector(gal, sector);
  if con <> nil then
  begin
    if on_ <> 0 then SetAdd(gHideSecs, gHideSecsN, con) else SetDel(gHideSecs, gHideSecsN, con);
    clusterIdx := GgArmIndexForX(ConXP(con)^, MAPXVal);
    RebuildClusterHidden(clusterIdx);
  end;
  SvSetInt(argArray[0], LongInt(con));
  Result := LongInt(argArray[0]);
end;

function Handler_HideStar(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var starRef, on_: LongInt; gal, star: Pointer;
begin
  if argCount < 2 then begin Result := LongInt(argArray[0]); Exit; end;
  starRef := SvGetFlt(argArray[1]);
  on_ := SvGet(argArray[2]);
  gal := LiveGalaxy;
  star := nil;
  if gal <> nil then star := ResolveStar(gal, starRef);
  if star <> nil then
  begin
    if on_ <> 0 then SetAdd(gHideStars, gHideStarsN, star) else SetDel(gHideStars, gHideStarsN, star);
    RebuildConLinesVisible(StarCon(star));
  end;
  SvSetInt(argArray[0], LongInt(star));
  Result := LongInt(argArray[0]);
end;

function HideRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'HideSector', @Handler_HideSector);
  RegisterScriptFn(registry, 'HideStar',   @Handler_HideStar);
  Result := 2;
end;

function MapHide_Install: Boolean;
const
  LoopPattern = '8B 45 D0 80 78 09 00';   { mov eax,[ebp-30h]; cmp byte[eax+9],0 }
var r1, r2, r3: LongInt;
begin
  Result := False;
  if not GgSymsResolve(['F_BuildConLines', 'F_BuildDistList', 'F_ClearLists', 'F_InitStars',
    'F_StarVisible', 'F_TListAdd', 'F_TObjectCreate', 'F_TObjectFree', 'F_TPoly2DCreate', 'HIDE_SECTOR_BODY_SKIP',
    'HIDE_SECTOR_NAME_SKIP', 'HIDE_STAR_CALL', 'P_Galaxy', 'P_LangMapX', 'P_LangMapY',
    'P_META_POLY', 'SITE_HIDE_SECTOR_BODY_ADDR', 'SITE_HIDE_SECTOR_NAME_ADDR']) then
  begin GeLog('map_hide: symbols missing -> no map hide'); Exit; end;
  gSkipBody := Pointer(HIDE_SECTOR_BODY_SKIP);
  gSkipName := Pointer(HIDE_SECTOR_NAME_SKIP);
  r1 := SolHookSiteAuto(Api, 'MapHide.SectorBody', GE_OWNER, SITE_HIDE_SECTOR_BODY_ADDR, LoopPattern,
                        @HideSectorBodyHook, @gOrigBody);
  r2 := SolHookSiteAuto(Api, 'MapHide.SectorName', GE_OWNER, SITE_HIDE_SECTOR_NAME_ADDR, LoopPattern,
                        @HideSectorNameHook, @gOrigName);
  r3 := SolHookCallSite(Api, 'MapHide.StarVisible', GE_OWNER, HIDE_STAR_CALL, F_StarVisible,
                        @HideStarHook, @gStarVisibleOrig);
  ScriptFns_AddRegistrar(@HideRegistrar);
  Result := (r1 = GH_OK) and (r2 = GH_OK) and (r3 = GH_OK);
end;

end.
