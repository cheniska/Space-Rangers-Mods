unit empty_galaxy;
{ ============================================================================
  empty_galaxy -- "the extra clusters stay empty and neutral". For a multi-cluster galaxy (GalaxyCount >= 2) the
  clusters beyond the first (star X >= the cluster stride) are
    R1  invisible to the faction system distribution: CountOwnersSystem / PercentOwnersSystem count cluster 0 only
    R2  born unpopulated: planets Owner = None, surface loot freed (hook after TStar_InitProperties)
    R3  without stations: the station distributor skips TRuins_Create for such a star
  Everything is a no-op for GalaxyCount < 2 (vanilla single-galaxy behaviour). Transcribed from the legacy
  GalaxyGrowth.pas (emptygalaxy.cpp). The legacy first-3000-calls cross-check of the CountOwners fast path against
  the stock-shaped reference loop was a development scaffold and is not carried over.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function EmptyGalaxy_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function EmptyGalaxy_TestSurfaceLootCleanup: LongInt;
{$ENDIF}

implementation

uses gh_types, gh_client, sol_engine, gg_syms, gg_types, gg_calls, arms_config, gen_common
{$IFDEF GE_TESTHOOKS}
  , SysUtils
{$ENDIF}
  ;

var
  gOrigInitProps: Pointer = nil;  { SolHook: the original call target of the call site }
  gOrigRuins: Pointer = nil;      { trampoline: displaced `mov dl,1; mov eax,[off]` + jump back }
  gRuinsSkip: Pointer = nil;      { the station distributor's epilogue }

{ R1: stars with an empty SpecialName(Tag) and Owner = faction; stars outside cluster 0 are skipped.
  TList storage is read directly (TList.Get is `FList[i]` behind a range check that cannot fail for i < Count);
  a WideString is empty when nil or its byte length is 0. TTransport.AdjustItemEvaluation calls this 3x per item. }
function GgCntOwnersC(gal: Pointer; faction: LongInt): LongInt; register;
var list, st, arr, tag: Pointer; n, gc, gap, cnt, i: LongInt; fo: Byte;
begin
  Result := 0;
  if PtrUInt(gal) < $10000 then Exit;
  list := GalStars(gal);
  if PtrUInt(list) < $10000 then Exit;
  n := LCount(list);
  if n <= 0 then Exit;
  arr := PPointer(PtrUInt(list) + 4)^;
  gc := GgGetGalaxyCount;
  gap := GgArmOriginX(1, MAPXVal);
  fo := Byte(faction);
  cnt := 0;
  for i := 0 to n - 1 do
  begin
    st := PPointer(PtrUInt(arr) + PtrUInt(i) * 4)^;
    if PtrUInt(st) < $10000 then Continue;
    tag := StarTagP(st)^;
    if (tag <> nil) and (PLongInt(PtrUInt(tag) - 4)^ <> 0) then Continue;
    if (gc >= 2) and (StarXP(st)^ >= gap) then Continue;
    if StarOwnerP(st)^ = fo then Inc(cnt);
  end;
  Result := cnt;
end;

{ denominator of PercentOwnersSystem: the raw star count (no filter), cluster 0 only in a multi-cluster galaxy }
function GgCntStarsCluster0(gal: Pointer): LongInt;
var list, st: Pointer; n, gc, gap, cnt, i: LongInt;
begin
  Result := 0;
  if PtrUInt(gal) < $10000 then Exit;
  list := GalStars(gal);
  if PtrUInt(list) < $10000 then Exit;
  n := LCount(list);
  if n <= 0 then Exit;
  gc := GgGetGalaxyCount;
  if gc < 2 then begin Result := n; Exit; end;    { vanilla: the exact stock denominator }
  gap := GgArmOriginX(1, MAPXVal);
  cnt := 0;
  for i := 0 to n - 1 do
  begin
    st := LGet(list, i);
    if PtrUInt(st) < $10000 then Continue;
    if StarXP(st)^ < gap then Inc(cnt);
  end;
  Result := cnt;
end;

{ ROUND(num/den * 100): the same FPU order as PercentOwnersSystem's own fild/fdivp/fmul/@ROUND sequence }
function RoundPct(num, den: LongInt): LongInt;
var e: Extended;
begin
  e := num;
  e := e / den * 100.0;
  Result := RND(e);
end;

function GgPercentOwnersC(gal: Pointer; faction: LongInt): LongInt; register;
var total: LongInt;
begin
  total := GgCntStarsCluster0(gal);
  if total <= 0 then begin Result := 0; Exit; end;
  Result := RoundPct(GgCntOwnersC(gal, faction), total);
end;

{ entry replacements (Delphi __usercall: gal@eax, faction@dl -- only DL is valid, zero-extend it first) }
procedure CntOwnersHook; assembler; nostackframe;
asm
  movzx edx, dl
  call GgCntOwnersC
  ret
end;

procedure PercentOwnersHook; assembler; nostackframe;
asm
  movzx edx, dl
  call GgPercentOwnersC
  ret
end;

{ R2 }
procedure GgClearSurfaceLoot(planet: Pointer);
var list, entry, item: Pointer;
begin
  list := PlanetGoneItems(planet);
  if PtrUInt(list) < $10000 then Exit;
  while LCount(list) > 0 do
  begin
    entry := LGet(list, 0);
    TListDeleteC(list, 0);
    if PtrUInt(entry) < $10000 then Continue;
    item := PPointer(PtrUInt(entry) + 8)^;
    try
      if PtrUInt(item) >= $10000 then ObjFreeC(item);
    finally
      FreeMemC(entry);
    end;
  end;
end;

procedure GgNeutralizeIfGeneric(star: Pointer); register;
var pl, p: Pointer; n, i: LongInt;
begin
  if PtrUInt(star) < $10000 then Exit;
  if GgGetGalaxyCount < 2 then Exit;
  if StarXP(star)^ < GgArmOriginX(1, MAPXVal) then Exit;    { cluster 0: vanilla }
  pl := StarPlanets(star);
  if PtrUInt(pl) < $10000 then Exit;
  n := LCount(pl);
  for i := 0 to n - 1 do
  begin
    p := LGet(pl, i);
    if PtrUInt(p) < $10000 then Continue;
    PlanetOwnerP(p)^ := 6;    { OWNER_NONE }
    GgClearSurfaceLoot(p);
    PlanetCalcParamC(p);      { refresh the InNormalOwner bit }
  end;
end;

{ call-site hook on the normal-path `call TStar_InitProperties` (eax = star, dl = isStory) }
procedure InitPropsNeutralHook; assembler; nostackframe;
asm
  push eax
  call dword ptr [gOrigInitProps]
  pop  eax
  call GgNeutralizeIfGeneric
  ret
end;

{ R3 }
function GgIsGenericStar(star: Pointer): LongBool; register;
begin
  Result := False;
  if PtrUInt(star) < $10000 then Exit;
  if GgGetGalaxyCount < 2 then Exit;
  if StarXP(star)^ < GgArmOriginX(1, MAPXVal) then Exit;
  Result := True;
end;

{ station distributor's create site: the target star; a generic-cluster star jumps to the epilogue, anything else runs the
  displaced `mov dl,1; mov eax,[off]` in the trampoline (ECX is kept for the call).
  BUILD-SPECIFIC FACT (2026-10-06, O+): the target star is held in EBX at this point (the next instruction after the create
  call is `mov ecx,ebx` for TRuins.CreateAndEquip's TStar argument); before that build it was the frame slot [ebp-1Ch]. }
procedure RuinsClusterGateHook; assembler; nostackframe;
asm
  push ecx
  mov  eax, ebx
  call GgIsGenericStar
  pop  ecx
  test eax, eax
  jnz  @skip_ruins
  jmp  dword ptr [gOrigRuins]
@skip_ruins:
  jmp  dword ptr [gRuinsSkip]
end;

function EmptyGalaxy_Install: Boolean;
const
  RuinPattern = 'B2 01 A1 ?? ?? ?? ??';       { mov dl,1; mov eax,ds:[abs] -- the star must be in EBX here (see the hook) }
var aCnt, aPct, aInit, aRuin, aSkip: PtrUInt; dummy1, dummy2: Pointer; ok: Boolean;
begin
  Result := False;
  if not GgSymsResolve(['F_FreeMem', 'F_PlanetCalcParam', 'F_StarInitProps', 'F_TListDelete',
    'F_TObjectFree']) then begin GeLog('empty_galaxy: symbols missing -> no empty extra clusters'); Exit; end;
  aCnt := GeSym('SITE_CNTOWNERS_ADDR');
  aPct := GeSym('SITE_PCTOWNERS_ADDR');
  aInit := GeSym('SITE_INITPROPS_NEUTRAL_ADDR');
  aRuin := GeSym('SITE_RUINS_CLUSTERGATE_ADDR');
  aSkip := GeSym('RUINS_CLUSTERGATE_SKIP');
  if (aCnt = 0) or (aPct = 0) or (aInit = 0) or (aRuin = 0) or (aSkip = 0) then
  begin GeLog('empty_galaxy: site symbols missing -> no empty extra clusters'); Exit; end;
  gRuinsSkip := Pointer(aSkip);
  dummy1 := nil; dummy2 := nil;
  ok := SolHookEntryAuto(Api, 'EmptyGalaxy.CountOwners', GE_OWNER, aCnt, '', @CntOwnersHook, nil) = GH_OK;
  ok := (SolHookEntryAuto(Api, 'EmptyGalaxy.PercentOwners', GE_OWNER, aPct, '', @PercentOwnersHook, nil) = GH_OK) and ok;
  ok := (SolHookCallSite(Api, 'EmptyGalaxy.InitPropsNeutral', GE_OWNER, aInit, F_StarInitProps, @InitPropsNeutralHook,
                         @gOrigInitProps) = GH_OK) and ok;
  ok := (SolHookSiteAuto(Api, 'EmptyGalaxy.RuinsClusterGate', GE_OWNER, aRuin, RuinPattern, @RuinsClusterGateHook,
                         @gOrigRuins) = GH_OK) and ok;
  Result := ok;
end;

{$IFDEF GE_TESTHOOKS}
type
  PTestLootList = ^TTestLootList;
  TTestLootList = record
    Vmt: Pointer;
    Items: PPointer;
    Count: LongInt;
  end;

var
  TestFailItem: Pointer;
  TestFreedLoot, TestDestroyedItems: LongInt;

procedure TestDeleteLoot(list: PTestLootList; index: LongInt); register;
begin
  Dec(list^.Count);
  Move(list^.Items[index+1], list^.Items[index],
    (list^.Count-index)*SizeOf(Pointer));
end;

procedure TestDestroyLoot(item: Pointer); register;
begin
  Inc(TestDestroyedItems);
  if item = TestFailItem then raise EOutOfMemory.Create('injected surface item failure');
end;

procedure TestFreeLoot(entry: Pointer); register;
begin
  Inc(TestFreedLoot);
end;

function EmptyGalaxy_TestSurfaceLootCleanup: LongInt;
var
  planet: array[0..$13F] of Byte;
  entries: array[0..2,0..2] of Pointer;
  items: array[0..2] of Pointer;
  list: TTestLootList;
  oldDelete, oldDestroy, oldFree: PtrUInt;
  i: LongInt;
begin
  FillChar(planet, SizeOf(planet), 0);
  FillChar(entries, SizeOf(entries), 0);
  for i := 0 to High(items) do
  begin
    items[i] := @entries[i];
    entries[i,2] := @items[i];
  end;
  list.Vmt := nil;
  list.Items := @items[0];
  list.Count := Length(items);
  TGgPlanet(@planet).GoneItems := @list;
  oldDelete := F_TListDelete;
  oldDestroy := F_TObjectFree;
  oldFree := F_FreeMem;
  F_TListDelete := PtrUInt(@TestDeleteLoot);
  F_TObjectFree := PtrUInt(@TestDestroyLoot);
  F_FreeMem := PtrUInt(@TestFreeLoot);
  TestFailItem := entries[1,2];
  TestFreedLoot := 0;
  TestDestroyedItems := 0;
  try
    try
      GgClearSurfaceLoot(@planet);
      Exit(1);
    except
      on EOutOfMemory do
        if (list.Count <> 1) or (items[0] <> @entries[2]) or
          (TestFreedLoot <> 2) or (TestDestroyedItems <> 2) then Exit(2);
    end;
    GgClearSurfaceLoot(@planet);
    if (list.Count <> 0) or (TestFreedLoot <> 3) or
      (TestDestroyedItems <> 3) then Exit(3);
    Result := 0;
  finally
    F_TListDelete := oldDelete;
    F_TObjectFree := oldDestroy;
    F_FreeMem := oldFree;
    TestFailItem := nil;
  end;
end;
{$ENDIF}

end.
