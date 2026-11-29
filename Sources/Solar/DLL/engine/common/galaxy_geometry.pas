unit galaxy_geometry;
{ Cluster geometry of the galaxy map: translate a cluster's sectors by dx (seeds only / the whole rebuilt
  geometry), and rebuild a cluster's Voronoi diagram at the ORIGIN (exactly the geometry half of the generator).
  Shared by the map hide entity (and, until it migrates, by sector creation in SolLegacy, which keeps its own copy).
  Transcribed from the legacy GalaxyGrowth.pas. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function FDist(ax, ay, bx, by: Single): Extended; inline;
procedure TranslatePolygonChain(head: Pointer; dx: Single);
procedure TranslateSeeds(cons: Pointer; fromI, toI: LongInt; dx: Single);
procedure TranslateFull(cons: Pointer; fromI, toI: LongInt; dx: Single);
function StorySectorCon(masterCons: Pointer): Pointer; inline;
procedure RebuildVoronoi(gal, cons: Pointer; mapx, mapy: LongInt);
function CreateBoxPolygonTree(left, top, right, bottom: LongInt): Pointer;
{$IFDEF GE_TESTHOOKS}
function Geometry_TestPolygonCleanup: LongInt;
{$ENDIF}

implementation

uses gg_types, gg_calls
{$IFDEF GE_TESTHOOKS}
  , SysUtils, gg_syms
{$ENDIF}
  ;

function FDist(ax, ay, bx, by: Single): Extended; inline;
var dx, dy: Extended;
begin
  dx := ax - bx; dy := ay - by;
  Result := Sqrt(dx * dx + dy * dy);
end;

procedure TranslatePolygonChain(head: Pointer; dx: Single);
var poly, vl: Pointer; vb: PPointer; vc, v, guard: LongInt;
begin
  poly := head;
  guard := 0;
  while (PtrUInt(poly) > $10000) and (guard < 65536) do
  begin
    Inc(guard);
    vl := TGgPolyNode(poly).VList;
    if PtrUInt(vl) > $10000 then
    begin
      vb := PPointer(PtrUInt(vl) + 4)^;
      vc := PLongInt(PtrUInt(vl) + 8)^;
      if (vb <> nil) and (vc > 0) and (vc < 100000) then
        for v := 0 to vc - 1 do
          if PtrUInt(vb[v]) > $10000 then PSingle(vb[v])^ := PSingle(vb[v])^ + dx;
    end;
    TGgPolyNode(poly).RectX0 := TGgPolyNode(poly).RectX0 + dx;
    TGgPolyNode(poly).RectX1 := TGgPolyNode(poly).RectX1 + dx;
    poly := TGgPolyNode(poly).Next;
  end;
end;

procedure TranslateSeeds(cons: Pointer; fromI, toI: LongInt; dx: Single);
var i: LongInt;
begin
  for i := fromI to toI - 1 do ConXP(LGet(cons, i))^ := ConXP(LGet(cons, i))^ + dx;
end;

procedure TranslateFull(cons: Pointer; fromI, toI: LongInt; dx: Single);
var i, e, n: LongInt; con, pb, ln: Pointer; b: PPointer; sg: PSingle;
begin
  for i := fromI to toI - 1 do
  begin
    con := LGet(cons, i);
    ConXP(con)^ := ConXP(con)^ + dx;
    ConRectXP(con)^ := ConRectXP(con)^ + Trunc(dx);
    pb := ConPBound(con);
    if pb <> nil then
    begin
      b := LBase(pb); n := LCount(pb);
      for e := 0 to n - 1 do
      begin sg := PSingle(b[e]); sg[0] := sg[0] + dx; sg[2] := sg[2] + dx; end;
    end;
    ln := ConEdges(con);
    if ln <> nil then
    begin
      b := LBase(ln); n := LCount(ln);
      for e := 0 to n - 1 do
      begin sg := PSingle(b[e]); sg[0] := sg[0] + dx; sg[2] := sg[2] + dx; end;
    end;
    TranslatePolygonChain(ConPoly(con), dx);
  end;
end;

{ The STORY sector "Дицея" is the engine's hardcoded ABSOLUTE index 19. It is
  kept HIDDEN vanilla by having no Voronoi cell (AssignStars builds the cell
  polygon for every con in the list but never sets Visible@+0x09, so a cell-
  less sector simply does not draw); any rebuild that runs ClearLists+
  AssignStars over it would reveal it, so it is EXCLUDED from every rebuild.
  Returns nil when the galaxy has fewer than 20 sectors. }
function StorySectorCon(masterCons: Pointer): Pointer; inline;
begin
  if LCount(masterCons) >= 20 then Result := LGet(masterCons, 19) else Result := nil;
end;

function CreateBoxPolygonTree(left, top, right, bottom: LongInt): Pointer;
var tree, poly: Pointer; rect: array[0..3] of LongInt;
begin
  tree := TPoly2DCreateC;
  try
    poly := TPoly2DCreateC;
    try
      BoundsRectC(left, top, right, bottom, @rect[0]);
      SetFromRectC(poly, @rect[0]);
      SubdivideC(tree, poly); { native Append transfers the polygon to tree }
      poly := nil;
    finally
      if poly <> nil then ObjFreeC(poly);
    end;
    Result := tree;
  except
    ObjFreeC(tree);
    raise;
  end;
end;

{ Rebuild the isolated cluster at the origin after the caller clears its lists. }
procedure RebuildVoronoi(gal, cons: Pointer; mapx, mapy: LongInt);
var polytree: Pointer;
    aPair, bPair: array[0..1] of Single; fx, fy: Single; i, n: LongInt;
begin
  polytree := CreateBoxPolygonTree(0, 0, mapx, mapy);
  try
    fx := 5.0;
    while mapx > fx do
    begin
      aPair[0] := fx; aPair[1] := 0.0;
      bPair[0] := fx; bPair[1] := mapy;
      AddVertexC(polytree, @aPair[0], @bPair[0]);
      fx := fx + 5.0;
    end;
    fy := 5.0;
    while mapy > fy do
    begin
      aPair[0] := 0.0;   aPair[1] := fy;
      bPair[0] := mapx;  bPair[1] := fy;
      AddVertexC(polytree, @aPair[0], @bPair[0]);
      fy := fy + 5.0;
    end;
    AssignStarsC(gal, polytree);
  finally
    ObjFreeC(polytree);
  end;

  n := LCount(cons);
  for i := 0 to n - 1 do ChainEdgesC(LGet(cons, i));
  BuildDistListC(gal);
  for i := 0 to n - 1 do BuildBoundaryC(gal, i);
end;

{$IFDEF GE_TESTHOOKS}
var TestPolygonCreates, TestPolygonFrees: LongInt;

function TestCreatePolygon(cls: Pointer; alloc: Byte): Pointer; register;
begin
  Inc(TestPolygonCreates);
  if TestPolygonCreates = 2 then raise EOutOfMemory.Create('injected polygon allocation failure');
  Result := @TestPolygonCreates;
end;

procedure TestFreePolygon(obj: Pointer); register;
begin
  if obj = @TestPolygonCreates then Inc(TestPolygonFrees);
end;

function Geometry_TestPolygonCleanup: LongInt;
var savedCreate, savedFree, savedClass: PtrUInt; cls: Pointer; failed: Boolean;
begin
  savedCreate := F_TPoly2DCreate; savedFree := F_TObjectFree; savedClass := P_META_POLY;
  cls := nil;
  P_META_POLY := PtrUInt(@cls);
  F_TPoly2DCreate := PtrUInt(@TestCreatePolygon);
  F_TObjectFree := PtrUInt(@TestFreePolygon);
  TestPolygonCreates := 0; TestPolygonFrees := 0;
  failed := False;
  try
    try
      CreateBoxPolygonTree(0, 0, 120, 120);
    except
      on EOutOfMemory do failed := True;
    end;
    if not failed or (TestPolygonCreates <> 2) then Exit(1);
    if TestPolygonFrees <> 1 then Exit(2);
    Result := 0;
  finally
    F_TPoly2DCreate := savedCreate; F_TObjectFree := savedFree; P_META_POLY := savedClass;
  end;
end;
{$ENDIF}

end.
