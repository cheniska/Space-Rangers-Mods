unit map_clusters;
{ ============================================================================
  map_clusters -- the cluster-view SCRIPT functions of a multi-arm galaxy:
    StarMapSwitchGalaxy()        page to the next cluster (map refreshes in place)
    StarMapSwitchGalaxy(k)       switch to the ABSOLUTE cluster k (wraps; -1 = last)
    StarMapGetPlayerCluster()    the player's cluster (0 for a single galaxy)
    StarMapGetObjectCluster(o)   the cluster of any galaxy object (sector/star/ship/planet/station)
    StarMapGetStarIndexInArm(s)  zero-based local ordinal of a star, -1 if absent
  The view state itself lives in cluster_view; the refresh in map_view. Transcribed from the legacy
  GalaxyGrowth.pas (the button in the galaxy form calls StarMapSwitchGalaxy(); via OnPressCode).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

procedure MapClusters_Install;

implementation

uses Windows, sol_engine, gg_syms, gg_types, arms_config, cluster_view, map_view, script_fns;

{ ---- StarMapSwitchGalaxy() / StarMapSwitchGalaxy(k) ----------------------- }
function Handler_SwitchGalaxy(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var n, target, cur: LongInt;
begin
  n := GgGetGalaxyCount;
  if n >= 2 then
  begin
    if argCount >= 1 then
    begin
      target := SvGet(argArray[1]);
      gViewCluster := ((target mod n) + n) mod n;
    end
    else
    begin
      if (gViewCluster >= 0) and (gViewCluster < n) then cur := gViewCluster
      else cur := GgGetPlayerCluster;
      if cur < 0 then cur := 0;
      if cur >= n then cur := n - 1;
      gViewCluster := (cur + 1) mod n;
    end;
  end;
  if PtrUInt(gMapForm) > $10000 then
  begin
    GgClearMapChildren(gMapForm);
    GgRenderMap(gMapForm);
  end;
  if gViewCluster < 0 then SvSet(argArray[0], 0) else SvSet(argArray[0], gViewCluster);
  Result := LongInt(argArray[0]);
end;

function Handler_GetPlayerCluster(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var n, cluster: LongInt;
begin
  n := GgGetGalaxyCount;
  if n >= 2 then cluster := GgGetPlayerCluster else cluster := 0;
  if cluster < 0 then cluster := 0;
  if cluster > n - 1 then cluster := n - 1;
  SvSet(argArray[0], cluster);
  Result := LongInt(argArray[0]);
end;

function Handler_GetObjectCluster(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var cluster, ref, cnt: LongInt; obj, gal, cons: Pointer;
begin
  if argCount >= 1 then
  begin
    ref := SvGetFlt(argArray[1]);
    obj := Pointer(PtrUInt(ref));
    gal := LiveGalaxy;
    if gal <> nil then
    begin
      cons := GalCons(gal);
      if cons <> nil then
      begin
        cnt := LCount(cons);
        if LongWord(ref) < LongWord(cnt) then obj := LGet(cons, ref);
      end;
    end;
    cluster := GgGetObjectCluster(obj);
  end
  else cluster := GgGetPlayerCluster;
  SvSet(argArray[0], cluster);
  Result := LongInt(argArray[0]);
end;

{ Stable text ID -> current numeric cluster index. Independent mods can add
  blocks without hard-coding the position assigned by the merged Lang. }
function Handler_GetArmIndex(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var id: WideString; i, idx: LongInt;
begin
  idx := -1;
  if argCount >= 1 then
  begin
    id := '';
    SvGetStr(argArray[1], @id);
    for i := 1 to GgGetGalaxyCount - 1 do
      if GgGetArmId(i) = id then begin idx := i; Break; end;
  end;
  SvSet(argArray[0], idx);
  Result := LongInt(argArray[0]);
end;

function Handler_GetArmId(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var idx: LongInt;
begin
  idx := -1;
  if argCount >= 1 then idx := SvGet(argArray[1]);
  SvSetStr(argArray[0], GgGetArmId(idx));
  Result := LongInt(argArray[0]);
end;

function Handler_GetStarIndexInArm(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var star: Pointer; ordinal: LongInt;
begin
  star := nil;
  if argCount >= 1 then star := Pointer(PtrUInt(SvGetFlt(argArray[1])));
  ordinal := GgStarOrdinalInArm(star);
  SvSet(argArray[0], ordinal);
  Result := LongInt(argArray[0]);
end;

function ClustersRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'StarMapSwitchGalaxy',     @Handler_SwitchGalaxy);
  RegisterScriptFn(registry, 'StarMapGetPlayerCluster', @Handler_GetPlayerCluster);
  RegisterScriptFn(registry, 'StarMapGetObjectCluster', @Handler_GetObjectCluster);
  RegisterScriptFn(registry, 'StarMapGetArmIndex',      @Handler_GetArmIndex);
  RegisterScriptFn(registry, 'StarMapGetArmId',         @Handler_GetArmId);
  RegisterScriptFn(registry, 'StarMapGetStarIndexInArm', @Handler_GetStarIndexInArm);
  Result := 6;
end;

procedure MapClusters_Install;
begin
  ScriptFns_AddRegistrar(@ClustersRegistrar);
end;

end.
