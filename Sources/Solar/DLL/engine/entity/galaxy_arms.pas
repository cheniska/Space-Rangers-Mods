unit galaxy_arms;
{ ============================================================================
  galaxy_arms -- the galaxy ARMS (clusters) entity: multi-arm generation orchestrator.
  Port of feature.cpp's GG_Hook (via the legacy SolLegacy.lpr GenHookBody): reads sector count, arm count
  and cluster gap from Lang, generates arm 0 (the home galaxy WITH the story) through the PROVIDER it is
  given, then for each extra arm generates a plain neutral arm AT THE ORIGIN (float precision: large
  baseX coordinates lose ~3 significant digits in the engine's own area/overlap validation, so we always
  generate at 0 and translate afterwards) into temporary Stars/Cons lists and merges the translated
  result into the galaxy's real lists.

  It knows NOTHING about how one arm is generated (classic port or fast layout -- that is the provider's
  business, chosen in generator.pas) and nothing about the custom size editor beyond asking
  galaxy_custom for the sector count.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

type
  { generates ONE arm into the galaxy's current Stars/Cons lists; generic <> 0 = no story sector }
  TGenProvider = procedure(gal: Pointer; race: Byte; baseX, baseY, generic: LongInt);

procedure ArmsGenerate(gal: Pointer; race: Byte; provider: TGenProvider);
{$IFDEF GE_TESTHOOKS}
function Arms_TestMerge: LongInt;
{$ENDIF}
procedure ArmsExcludeInitialDominators;

implementation

uses Windows, sol_lang, gg_syms, gg_types, gg_calls, gen_common, gen_progress, galaxy_custom, arms_config
{$IFDEF GE_TESTHOOKS}
  , SysUtils
{$ENDIF}
  ;

{ The vanilla new-game stage 10 distributes dominator ownership over the
  full star list. Stage 13 converts planets and spawns their garrisons.
  Restore coalition ownership in extra arms before stage 13 reaches them.
  The existing stage-13 loop hook calls this after its first home-arm planet. }
procedure ArmsExcludeInitialDominators;
var gal, stars, star: Pointer; n, i, firstAddedX, cleared: LongInt;
begin
  if GgGetGalaxyCount < 2 then Exit;
  firstAddedX := GgArmOriginX(1, MAPXVal);
  gal := LiveGalaxy;
  if PtrUInt(gal) < $10000 then Exit;
  stars := GalStars(gal);
  if PtrUInt(stars) < $10000 then Exit;
  n := LCount(stars);
  cleared := 0;
  for i := 0 to n - 1 do
  begin
    star := LGet(stars, i);
    if PtrUInt(star) < $10000 then Continue;
    if (StarXP(star)^ >= firstAddedX) and (StarOwnerP(star)^ = 1) then
    begin
      StarOwnerP(star)^ := 0;
      Inc(cleared);
    end;
  end;
  LogPair('INITIAL_DOM_EXCLUDED', cleared, n);
end;

const
  NSEC_DEFAULT = 20; NSEC_MIN = 10;

function TObjectCreateGen(cls: Pointer): Pointer; inline;
begin Result := DConstruct(cls, Pointer(F_TObjectCreate)); end;

function TStarCreateGen(cls: Pointer): Pointer; inline;
begin Result := DConstruct(cls, Pointer(F_TStarCreate)); end;

{ walk the Voronoi-cell polygon chain (con+0x80): vertex TList @+0x0C (each
  vertex a {x@+0,y@+4} float block), bbox {minX@0x28,minY@0x2C,maxX@0x30,
  maxY@0x34}, next @+4. Translates vertex X + bbox minX/maxX by dx -- else
  every cluster's map cell renders on top of the others at the origin. }
procedure TranslatePolygonChainGen(head: Pointer; dx: Single);
var poly, vl: Pointer; vb: PPointer; vc, v, guard: LongInt;
begin
  poly := head; guard := 0;
  while (PtrUInt(poly) > $10000) and (guard < 65536) do
  begin
    Inc(guard);
    vl := PPointer(PtrUInt(poly) + $0C)^;
    if PtrUInt(vl) > $10000 then
    begin
      vb := PPointer(PtrUInt(vl) + 4)^;
      vc := PLongInt(PtrUInt(vl) + 8)^;
      if (vb <> nil) and (vc > 0) and (vc < 100000) then
        for v := 0 to vc - 1 do
          if PtrUInt(vb[v]) > $10000 then
            PSingle(vb[v])^ := PSingle(vb[v])^ + dx;
    end;
    PSingle(PtrUInt(poly) + $28)^ := PSingle(PtrUInt(poly) + $28)^ + dx;
    PSingle(PtrUInt(poly) + $30)^ := PSingle(PtrUInt(poly) + $30)^ + dx;
    poly := PPointer(PtrUInt(poly) + 4)^;
  end;
end;

{ shift a freshly-generated (origin) cluster into its slot: dx added to every
  star/sector X-coordinate, the sector-grid line list (con+0x20), the
  constellation-outline list (con+0x44), and the rendered Voronoi cell
  (con+0x80, via TranslatePolygonChainGen). }
procedure TranslateClusterGen(tStars, tCons: Pointer; dx: Single);
var sb, cb, pb, lb: PPointer; sc, cc, i, e, pc, lc: LongInt;
    con, pbound, lines: Pointer; sg: PSingle;
begin
  sb := PPointer(PtrUInt(tStars) + 4)^;
  sc := PLongInt(PtrUInt(tStars) + 8)^;
  for i := 0 to sc - 1 do
    PSingle(PtrUInt(sb[i]) + $14)^ := PSingle(PtrUInt(sb[i]) + $14)^ + dx;

  cb := PPointer(PtrUInt(tCons) + 4)^;
  cc := PLongInt(PtrUInt(tCons) + 8)^;
  for i := 0 to cc - 1 do
  begin
    con := cb[i];
    PSingle(PtrUInt(con) + $0C)^ := PSingle(PtrUInt(con) + $0C)^ + dx;
    PLongInt(PtrUInt(con) + $2C)^ := PLongInt(PtrUInt(con) + $2C)^ + Trunc(dx);

    pbound := PPointer(PtrUInt(con) + $20)^;
    if pbound <> nil then
    begin
      pb := PPointer(PtrUInt(pbound) + 4)^;
      pc := PLongInt(PtrUInt(pbound) + 8)^;
      for e := 0 to pc - 1 do
      begin sg := PSingle(pb[e]); sg[0] := sg[0] + dx; sg[2] := sg[2] + dx; end;
    end;

    lines := PPointer(PtrUInt(con) + $44)^;
    if lines <> nil then
    begin
      lb := PPointer(PtrUInt(lines) + 4)^;
      lc := PLongInt(PtrUInt(lines) + 8)^;
      for e := 0 to lc - 1 do
      begin sg := PSingle(lb[e]); sg[0] := sg[0] + dx; sg[2] := sg[2] + dx; end;
    end;

    TranslatePolygonChainGen(PPointer(PtrUInt(con) + $80)^, dx);
  end;
end;

procedure AppendArmList(source, dest: Pointer);
var entries: PPointer; i: LongInt;
begin
  entries := LBase(source);
  for i := 0 to LCount(source) - 1 do
    if entries[i] <> nil then TListAddC(dest, entries[i]);
end;

{ Roll back borrowed tails without asking an owning TObjectList to free them. }
procedure UndoArmAppend(dest: Pointer; originalCount: LongInt);
var i: LongInt; entries: PPointer;
begin
  entries := LBase(dest);
  for i := LCount(dest) - 1 downto originalCount do
  begin
    entries[i] := nil;
    TListDeleteC(dest, i);
  end;
end;

procedure MergeArmLists(stars, cons, masterStars, masterCons: Pointer);
var beforeStars, beforeCons: LongInt;
begin
  beforeStars := LCount(masterStars);
  beforeCons := LCount(masterCons);
  try
    AppendArmList(stars, masterStars);
    AppendArmList(cons, masterCons);
  except
    try
      UndoArmAppend(masterStars, beforeStars);
    finally
      UndoArmAppend(masterCons, beforeCons);
    end;
    raise;
  end;
end;

procedure FreeArmList(list: Pointer; freeEntries: Boolean);
var entries: PPointer; i: LongInt; obj: Pointer;
begin
  if list = nil then Exit;
  try
    entries := LBase(list);
    for i := 0 to LCount(list) - 1 do
    begin
      obj := entries[i];
      entries[i] := nil;
      if freeEntries and (obj <> nil) then ObjFreeC(obj);
    end;
  finally
    ObjFreeC(list);
  end;
end;

{ the hook body proper. eax=gal, dl=playerRace on entry (see GenEntryHook). }
procedure ArmsGenerate(gal: Pointer; race: Byte; provider: TGenProvider);
var nsec, galaxyCount, langMAPX, langMAPY, c, j, base, sc, cc,
    armStars, armSectors, armX, armY, originX, totalSectors: LongInt;
    masterStars, masterCons, tStars, tCons, star0, starCls, newStar,
    listClsS, listClsC: Pointer;
    sbase0: PPointer;
    merged: Boolean;
begin
  nsec := CgSectors(LangGetInt('Constellations.GalaxyCountConstellations', NSEC_DEFAULT));
  if nsec < NSEC_MIN then nsec := NSEC_MIN;
  galaxyCount := GgGetGalaxyCount;
  totalSectors := nsec;

  langMAPX := MAPXVal; langMAPY := MAPYVal;
  LogPair('GEN_ARMS', galaxyCount, nsec);
  LogPair('GEN_MAP', langMAPX, langMAPY);
  { custom / aspect-fittable galaxy: remember this game's map size (the save does not carry it) }
  if (CgSectors(0) > 0) or CgRecordWanted then CgRecordGame(GalGenSeed(gal), langMAPX, langMAPY);

  { cluster 0 = the home galaxy WITH story, exactly the single-galaxy path. }
  SetMAPXVal(langMAPX); SetMAPYVal(langMAPY);
  PLongInt(PtrUInt(gal) + $160)^ := nsec;
  GP.Arms := galaxyCount; GP.Arm := 1; GP.MapX := langMAPX; GP.MapY := langMAPY;
  provider(gal, race, 0, 0, 0);

  if galaxyCount > 1 then
  begin
    masterStars := PPointer(PtrUInt(gal) + $2C)^;
    masterCons  := PPointer(PtrUInt(gal) + $164)^;
    base := PLongInt(PtrUInt(masterStars) + 8)^;
    sbase0 := PPointer(PtrUInt(masterStars) + 4)^;
    if base > 0 then star0 := sbase0^ else star0 := nil;
    if star0 <> nil then starCls := PPointer(star0)^ else starCls := nil;
    listClsS := PPointer(masterStars)^;
    listClsC := PPointer(masterCons)^;
    LogPair('GEN_BASE', base, GgGetClusterGap);

    if (base > 0) and (starCls <> nil) then
      for c := 1 to galaxyCount - 1 do
      begin
        armStars := GgGetArmStars(c, base);
        armSectors := GgGetArmSectors(c, nsec);
        GgGetGenerationArmSize(c, langMAPX, langMAPY, armX, armY);
        GgSetArmGeometry(c, armX, armY);
        originX := GgArmOriginX(c, langMAPX);
        CgRecordArmGame(GalGenSeed(gal), c, armStars, armSectors, armX, armY);
        LogPair('GEN_CLUSTER', c, originX);
        LogPair('GEN_ARM_STARS', c, armStars);
        LogPair('GEN_ARM_SECTORS', c, armSectors);
        LogPair('GEN_ARM_SIZE', armX, armY);
        tStars := nil;
        tCons := nil;
        merged := False;
        try
          tStars := TObjectCreateGen(listClsS);
          tCons := TObjectCreateGen(listClsC);
          for j := 0 to armStars - 1 do
          begin
            newStar := TStarCreateGen(starCls);
            try
              TListAddC(tStars, newStar);
            except
              ObjFreeC(newStar);
              raise;
            end;
          end;

          { Generate at the origin for precise validation, then translate the result. }
          try
            PPointer(PtrUInt(gal) + $2C)^ := tStars;
            PPointer(PtrUInt(gal) + $164)^ := tCons;
            PLongInt(PtrUInt(gal) + $160)^ := armSectors;
            SetMAPXVal(armX); SetMAPYVal(armY);
            GP.Arm := c + 1; GP.MapX := armX; GP.MapY := armY;
            provider(gal, race, 0, 0, 1 {generic});
          finally
            PPointer(PtrUInt(gal) + $2C)^ := masterStars;
            PPointer(PtrUInt(gal) + $164)^ := masterCons;
            PLongInt(PtrUInt(gal) + $160)^ := LCount(masterCons);
            SetMAPXVal(langMAPX); SetMAPYVal(langMAPY);
            GP.MapX := langMAPX; GP.MapY := langMAPY;
          end;

          GP.Phase := 5;
          TranslateClusterGen(tStars, tCons, originX);
          sc := LCount(tStars);
          cc := LCount(tCons);
          LogPair('GEN_MERGE', sc, cc);
          MergeArmLists(tStars, tCons, masterStars, masterCons);
          merged := True;
          Inc(totalSectors, cc);
        finally
          PLongInt(PtrUInt(gal) + $160)^ := LCount(masterCons);
          try
            FreeArmList(tStars, not merged);
          finally
            FreeArmList(tCons, not merged);
          end;
        end;
      end;

    PLongInt(PtrUInt(gal) + $160)^ := totalSectors;
    SetMAPXVal(langMAPX); SetMAPYVal(langMAPY);
    GP.MapX := langMAPX; GP.MapY := langMAPY;
    { let any count-driven downstream pass cover every cluster's stars }
    PLongInt(Pointer(P_GalCntStars))^ := PLongInt(PtrUInt(masterStars) + 8)^;
  end;
  LogPair('GEN_TOTAL', totalSectors, PLongInt(Pointer(P_GalCntStars))^);
  GP.Phase := 0;   { generation done: the label goes quiet until the settle loop }
end;

{$IFDEF GE_TESTHOOKS}
type
  TTestArmList = record
    ClassRef: Pointer;
    Items: PPointer;
    Count, Capacity: LongInt;
  end;
  PTestArmList = ^TTestArmList;
var TestArmAddRemaining, TestArmFreeCount: LongInt;

procedure TestArmAdd(list, item: Pointer); register;
begin
  if TestArmAddRemaining = 0 then raise EOutOfMemory.Create('injected arm merge failure');
  Dec(TestArmAddRemaining);
  PTestArmList(list)^.Items[PTestArmList(list)^.Count] := item;
  Inc(PTestArmList(list)^.Count);
end;

procedure TestArmDelete(list: Pointer; index: LongInt); register;
begin
  if (index <> PTestArmList(list)^.Count - 1) or (PTestArmList(list)^.Items[index] <> nil) then
    raise Exception.Create('arm rollback must detach the final entry first');
  Dec(PTestArmList(list)^.Count);
end;

procedure TestArmFree(obj: Pointer); register;
begin
  Inc(TestArmFreeCount);
end;

function Arms_TestMerge: LongInt;
var stars, cons, masterStars, masterCons: TTestArmList;
    starItems, conItems, masterStarItems, masterConItems: array[0..1] of Pointer;
    saveAdd, saveDelete, saveFree: PtrUInt;
    failed: Boolean;
begin
  FillChar(stars, SizeOf(stars), 0);
  stars.Items := @starItems[0]; stars.Count := 1; starItems[0] := @starItems[1];
  cons := stars; cons.Items := @conItems[0]; conItems[0] := @conItems[1];
  masterStars := stars; masterStars.Items := @masterStarItems[0]; masterStarItems[0] := @stars;
  masterCons := cons; masterCons.Items := @masterConItems[0]; masterConItems[0] := @cons;
  saveAdd := F_TListAdd; saveDelete := F_TListDelete; saveFree := F_TObjectFree;
  F_TListAdd := PtrUInt(@TestArmAdd);
  F_TListDelete := PtrUInt(@TestArmDelete);
  F_TObjectFree := PtrUInt(@TestArmFree);
  try
    TestArmAddRemaining := 1;
    failed := False;
    try
      MergeArmLists(@stars, @cons, @masterStars, @masterCons);
    except
      on EOutOfMemory do failed := True;
    end;
    if not failed or (masterStars.Count <> 1) or (masterCons.Count <> 1) then Exit(1);
    if (starItems[0] <> @starItems[1]) or (conItems[0] <> @conItems[1]) then Exit(2);
    if (masterStarItems[0] <> @stars) or (masterConItems[0] <> @cons) or
       (masterStarItems[1] <> nil) then Exit(3);

    TestArmFreeCount := 0;
    FreeArmList(@stars, True);
    FreeArmList(@cons, True);
    if TestArmFreeCount <> 4 then Exit(4);

    starItems[0] := @starItems[1];
    conItems[0] := @conItems[1];
    TestArmAddRemaining := 2;
    MergeArmLists(@stars, @cons, @masterStars, @masterCons);
    if (masterStars.Count <> 2) or (masterCons.Count <> 2) then Exit(5);
    TestArmFreeCount := 0;
    FreeArmList(@stars, False);
    FreeArmList(@cons, False);
    if (TestArmFreeCount <> 2) or (starItems[0] <> nil) or (conItems[0] <> nil) then Exit(6);
    if (masterStarItems[1] <> @starItems[1]) or (masterConItems[1] <> @conItems[1]) then Exit(7);
    Result := 0;
  finally
    F_TListAdd := saveAdd; F_TListDelete := saveDelete; F_TObjectFree := saveFree;
  end;
end;
{$ENDIF}

end.
