unit cluster_view;
{ Which cluster of a multi-arm galaxy is being looked at, and which cluster an object belongs to.
  gViewCluster: the galaxy-map view cluster (-1 = follow the player), set by StarMapSwitchGalaxy and read by the
  map view / labels / zoom. Cluster boundaries use each arm's own width.
  Transcribed unchanged from the legacy GalaxyGrowth.pas. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

var
  gViewCluster: LongInt = -1;

function GgViewClusterIdx: LongInt;
function GgGetPlayerCluster: LongInt;
function GgGetObjectCluster(obj: Pointer): LongInt;
function GgStarOrdinalInArm(star: Pointer): LongInt;

implementation

uses gg_syms, gg_types, arms_config;

{ current galaxy-map view cluster: the button's choice (StarMapSwitchGalaxy)
  if set, else the player's current star's cluster. }
function GgViewClusterIdx: LongInt;
var gc: LongInt; star: Pointer; x: Single;
begin
  gc := GgGetGalaxyCount;
  if gc < 2 then begin Result := -1; Exit; end;
  if (gViewCluster >= 0) and (gViewCluster < gc) then begin Result := gViewCluster; Exit; end;
  star := PPointer(P_PlayerStar)^;
  if PtrUInt(star) > $10000 then x := StarXP(star)^ else x := 0.0;
  Result := GgArmIndexForX(x, MAPXVal);
end;

function GgGetPlayerCluster: LongInt;
var gc: LongInt; star: Pointer; x: Single;
begin
  gc := GgGetGalaxyCount;
  star := PPointer(P_PlayerStar)^;
  if PtrUInt(star) > $10000 then x := StarXP(star)^ else x := 0.0;
  Result := GgArmIndexForX(x, MAPXVal);
end;

{ generalises GgGetPlayerCluster to ANY galaxy object (sector/star/ship/
  planet/station), identified by vtable. Unresolvable -> the player's
  cluster (safe default). Single-galaxy always returns 0. }
function GgGetObjectCluster(obj: Pointer): LongInt;
var gc: LongInt; gal, stars, cons, starVT, conVT, vt, s1, s2, star: Pointer; x: Single;
begin
  gc := GgGetGalaxyCount;
  if gc < 2 then begin Result := 0; Exit; end;
  if PtrUInt(obj) < $10000 then begin Result := GgGetPlayerCluster; Exit; end;

  gal := LiveGalaxy;
  starVT := nil; conVT := nil;
  if gal <> nil then
  begin
    stars := GalStars(gal);
    cons := GalCons(gal);
    if (stars <> nil) and (LCount(stars) > 0) then starVT := PPointer(LGet(stars, 0))^;
    if (cons <> nil) and (LCount(cons) > 0) then conVT := PPointer(LGet(cons, 0))^;
  end;

  vt := PPointer(obj)^;
  if (starVT <> nil) and (vt = starVT) then
    x := StarXP(obj)^
  else if (conVT <> nil) and (vt = conVT) then
    x := ConXP(obj)^
  else
  begin
    s1 := PPointer(PtrUInt(obj) + $18)^;
    s2 := PPointer(PtrUInt(obj) + $24)^;
    star := nil;
    if starVT <> nil then
    begin
      if (PtrUInt(s1) > $10000) and (PPointer(s1)^ = starVT) then star := s1
      else if (PtrUInt(s2) > $10000) and (PPointer(s2)^ = starVT) then star := s2;
    end;
    if star = nil then begin Result := GgGetPlayerCluster; Exit; end;
    x := StarXP(star)^;
  end;

  Result := GgArmIndexForX(x, MAPXVal);
end;

{ Zero-based ordinal within the star's own arm. Galaxy.Stars keeps its global
  indexing for engine references; this value is only for per-arm rules. }
function GgStarOrdinalInArm(star: Pointer): LongInt;
var gal, stars, current: Pointer; n, target, i, arm, local: LongInt;
begin
  Result := -1;
  gal := LiveGalaxy;
  if PtrUInt(gal) < $10000 then Exit;
  stars := GalStars(gal);
  if PtrUInt(stars) < $10000 then Exit;
  n := LCount(stars);
  if (n <= 0) or (n > 32000) then Exit;
  target := -1;
  for i := 0 to n - 1 do
    if LGet(stars, i) = star then begin target := i; Break; end;
  if target < 0 then Exit;
  arm := GgArmIndexForX(StarXP(star)^, MAPXVal);
  local := 0;
  for i := 0 to target - 1 do
  begin
    current := LGet(stars, i);
    if (PtrUInt(current) > $10000) and
       (GgArmIndexForX(StarXP(current)^, MAPXVal) = arm) then Inc(local);
  end;
  Result := local;
end;

end.
