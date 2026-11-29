unit aspect_logic;
{ Pure rule of the galaxy-map aspect fit (entity galaxy_aspect): the galaxy size X x Y is given, the map field has the aspect W : H;
  the new size keeps the AREA (so the star density and the typical distances between stars stay the same) and has the aspect W : H:
    X' = sqrt(X * Y * W / H),  Y' = sqrt(X * Y * H / W).
  The sizes are integers, so the plain rounding can miss the aspect by up to ~1% (side bars of ~10 px): the unit looks at the heights around Y' (X from
  the aspect), keeps those whose area is within ASPECT_AREA_PCT of the original and takes the one with the smallest aspect error. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  ASPECT_AREA_PCT = 3;       { the allowed change of the area, percent }
  ASPECT_SPAN = 4;           { heights Y' +- this many are tried }
  ASPECT_MAX = 100000;       { a W, H or size above this is not a real number: the fit is refused }

{ False = nothing to do (a number is not positive / too big): nx, ny stay x, y }
function AspectFit(x, y, w, h: LongInt; out nx, ny: LongInt): Boolean;

implementation

function RoundAtLeast1(v: Double): LongInt;
begin
  Result := Round(v);
  if Result < 1 then Result := 1;
end;

function AspectFit(x, y, w, h: LongInt; out nx, ny: LongInt): Boolean;
var area, ar, e, bestE, d: Double; ny0, cy, cx: LongInt;
begin
  nx := x; ny := y;
  Result := False;
  if (x <= 0) or (y <= 0) or (w <= 0) or (h <= 0) then Exit;
  if (x > ASPECT_MAX) or (y > ASPECT_MAX) or (w > ASPECT_MAX) or (h > ASPECT_MAX) then Exit;
  area := Double(x) * Double(y);
  ar := Double(w) / Double(h);
  nx := RoundAtLeast1(Sqrt(area * ar));
  ny := RoundAtLeast1(Sqrt(area / ar));
  ny0 := ny;
  bestE := Abs(nx / ny - ar) / ar;
  for cy := ny0 - ASPECT_SPAN to ny0 + ASPECT_SPAN do
  begin
    if cy < 1 then Continue;
    cx := RoundAtLeast1(cy * ar);
    d := Abs(Double(cx) * cy - area) / area;
    if d > ASPECT_AREA_PCT / 100.0 then Continue;
    e := Abs(cx / cy - ar) / ar;
    if e < bestE then begin bestE := e; nx := cx; ny := cy; end;
  end;
  Result := True;
end;

end.
