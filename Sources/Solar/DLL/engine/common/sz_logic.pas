unit sz_logic;
{ ============================================================================
  sz_logic -- the PURE rules of the space zoom (no game access, host-testable: selftest\sz_test.lpr).

    * the LAYER TABLE: which named controls of the star map are world layers and how much of the zoom each one
      takes (parallax). Percent 100 = zooms like the world, 0 = never zooms, between = a share of the zoom delta:
          layer zoom = 1 + (zoom - 1) * Percent / 100
      Everything that is neither world-anchored nor in the table is HUD and is never zoomed.
    * the PASS PLAN: the order the zoomed layers are drawn in (table order for the parallax layers, then the world).
    * zoom arithmetic: wheel step with the snap at 100 %, the visible world size, screen <-> zoomed coordinates.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  SZ_MAX_LAYERS = 16;
  SZ_G_MAIN = -1;         { the world pass (everything at the full zoom) }
  SZ_G_HUD  = -3;         { never zoomed }

type
  TSzLayer = record
    Prefix: WideString;
    Exact: Boolean;       { the name must equal Prefix; otherwise it only has to start with it }
    Percent: LongInt;     { 0..100 }
  end;

  TSzLayers = record
    n: LongInt;
    l: array[0..SZ_MAX_LAYERS - 1] of TSzLayer;
  end;

  TSzPlan = record
    n: LongInt;
    group: array[0..SZ_MAX_LAYERS] of LongInt;   { table index of the layer, SZ_G_MAIN for the world pass (last) }
    zoom: array[0..SZ_MAX_LAYERS] of Double;
  end;

{ the built-in table (what the shipped StarMap layout needs) }
procedure SzLayersDefault(var T: TSzLayers);
{ append a layer; False when the table is full or the name is empty }
function SzLayersAdd(var T: TSzLayers; const prefix: WideString; exact: Boolean; percent: LongInt): Boolean;
{ index of the FIRST table entry matching the control name, -1 when none (nm = nil -> -1) }
function SzLayerOf(const T: TSzLayers; nm: PWideChar): LongInt;

function SzLayerZoom(zoom: Double; percent: LongInt): Double;
procedure SzBuildPlan(const T: TSzLayers; zoom: Double; var P: TSzPlan);

function SzClamp(v, lo, hi: LongInt): LongInt;
{ visible length of the world region for a panel length at a zoom, clamped to a sane buffer size }
function SzVisible(len: LongInt; zoom: Double): LongInt;
{ screen coordinate seen through the zoom about the centre c }
function SzMapAxis(c, raw: LongInt; zoom: Double): LongInt;
{ wheel: next zoom for `delta` (120 per notch); snaps at exactly 100 % and clamps to [minZ, maxZ] }
function SzNextZoom(cur, step: Double; delta: LongInt; minZ, maxZ: Double): Double;

implementation

uses Math;

procedure SzLayersDefault(var T: TSzLayers);
begin
  T.n := 0;
  { table order = drawing order of the parallax passes: back to front }
  SzLayersAdd(T, 'SpaceImg', False, 15);        { nebulae (depth ~5.5..9.6) }
  SzLayersAdd(T, 'StarField', True, 25);        { the star field + the backdrop picture (the picture does not zoom at all) }
  SzLayersAdd(T, 'StarField', False, 100);      { the other StarField* layers belong to the world }
  SzLayersAdd(T, 'CircleAction', False, 100);
  SzLayersAdd(T, 'PlayerPath', False, 100);
  SzLayersAdd(T, 'ShipPath', False, 100);
end;

function SzLayersAdd(var T: TSzLayers; const prefix: WideString; exact: Boolean; percent: LongInt): Boolean;
begin
  Result := False;
  if (prefix = '') or (T.n >= SZ_MAX_LAYERS) then Exit;
  T.l[T.n].Prefix := prefix;
  T.l[T.n].Exact := exact;
  T.l[T.n].Percent := SzClamp(percent, 0, 100);
  Inc(T.n);
  Result := True;
end;

function SzLayerOf(const T: TSzLayers; nm: PWideChar): LongInt;
var i, j, len: LongInt; ok: Boolean;
begin
  Result := -1;
  if nm = nil then Exit;
  for i := 0 to T.n - 1 do
  begin
    len := Length(T.l[i].Prefix);
    ok := True;
    for j := 1 to len do
      if nm[j - 1] <> T.l[i].Prefix[j] then begin ok := False; Break; end;
    if ok and T.l[i].Exact and (nm[len] <> #0) then ok := False;
    if ok then begin Result := i; Exit; end;
  end;
end;

function SzLayerZoom(zoom: Double; percent: LongInt): Double;
begin
  if percent >= 100 then Result := zoom
  else if percent <= 0 then Result := 1.0
  else Result := 1.0 + (zoom - 1.0) * percent / 100.0;
end;

procedure SzBuildPlan(const T: TSzLayers; zoom: Double; var P: TSzPlan);
var i: LongInt;
begin
  P.n := 0;
  for i := 0 to T.n - 1 do
    if T.l[i].Percent < 100 then
    begin
      P.group[P.n] := i;
      P.zoom[P.n] := SzLayerZoom(zoom, T.l[i].Percent);
      Inc(P.n);
    end;
  P.group[P.n] := SZ_G_MAIN;
  P.zoom[P.n] := zoom;
  Inc(P.n);
end;

function SzClamp(v, lo, hi: LongInt): LongInt;
begin
  if v < lo then v := lo;
  if v > hi then v := hi;
  Result := v;
end;

function SzVisible(len: LongInt; zoom: Double): LongInt;
begin
  Result := SzClamp(Round(len / zoom), 32, 6000);
end;

function SzMapAxis(c, raw: LongInt; zoom: Double): LongInt;
begin
  Result := c + Round((raw - c) / zoom);
end;

function SzNextZoom(cur, step: Double; delta: LongInt; minZ, maxZ: Double): Double;
var nz: Double;
begin
  nz := cur * Exp(Ln(step) * (delta / 120.0));
  if ((cur < 1.0) and (nz > 1.0)) or ((cur > 1.0) and (nz < 1.0)) then nz := 1.0;
  if Abs(nz - 1.0) < 0.02 then nz := 1.0;
  if nz < minZ then nz := minZ;
  if nz > maxZ then nz := maxZ;
  Result := nz;
end;

end.
