unit arms_config;
{ Arm configuration. Constellations.AddedArms contains named child blocks; each
  child adds one arm, with optional GalaxyCountStars, GalaxyCountConstellations,
  GalaxySizeX, GalaxySizeY and Name. Child names are sorted so merge order does not
  determine numeric cluster indices. The original arm remains configured by
  vanilla/global settings. GalaxyArmCount remains a legacy fallback only when
  AddedArms is absent. Cached per Lang root with periodic refresh. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function GgGetGalaxyCount: LongInt;
function GgGetArmId(idx: LongInt): WideString;
function GgGetArmName(idx: LongInt): Pointer;
function GgGetArmStars(idx, homeStars: LongInt): LongInt;
function GgGetArmSectors(idx, homeSectors: LongInt): LongInt;
function GgGetArmSizeX(idx, homeX: LongInt): LongInt;
function GgGetArmSizeY(idx, homeY: LongInt): LongInt;
function GgArmOriginX(idx, homeX: LongInt): LongInt;
function GgArmIndexForX(x: Single; homeX: LongInt): LongInt;
function GgGetClusterGap: LongInt;
procedure GgClearArmOverrides;
procedure GgSetArmOverride(idx, stars, sectors, sizeX, sizeY: LongInt);
procedure GgSetArmGeometry(idx, sizeX, sizeY: LongInt);
procedure GgGetGenerationArmSize(idx, homeX, homeY: LongInt; out sizeX, sizeY: LongInt);

implementation

uses sol_lang, gg_types, aspect_logic;

{ Constellations.GalaxyArmCount (number of clusters/"arms"), default/clamp
  exactly matching feature.cpp's gg_get_galaxy_count: [1,16]. Renamed
  2026-09-19 from "Constellations.GalaxyCount" -- see feature.cpp's gcount_ws
  comment for why (too easily mistaken for a vanilla GalaxyCount* key). }
{ Both Constellations lookups are a full Lang path lookup (ParCheck + ParGet +
  string->int); CountOwnersSystem runs them per call, 3x per evaluated item.
  Lang is constant while the same config root is loaded, so the value is
  cached per root pointer and re-read every LANG_CACHE_REFRESH hits. }
const
  LANG_CACHE_REFRESH = 5000;
var
  gGcRoot: Pointer = nil; gGcVal: LongInt = 1; gGcHits: LongInt = 0;
  gArmBlockPresent: Boolean = False;
  gArmIds: array[1..15] of WideString;
  gArmBlocks: array[1..15] of Pointer;
  gGapRoot: Pointer = nil; gGapVal: LongInt = 1000; gGapHits: LongInt = 0;
  gOverrideIds: array[1..15] of WideString;
  gOverrideStars, gOverrideSectors, gOverrideX, gOverrideY: array[1..15] of LongInt;

procedure GgClearArmOverrides;
var i: LongInt;
begin
  for i := 1 to 15 do
  begin
    gOverrideIds[i] := '';
    gOverrideStars[i] := 0; gOverrideSectors[i] := 0;
    gOverrideX[i] := 0; gOverrideY[i] := 0;
  end;
end;

procedure GgSetArmOverride(idx, stars, sectors, sizeX, sizeY: LongInt);
begin
  if (idx < 1) or (idx > 15) or (idx >= GgGetGalaxyCount) then Exit;
  gOverrideIds[idx] := GgGetArmId(idx);
  gOverrideStars[idx] := stars; gOverrideSectors[idx] := sectors;
  gOverrideX[idx] := sizeX; gOverrideY[idx] := sizeY;
end;

procedure GgSetArmGeometry(idx, sizeX, sizeY: LongInt);
begin
  if (idx < 1) or (idx >= GgGetGalaxyCount) then Exit;
  gOverrideIds[idx] := GgGetArmId(idx);
  gOverrideX[idx] := sizeX;
  gOverrideY[idx] := sizeY;
end;

function HasArmOverride(idx: LongInt): Boolean;
begin
  Result := (idx >= 1) and (idx <= 15) and (gOverrideX[idx] > 0)
    and (gOverrideIds[idx] = gArmIds[idx]);
end;

function ArmIdLess(const a, b: WideString): Boolean;
var i, n: LongInt;
begin
  n := Length(a);
  if Length(b) < n then n := Length(b);
  for i := 1 to n do
    if a[i] <> b[i] then Exit(Ord(a[i]) < Ord(b[i]));
  Result := Length(a) < Length(b);
end;

procedure RefreshArms;
var root, list, child, swapBlock: Pointer; i, j, n, count: LongInt;
    id, swapId: WideString;
begin
  root := LangRoot;
  if (root <> nil) and (root = gGcRoot) and (gGcHits < LANG_CACHE_REFRESH) then
  begin
    Inc(gGcHits);
    Exit;
  end;
  list := LangBlock('Constellations.AddedArms');
  if root <> gGcRoot then GgClearArmOverrides;
  gArmBlockPresent := list <> nil;
  for i := 1 to 15 do begin gArmIds[i] := ''; gArmBlocks[i] := nil; end;
  if gArmBlockPresent then
  begin
    n := BlkCount(list); count := 0;
    for i := 0 to n - 1 do
    begin
      if count >= 15 then Break;
      id := BlkChildName(list, i);
      child := BlkChild(list, i);
      if (id = '') or (child = nil) then Continue;
      Inc(count); gArmIds[count] := id; gArmBlocks[count] := child;
      j := count;
      while (j > 1) and ArmIdLess(gArmIds[j], gArmIds[j - 1]) do
      begin
        swapId := gArmIds[j - 1]; gArmIds[j - 1] := gArmIds[j]; gArmIds[j] := swapId;
        swapBlock := gArmBlocks[j - 1]; gArmBlocks[j - 1] := gArmBlocks[j]; gArmBlocks[j] := swapBlock;
        Dec(j);
      end;
    end;
    gGcVal := 1 + count;
  end
  else gGcVal := LangGetInt('Constellations.GalaxyArmCount', 1);
  if gGcVal < 1 then gGcVal := 1;
  if gGcVal > 16 then gGcVal := 16;
  gGcRoot := root; gGcHits := 0;
end;

function GgGetGalaxyCount: LongInt;
begin RefreshArms; Result := gGcVal; end;

function GgGetArmId(idx: LongInt): WideString;
begin
  RefreshArms;
  if gArmBlockPresent and (idx >= 1) and (idx < gGcVal) then Result := gArmIds[idx]
  else Result := '';
end;

function GgGetArmName(idx: LongInt): Pointer;
begin
  RefreshArms;
  Result := nil;
  if gArmBlockPresent and (idx >= 1) and (idx < gGcVal) then
    Result := BlkGetStr(gArmBlocks[idx], 'Name');
end;

function GgGetArmStars(idx, homeStars: LongInt): LongInt;
begin
  RefreshArms;
  Result := homeStars;
  if gArmBlockPresent and (idx >= 1) and (idx < gGcVal) then
    Result := BlkGetInt(gArmBlocks[idx], 'GalaxyCountStars', homeStars);
  if Result <= 0 then Result := homeStars;
  if Result < 20 then Result := 20;
  if Result > 2000 then Result := 2000;
  if HasArmOverride(idx) and (gOverrideStars[idx] > 0) then Result := gOverrideStars[idx];
end;

function GgGetArmSectors(idx, homeSectors: LongInt): LongInt;
begin
  RefreshArms;
  Result := homeSectors;
  if gArmBlockPresent and (idx >= 1) and (idx < gGcVal) then
    Result := BlkGetInt(gArmBlocks[idx], 'GalaxyCountConstellations', homeSectors);
  if Result <= 0 then Result := homeSectors;
  if Result < 10 then Result := 10;
  if Result > 128 then Result := 128;
  if HasArmOverride(idx) and (gOverrideSectors[idx] > 0) then Result := gOverrideSectors[idx];
end;

procedure GetArmSize(idx, homeX, homeY: LongInt; out sizeX, sizeY: LongInt;
  forGeneration: Boolean);
var w, h, nx, ny, ownX, ownY: LongInt;
begin
  RefreshArms;
  sizeX := homeX; sizeY := homeY;
  if idx = 0 then Exit;
  if HasArmOverride(idx) then
  begin
    sizeX := gOverrideX[idx]; sizeY := gOverrideY[idx];
    Exit;
  end;
  ownX := 0; ownY := 0;
  if gArmBlockPresent and (idx >= 1) and (idx < gGcVal) then
  begin
    ownX := BlkGetInt(gArmBlocks[idx], 'GalaxySizeX', 0);
    ownY := BlkGetInt(gArmBlocks[idx], 'GalaxySizeY', 0);
    if ownX > 0 then sizeX := ownX;
    if ownY > 0 then sizeY := ownY;
  end;
  if sizeX <= 0 then sizeX := homeX;
  if sizeY <= 0 then sizeY := homeY;
  if sizeX < 16 then sizeX := 16;
  if sizeX > 4096 then sizeX := 4096;
  if sizeY < 16 then sizeY := 16;
  if sizeY > 4096 then sizeY := 4096;
  if not forGeneration or ((ownX <= 0) and (ownY <= 0)) then Exit;
  w := LangGetInt('DLLSettings.GalaxyAspect.Width', 0);
  h := LangGetInt('DLLSettings.GalaxyAspect.Height', 0);
  if (w > 0) and (h > 0)
     and AspectFit(sizeX, sizeY, w, h, nx, ny) then
  begin sizeX := nx; sizeY := ny; end;
end;

procedure GgGetGenerationArmSize(idx, homeX, homeY: LongInt; out sizeX, sizeY: LongInt);
begin
  GetArmSize(idx, homeX, homeY, sizeX, sizeY, True);
end;

function GgGetArmSizeX(idx, homeX: LongInt): LongInt;
var y: LongInt;
begin
  GetArmSize(idx, homeX, MAPYVal, Result, y, False);
end;

function GgGetArmSizeY(idx, homeY: LongInt): LongInt;
var x: LongInt;
begin
  GetArmSize(idx, MAPXVal, homeY, x, Result, False);
end;

{ Arm 0 starts at zero. Each later arm follows the preceding arm and gap. }
function GgArmOriginX(idx, homeX: LongInt): LongInt;
var i: LongInt;
begin
  Result := 0;
  if idx <= 0 then Exit;
  if idx >= GgGetGalaxyCount then idx := GgGetGalaxyCount - 1;
  for i := 0 to idx - 1 do Inc(Result, GgGetArmSizeX(i, homeX) + GgGetClusterGap);
end;

function GgArmIndexForX(x: Single; homeX: LongInt): LongInt;
var i, origin, gap: LongInt;
begin
  Result := 0;
  origin := 0; gap := GgGetClusterGap;
  for i := 1 to GgGetGalaxyCount - 1 do
  begin
    Inc(origin, GgGetArmSizeX(i - 1, homeX) + gap);
    if x >= origin then Result := i else Break;
  end;
end;

{ Constellations.ClusterGap (galaxy units between clusters), default 1000,
  clamped [0,100000] -- matches feature.cpp's gg_get_cluster_gap exactly (the
  per-cluster stride MUST agree with the generator's, or clusters overlap). }
function GgGetClusterGap: LongInt;
var root: Pointer;
begin
  root := LangRoot;
  if (root <> nil) and (root = gGapRoot) and (gGapHits < LANG_CACHE_REFRESH) then
  begin
    Inc(gGapHits);
    Exit(gGapVal);
  end;
  Result := LangGetInt('Constellations.ClusterGap', 1000);
  if Result < 0 then Result := 0;
  if Result > 100000 then Result := 100000;
  gGapRoot := root; gGapVal := Result; gGapHits := 0;
end;

end.
