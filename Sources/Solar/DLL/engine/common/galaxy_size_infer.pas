unit galaxy_size_infer;
{ Recover the size of a saved galaxy from constellation border segments.
  The engine saves these coordinates in every SAV, including saves moved from
  another computer. Generation starts from [0, GalaxySizeX] x [0, GalaxySizeY]. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

type
  TGalaxyArmSizes = array[0..15] of record
    Width, Height: LongInt;
  end;

function GgReadGalaxyGeometry(gal: Pointer; count, gap: LongInt; out sizes: TGalaxyArmSizes): Boolean;
function GgInferGalaxySize(gal: Pointer; out sx, sy: LongInt): Boolean;

implementation

uses Math, gg_types, arms_config;

type
  PLine = ^TLine;
  TLine = packed record
    x1, y1, x2, y2: Single;  { TMapLineSegment.StartPoint/EndPoint, aGalaxy.pas }
  end;

function ValidList(list: Pointer; maxCount: LongInt; out count: LongInt): Boolean;
begin
  count := 0;
  Result := PtrUInt(list) > $10000;
  if not Result then Exit;
  count := LCount(list);
  Result := (count >= 0) and (count <= maxCount) and
            ((count = 0) or (PtrUInt(PPointer(PtrUInt(list) + 4)^) > $10000));
end;

{ Each sector stays within its arm. With a positive gap, the saved outlines
  give the bounds of each arm without consulting current generation settings. }
function GgReadGalaxyGeometry(gal: Pointer; count, gap: LongInt; out sizes: TGalaxyArmSizes): Boolean;
type
  TSectorBounds = record
    Left, Right, Top, Bottom: Double;
  end;
const Epsilon = 0.01;
var cons, con, segs: Pointer; line: PLine;
    bounds: array[0..1023] of TSectorBounds;
    sector, arm: TSectorBounds;
    nc, ns, n, i, j, k, a: LongInt;

  function AddPoint(x, y: Single): Boolean;
  begin
    Result := not (IsNan(x) or IsNan(y) or IsInfinite(x) or IsInfinite(y))
      and (Abs(x) <= 2000000) and (Abs(y) <= 4096);
    if not Result then Exit;
    sector.Left := Min(sector.Left, x); sector.Right := Max(sector.Right, x);
    sector.Top := Min(sector.Top, y); sector.Bottom := Max(sector.Bottom, y);
  end;

  function StoreArm: Boolean;
  var w, h: LongInt;
  begin
    w := Round(arm.Right - arm.Left); h := Round(arm.Bottom);
    Result := (Abs(arm.Top) < Epsilon) and (w >= 16) and (w <= 4096)
      and (h >= 16) and (h <= 4096)
      and (Abs(arm.Right - arm.Left - w) < Epsilon) and (Abs(arm.Bottom - h) < Epsilon);
    if Result then begin sizes[a].Width := w; sizes[a].Height := h; end;
  end;

begin
  Result := False;
  FillChar(sizes, SizeOf(sizes), 0);
  if (PtrUInt(gal) < $10000) or (count < 1) or (count > Length(sizes)) then Exit;
  if (count > 1) and (gap = 0) then Exit;
  cons := GalCons(gal);
  if not ValidList(cons, Length(bounds), nc) or (nc < 1) then Exit;
  FillChar(bounds, SizeOf(bounds), 0);
  n := 0;
  for i := 0 to nc - 1 do
  begin
    con := LGet(cons, i);
    if PtrUInt(con) < $10000 then Exit;
    sector.Left := 2000001; sector.Right := -2000001;
    sector.Top := 4097; sector.Bottom := -4097;
    for k := 0 to 1 do
    begin
      segs := PPointer(PtrUInt(con) + $20 + PtrUInt(k) * 4)^;
      if not ValidList(segs, 16384, ns) then Exit;
      for j := 0 to ns - 1 do
      begin
        line := PLine(LGet(segs, j));
        if PtrUInt(line) < $10000 then Exit;
        if not AddPoint(line^.x1, line^.y1) or not AddPoint(line^.x2, line^.y2) then Exit;
      end;
    end;
    if sector.Right < sector.Left then Continue;
    j := n;
    while (j > 0) and (bounds[j - 1].Left > sector.Left) do
    begin bounds[j] := bounds[j - 1]; Dec(j); end;
    bounds[j] := sector;
    Inc(n);
  end;
  if (n = 0) or (Abs(bounds[0].Left) >= Epsilon) then Exit;
  arm := bounds[0];
  a := 0;
  for i := 1 to n - 1 do
  begin
    sector := bounds[i];
    if (count > 1) and (sector.Left > arm.Right + Epsilon) then
    begin
      if (a >= count - 1) or (Abs(sector.Left - arm.Right - gap) >= Epsilon)
        or not StoreArm then Exit;
      Inc(a);
      arm := sector;
    end
    else
    begin
      arm.Right := Max(arm.Right, sector.Right);
      arm.Top := Min(arm.Top, sector.Top);
      arm.Bottom := Max(arm.Bottom, sector.Bottom);
    end;
  end;
  Result := (a = count - 1) and StoreArm;
end;

function GgInferGalaxySize(gal: Pointer; out sx, sy: LongInt): Boolean;
var cons, con, segs, seg: Pointer; line: PLine;
    nc, ns, i, j, k, t, seen, arms, gap, inheritedCount, fixedSum,
    width16, width17, expectedY: LongInt;
    px, py: array[0..1] of Single;
    loX, loY, hiX, hiY, homeHiY: Double;
begin
  Result := False; sx := 0; sy := 0;
  if PtrUInt(gal) < $10000 then Exit;
  arms := GgGetGalaxyCount;
  gap := GgGetClusterGap;
  cons := GalCons(gal);
  if not ValidList(cons, 1024, nc) or (nc < 8) then Exit;
  loX := 200000; loY := 4096; hiX := 0; hiY := 0; seen := 0;
  for i := 0 to nc - 1 do
  begin
    con := PPointer(PtrUInt(PPointer(PtrUInt(cons) + 4)^) + PtrUInt(i) * 4)^;
    if PtrUInt(con) < $10000 then Exit;
    { Current outlines and the saved backup of hidden outlines. }
    for k := 0 to 1 do
    begin
      segs := PPointer(PtrUInt(con) + $20 + PtrUInt(k) * 4)^;
      if not ValidList(segs, 16384, ns) then Exit;
      for j := 0 to ns - 1 do
      begin
        seg := PPointer(PtrUInt(PPointer(PtrUInt(segs) + 4)^) + PtrUInt(j) * 4)^;
        if PtrUInt(seg) < $10000 then Exit;
        line := PLine(seg);
        px[0] := line^.x1; py[0] := line^.y1;
        px[1] := line^.x2; py[1] := line^.y2;
        Inc(seen);
        for t := 0 to 1 do
        begin
          if IsNan(px[t]) or IsNan(py[t]) or IsInfinite(px[t]) or IsInfinite(py[t]) or
             (Abs(px[t]) > 200000) or (Abs(py[t]) > 4096) then Exit;
          if px[t] < loX then loX := px[t];
          if py[t] < loY then loY := py[t];
          if px[t] > hiX then hiX := px[t];
          if py[t] > hiY then hiY := py[t];
        end;
      end;
    end;
  end;
  { Recover the home width from the total span. Added arms either inherit it
    or have their own fixed width. Comparing two legal home widths distinguishes
    the cases without depending on the current Lang home size. }
  inheritedCount := 1; fixedSum := 0;
  for i := 1 to arms - 1 do
  begin
    width16 := GgGetArmSizeX(i, 16);
    width17 := GgGetArmSizeX(i, 17);
    if width16 <> width17 then Inc(inheritedCount) else Inc(fixedSum, width16);
  end;
  sx := Round((hiX - fixedSum - (arms - 1) * gap) / inheritedCount);
  if (sx < 16) or (sx > 4096) then Exit;
  { Only the first arm can reveal the saved home height when another arm is
    taller. Borders at X <= home width belong to the original arm. }
  homeHiY := 0;
  for i := 0 to nc - 1 do
  begin
    con := LGet(cons, i);
    for k := 0 to 1 do
    begin
      segs := PPointer(PtrUInt(con) + $20 + PtrUInt(k) * 4)^;
      ns := LCount(segs);
      for j := 0 to ns - 1 do
      begin
        line := PLine(LGet(segs, j));
        if (line^.x1 >= 0) and (line^.x1 <= sx) and (line^.y1 > homeHiY) then homeHiY := line^.y1;
        if (line^.x2 >= 0) and (line^.x2 <= sx) and (line^.y2 > homeHiY) then homeHiY := line^.y2;
      end;
    end;
  end;
  sy := Round(homeHiY);
  expectedY := sy;
  for i := 1 to arms - 1 do
    if GgGetArmSizeY(i, sy) > expectedY then expectedY := GgGetArmSizeY(i, sy);
  Result := (seen > 0) and (Abs(loX) < 0.01) and (Abs(loY) < 0.01) and
            (Abs(hiX - (inheritedCount * sx + fixedSum + (arms - 1) * gap)) < 0.01) and
            (Abs(hiY - expectedY) < 0.01) and
            (sx >= 16) and (sy >= 16) and (sx <= 4096) and (sy <= 4096);
  if not Result then begin sx := 0; sy := 0; end;
end;

end.
