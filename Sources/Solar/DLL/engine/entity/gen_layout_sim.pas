unit gen_layout_sim;
{ ============================================================================
  gen_layout_sim -- engine-independent sector layout generator ("fast mode").

  WHAT IT REPLACES.  TGalaxy.GenerateGalaxyLayout (GAMESOURCE aGalaxy.pas @7703;
  the sector-placement half of Rangers.exe 0x7B36A8) builds a chain of ~2400
  convex 5x5 grid cells, finds the cell under a point by walking that whole
  chain (O(cells) per ray step / per candidate check), grows every sector with
  128 rays, then runs O(n^2 * segments) outline passes (Normalize / Junctions /
  Simplify / IntersectsChain): ~650 ms per ATTEMPT at 82 sectors, and a layout
  is rejected 5..30 times (galaxy_gen.log: SECTOR avg 2.5 s, max 23 s).

  WHAT THIS DOES INSTEAD (same output model, O(cells) per attempt):
    1. centres: the vanilla racial perimeter slots + story sector (verbatim
       rules), neutral centres by best-candidate (blue-noise) sampling that can
       never end on an invalid spot;
    2. the "race of the growth rays" is a discrete Voronoi diagram, so every
       grid cell simply goes to the nearest centre (its own cell is forced);
    3. a sector's outline = its traced boundary loop, simplified EXACTLY like
       the engine (a vertex survives only if it lies on the map frame or >= 3
       sectors meet there -- BuildConstellationOutlineJunctions +
       SimplifyConstellationOutline), as a CCW polygon (numeric x,y);
    4. validation of the final polygons: area band, one simple boundary loop,
       star-shaped about the centre (= the engine's fan triangles cannot
       overlap), no chord crossings / T-junctions between sectors;
    5. on failure the free centres are Lloyd-relaxed (damped) instead of
       re-rolling everything.
  The caller materialises the polygons into engine objects.

  Pure Pascal, no Windows / engine units: compiled both into SolEngine.dll and
  into the stand-alone test bench (DLL\engine\selftest\layout_test.lpr).
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  LS_CELL = 5;

type
  TLSParams = record
    MapX, MapY: LongInt;
    NSec: LongInt;
    StoryIdx: LongInt;        { -1 = no story sector (generic arm) }
    PlayerRace: LongInt;      { 0..4, ignored when StoryIdx < 0 }
    Seed: QWord;
    AreaLo, AreaHi: Double;   { band, multiples of the mean sector area }
    StoryLo: Double;          { lower bound factor for the story sector }
    Candidates: LongInt;      { best-candidate samples per free centre (1 = plain random) }
    MaxAttempts: LongInt;     { fresh centre sets }
    MaxRelax: LongInt;        { Lloyd iterations per centre set }
  end;

  TLSPt = record x, y: Single; end;

  TLSPoly = record
    n: LongInt;
    v: array of TLSPt;        { CCW (numeric x,y), simplified loop }
    area: Double;
  end;

  TLSResult = record
    ok: Boolean;              { a structurally valid layout was produced }
    clean: Boolean;           { ... and every sector is inside the area band }
    attempts, relaxIters: LongInt;
    cols, rows: LongInt;
    cx, cy: array of Single;  { sector centres (MapCenter) }
    poly: array of TLSPoly;
    adj: array of Boolean;    { NSec*NSec, symmetric }
    owner: array of SmallInt; { cols*rows, final cell ownership }
    minArea, maxArea: Double;
    nBad, nShape, nCross, nBand: LongInt;      { counters over all evaluations }
  end;

function LSGenerate(const P: TLSParams; var R: TLSResult): Boolean;
function LSAdj(const R: TLSResult; a, b: LongInt): Boolean;

implementation

uses Math;

{ ---- PRNG: splitmix64 (deterministic, platform independent) ---- }
type
  TRng = record s: QWord; end;

function RngNext(var g: TRng): QWord;
var z: QWord;
begin
  g.s := g.s + QWord($9E3779B97F4A7C15);
  z := g.s;
  z := (z xor (z shr 30)) * QWord($BF58476D1CE4E5B9);
  z := (z xor (z shr 27)) * QWord($94D049BB133111EB);
  Result := z xor (z shr 31);
end;

function RngInt(var g: TRng; lo, hi: LongInt): LongInt;   { inclusive }
begin
  if hi <= lo then Exit(lo);
  Result := lo + LongInt(RngNext(g) mod QWord(hi - lo + 1));
end;

function LSAdj(const R: TLSResult; a, b: LongInt): Boolean;
begin
  Result := R.adj[a * Length(R.cx) + b];
end;

type
  TSim = record
    W, H, n, cols, rows: LongInt;
    cx, cy: array of Double;
    fixedC: array of Boolean;       { racial / story: never relaxed }
    owner: array of SmallInt;
    area: array of Double;          { exact cell area per sector }
    sumx, sumy: array of Double;    { area-weighted centroid accumulators }
  end;

function CellX1(const s: TSim; i: LongInt): LongInt;
begin Result := i * LS_CELL + LS_CELL; if Result > s.W then Result := s.W; end;
function CellY1(const s: TSim; j: LongInt): LongInt;
begin Result := j * LS_CELL + LS_CELL; if Result > s.H then Result := s.H; end;
function VX(const s: TSim; vxi: LongInt): LongInt;
begin Result := vxi * LS_CELL; if Result > s.W then Result := s.W; end;
function VY(const s: TSim; vyi: LongInt): LongInt;
begin Result := vyi * LS_CELL; if Result > s.H then Result := s.H; end;

function OwnerAt(const s: TSim; ci, cj: LongInt): LongInt;
begin
  if (ci < 0) or (cj < 0) or (ci >= s.cols) or (cj >= s.rows) then Result := -2
  else Result := s.owner[cj * s.cols + ci];
end;

function CellIdx(const s: TSim; x, y: Double): LongInt;
var ci, cj: LongInt;
begin
  ci := Trunc(x / LS_CELL); cj := Trunc(y / LS_CELL);
  if ci < 0 then ci := 0;
  if cj < 0 then cj := 0;
  if ci >= s.cols then ci := s.cols - 1;
  if cj >= s.rows then cj := s.rows - 1;
  Result := cj * s.cols + ci;
end;

{ ---------------------------------------------------------------------------
  cell -> nearest centre. Each centre's own cell is forced to it (the vanilla
  growth claims the centre cell first); ties go to the lower index (vanilla
  rays of lower-index sectors move first inside a pass).
  --------------------------------------------------------------------------- }
procedure AssignCells(var s: TSim);
var i, j, k, best: LongInt; mx, my, dx, dy, d, bd, ca, x0, y0: Double;
begin
  for k := 0 to s.n - 1 do begin s.area[k] := 0; s.sumx[k] := 0; s.sumy[k] := 0; end;
  for j := 0 to s.rows - 1 do
  begin
    y0 := j * LS_CELL;
    my := (y0 + CellY1(s, j)) * 0.5;
    for i := 0 to s.cols - 1 do
    begin
      x0 := i * LS_CELL;
      mx := (x0 + CellX1(s, i)) * 0.5;
      best := 0; bd := 1.0E30;
      for k := 0 to s.n - 1 do
      begin
        dx := s.cx[k] - mx; dy := s.cy[k] - my;
        d := dx * dx + dy * dy;
        if d < bd then begin bd := d; best := k; end;
      end;
      s.owner[j * s.cols + i] := SmallInt(best);
    end;
  end;
  for k := 0 to s.n - 1 do
    s.owner[CellIdx(s, s.cx[k], s.cy[k])] := SmallInt(k);
  for j := 0 to s.rows - 1 do
    for i := 0 to s.cols - 1 do
    begin
      k := s.owner[j * s.cols + i];
      x0 := i * LS_CELL; y0 := j * LS_CELL;
      ca := (CellX1(s, i) - x0) * (CellY1(s, j) - y0);
      s.area[k] := s.area[k] + ca;
      s.sumx[k] := s.sumx[k] + ca * (x0 + CellX1(s, i)) * 0.5;
      s.sumy[k] := s.sumy[k] + ca * (y0 + CellY1(s, j)) * 0.5;
    end;
end;

{ number of distinct sectors that have an outline vertex at lattice vertex
  (vxi,vyi): present among the 4 surrounding cells and not covering all four
  (outside-of-map cells never match a sector). }
function VertexCount(const s: TSim; vxi, vyi: LongInt): LongInt;
var o: array[0..3] of LongInt; a, b: LongInt; dup: Boolean;
begin
  o[0] := OwnerAt(s, vxi - 1, vyi - 1); o[1] := OwnerAt(s, vxi, vyi - 1);
  o[2] := OwnerAt(s, vxi - 1, vyi);     o[3] := OwnerAt(s, vxi, vyi);
  if (o[0] = o[1]) and (o[1] = o[2]) and (o[2] = o[3]) then Exit(0);
  Result := 0;
  for a := 0 to 3 do
    if o[a] >= 0 then
    begin
      dup := False;
      for b := 0 to a - 1 do if o[b] = o[a] then dup := True;
      if not dup then Inc(Result);
    end;
end;

function KeepVertex(const s: TSim; vxi, vyi: LongInt): Boolean;
begin
  Result := (vxi = 0) or (vyi = 0) or (vxi = s.cols) or (vyi = s.rows)
         or (VertexCount(s, vxi, vyi) > 2);
end;

type
  TEdge = record fx, fy, tx, ty: SmallInt; own: SmallInt; end;

{ ---------------------------------------------------------------------------
  Trace + simplify every sector. Returns the number of structurally broken
  sectors (hole / disconnected / pinch / < 3 kept vertices / wrong winding);
  their polygons are left empty.
  --------------------------------------------------------------------------- }
function BuildPolys(const s: TSim; var polys: array of TLSPoly): LongInt;
var
  edges: array of TEdge;
  head, nxt, perSec: array of LongInt;
  pts: array of TLSPt;
  ne, nv, i, j, k, e, sec, startE, cur, cnt, kept, guard, found, nfound: LongInt;
  c: LongInt;
  sh: Double;
begin
  Result := 0;
  nv := (s.cols + 1) * (s.rows + 1);
  ne := 0;
  for j := 0 to s.rows - 1 do
    for i := 0 to s.cols - 1 do
    begin
      c := s.owner[j * s.cols + i];
      if OwnerAt(s, i, j - 1) <> c then Inc(ne);
      if OwnerAt(s, i + 1, j) <> c then Inc(ne);
      if OwnerAt(s, i, j + 1) <> c then Inc(ne);
      if OwnerAt(s, i - 1, j) <> c then Inc(ne);
    end;
  SetLength(edges, ne);
  SetLength(nxt, ne);
  SetLength(head, nv);
  SetLength(perSec, s.n);
  SetLength(pts, ne + 1);
  for i := 0 to nv - 1 do head[i] := -1;
  for i := 0 to s.n - 1 do perSec[i] := 0;
  e := 0;
  for j := 0 to s.rows - 1 do
    for i := 0 to s.cols - 1 do
    begin
      c := s.owner[j * s.cols + i];
      if OwnerAt(s, i, j - 1) <> c then      { top: east }
      begin edges[e].fx := i; edges[e].fy := j; edges[e].tx := i + 1; edges[e].ty := j; edges[e].own := c; Inc(e); end;
      if OwnerAt(s, i + 1, j) <> c then      { right: south }
      begin edges[e].fx := i + 1; edges[e].fy := j; edges[e].tx := i + 1; edges[e].ty := j + 1; edges[e].own := c; Inc(e); end;
      if OwnerAt(s, i, j + 1) <> c then      { bottom: west }
      begin edges[e].fx := i + 1; edges[e].fy := j + 1; edges[e].tx := i; edges[e].ty := j + 1; edges[e].own := c; Inc(e); end;
      if OwnerAt(s, i - 1, j) <> c then      { left: north }
      begin edges[e].fx := i; edges[e].fy := j + 1; edges[e].tx := i; edges[e].ty := j; edges[e].own := c; Inc(e); end;
    end;
  for e := 0 to ne - 1 do
  begin
    k := edges[e].fy * (s.cols + 1) + edges[e].fx;
    nxt[e] := head[k]; head[k] := e;
    Inc(perSec[edges[e].own]);
  end;

  for sec := 0 to s.n - 1 do
  begin
    polys[sec].n := 0; polys[sec].area := 0; SetLength(polys[sec].v, 0);
    if perSec[sec] = 0 then begin Inc(Result); Continue; end;
    startE := -1;
    for e := 0 to ne - 1 do
      if edges[e].own = sec then begin startE := e; Break; end;
    cnt := 0; kept := 0; cur := startE; guard := 0;
    repeat
      Inc(cnt);
      if KeepVertex(s, edges[cur].fx, edges[cur].fy) then
      begin
        pts[kept].x := VX(s, edges[cur].fx);
        pts[kept].y := VY(s, edges[cur].fy);
        Inc(kept);
      end;
      k := edges[cur].ty * (s.cols + 1) + edges[cur].tx;
      found := -1; nfound := 0;
      e := head[k];
      while e >= 0 do
      begin
        if edges[e].own = sec then begin Inc(nfound); found := e; end;
        e := nxt[e];
      end;
      if nfound <> 1 then begin cnt := -1; Break; end;     { open end / pinch }
      cur := found;
      Inc(guard);
    until (cur = startE) or (guard > ne + 2);
    if (cnt <> perSec[sec]) or (kept < 3) then begin Inc(Result); Continue; end;
    sh := 0;
    for i := 0 to kept - 1 do
    begin
      k := (i + 1) mod kept;
      sh := sh + Double(pts[i].x) * pts[k].y - Double(pts[k].x) * pts[i].y;
    end;
    if sh <= 0 then begin Inc(Result); Continue; end;
    polys[sec].n := kept;
    SetLength(polys[sec].v, kept);
    for i := 0 to kept - 1 do polys[sec].v[i] := pts[i];
    polys[sec].area := sh * 0.5;
  end;
end;

function Cross2(ax, ay, bx, by: Double): Double;
begin Result := ax * by - ay * bx; end;

{ fan triangles about the centre cannot overlap <=> every consecutive cross
  product is positive and the polygon winds exactly once around the centre }
function StarShaped(const p: TLSPoly; cx, cy: Double): Boolean;
var i, k: LongInt; a, b, c, d, cr, tot: Double;
begin
  Result := False;
  if p.n < 3 then Exit;
  tot := 0;
  for i := 0 to p.n - 1 do
  begin
    k := (i + 1) mod p.n;
    a := p.v[i].x - cx; b := p.v[i].y - cy;
    c := p.v[k].x - cx; d := p.v[k].y - cy;
    cr := Cross2(a, b, c, d);
    if cr <= 1.0E-6 then Exit;
    tot := tot + ArcTan2(cr, a * c + b * d);
  end;
  Result := Abs(tot - 2 * Pi) < 1.0E-3;
end;

type
  TSeg = record x1, y1, x2, y2: Single; own: LongInt; end;

{ proper crossing of two segments of DIFFERENT sectors, or a vertex of one
  lying strictly inside a chord of another (T-junction) -> overlap }
function PolysCross(const polys: array of TLSPoly; n: LongInt): Boolean;
var segs: array of TSeg; ns, i, j, k, total: LongInt;
    d1, d2, d3, d4, t, l2, mnx, mxx, mny, mxy: Double; px, py: Double;
begin
  Result := False;
  total := 0;
  for i := 0 to n - 1 do Inc(total, polys[i].n);
  SetLength(segs, total);
  ns := 0;
  for i := 0 to n - 1 do
    for j := 0 to polys[i].n - 1 do
    begin
      k := (j + 1) mod polys[i].n;
      segs[ns].x1 := polys[i].v[j].x; segs[ns].y1 := polys[i].v[j].y;
      segs[ns].x2 := polys[i].v[k].x; segs[ns].y2 := polys[i].v[k].y;
      segs[ns].own := i; Inc(ns);
    end;
  for i := 0 to ns - 1 do
  begin
    mnx := Min(segs[i].x1, segs[i].x2); mxx := Max(segs[i].x1, segs[i].x2);
    mny := Min(segs[i].y1, segs[i].y2); mxy := Max(segs[i].y1, segs[i].y2);
    for j := i + 1 to ns - 1 do
    begin
      if segs[i].own = segs[j].own then Continue;
      if (segs[j].x1 < mnx) and (segs[j].x2 < mnx) then Continue;
      if (segs[j].x1 > mxx) and (segs[j].x2 > mxx) then Continue;
      if (segs[j].y1 < mny) and (segs[j].y2 < mny) then Continue;
      if (segs[j].y1 > mxy) and (segs[j].y2 > mxy) then Continue;
      d1 := Cross2(segs[j].x2 - segs[j].x1, segs[j].y2 - segs[j].y1, segs[i].x1 - segs[j].x1, segs[i].y1 - segs[j].y1);
      d2 := Cross2(segs[j].x2 - segs[j].x1, segs[j].y2 - segs[j].y1, segs[i].x2 - segs[j].x1, segs[i].y2 - segs[j].y1);
      d3 := Cross2(segs[i].x2 - segs[i].x1, segs[i].y2 - segs[i].y1, segs[j].x1 - segs[i].x1, segs[j].y1 - segs[i].y1);
      d4 := Cross2(segs[i].x2 - segs[i].x1, segs[i].y2 - segs[i].y1, segs[j].x2 - segs[i].x1, segs[j].y2 - segs[i].y1);
      if (d1 * d2 < 0) and (d3 * d4 < 0) then Exit(True);
    end;
  end;
  for i := 0 to n - 1 do
    for j := 0 to polys[i].n - 1 do
    begin
      px := polys[i].v[j].x; py := polys[i].v[j].y;
      for k := 0 to ns - 1 do
      begin
        if segs[k].own = i then Continue;
        l2 := Sqr(segs[k].x2 - segs[k].x1) + Sqr(segs[k].y2 - segs[k].y1);
        if l2 <= 0 then Continue;
        if Abs(Cross2(segs[k].x2 - segs[k].x1, segs[k].y2 - segs[k].y1, px - segs[k].x1, py - segs[k].y1)) > 1.0E-4 then Continue;
        t := ((px - segs[k].x1) * (segs[k].x2 - segs[k].x1) + (py - segs[k].y1) * (segs[k].y2 - segs[k].y1)) / l2;
        if (t > 1.0E-4) and (t < 1.0 - 1.0E-4) then Exit(True);
      end;
    end;
end;

procedure BuildAdjacency(const s: TSim; var adj: array of Boolean);
var i, j, a, b: LongInt;
begin
  for i := 0 to s.n * s.n - 1 do adj[i] := False;
  for j := 0 to s.rows - 1 do
    for i := 0 to s.cols - 1 do
    begin
      a := s.owner[j * s.cols + i];
      if i + 1 < s.cols then
      begin
        b := s.owner[j * s.cols + i + 1];
        if a <> b then begin adj[a * s.n + b] := True; adj[b * s.n + a] := True; end;
      end;
      if j + 1 < s.rows then
      begin
        b := s.owner[(j + 1) * s.cols + i];
        if a <> b then begin adj[a * s.n + b] := True; adj[b * s.n + a] := True; end;
      end;
    end;
end;

{ ---------------------------------------------------------------------------
  centre placement
  --------------------------------------------------------------------------- }
{ a free centre may sit at (x,y) if it is on a different cell and >= sep from
  every other centre that is already placed }
function SpotOk(const s: TSim; const placed: array of Boolean; i: LongInt;
                x, y, sep: Double; out nearest: Double): Boolean;
var c, k: LongInt; dx, dy, d: Double;
begin
  Result := True; nearest := 1.0E30;
  k := CellIdx(s, x, y);
  for c := 0 to s.n - 1 do
  begin
    if (c = i) or (not placed[c]) then Continue;
    if CellIdx(s, s.cx[c], s.cy[c]) = k then Exit(False);
    dx := s.cx[c] - x; dy := s.cy[c] - y;
    d := Sqrt(dx * dx + dy * dy);
    if d < nearest then nearest := d;
  end;
  if nearest < sep then Result := False;
end;

procedure PlaceCenters(var s: TSim; const P: TLSParams; var g: TRng; minD: LongInt);
var
  idx8: array[0..7] of LongInt;
  coal: array[0..4] of LongInt;
  slotX, slotY: array[0..7] of Double;
  placed: array of Boolean;
  W, H, bcoll, sep, nearest, bestD, bx, by, x, y: Double;
  t, i, k, N, humanPos, a, b2, tmp, nCoal, c, src, src2, dirx, diry, cand, tries, round: LongInt;
  found: Boolean;
begin
  W := s.W; H := s.H;
  bcoll := minD * 0.4;
  SetLength(placed, s.n);
  for i := 0 to s.n - 1 do begin placed[i] := False; s.fixedC[i] := False; end;

  { --- race order: rotate by 2*t (vanilla: t in 0..3, two decrements each) --- }
  for i := 0 to 7 do idx8[i] := i;
  t := RngInt(g, 0, 3);
  while t > 0 do
  begin
    for i := 0 to 7 do idx8[i] := ((idx8[i] - 2) mod 8 + 8) mod 8;
    Dec(t);
  end;
  nCoal := 0; humanPos := 0;
  for i := 0 to 7 do
    if idx8[i] < 5 then
    begin
      coal[nCoal] := i; Inc(nCoal);
      if idx8[i] = 2 then humanPos := i;
    end;
  N := 0;
  if P.StoryIdx >= 0 then
    repeat
      repeat
        a := coal[RngInt(g, 0, 4)]; b2 := coal[RngInt(g, 0, 4)];
      until a <> b2;
      tmp := idx8[a]; idx8[a] := idx8[b2]; idx8[b2] := tmp;
      Inc(N);
    until (N > 3) and (P.PlayerRace = idx8[humanPos])
  else
    while N < 6 do          { generic arm: just shuffle the coalition slots }
    begin
      repeat
        a := coal[RngInt(g, 0, 4)]; b2 := coal[RngInt(g, 0, 4)];
      until a <> b2;
      tmp := idx8[a]; idx8[a] := idx8[b2]; idx8[b2] := tmp;
      Inc(N);
    end;

  { --- racial perimeter slots (aGalaxy.pas 7793..7830) --- }
  slotX[0] := minD * 0.6;          slotY[0] := minD * 0.6;
  slotX[1] := W / 2 - 1;           slotY[1] := minD * 0.6;
  slotX[2] := W - minD * 0.6 - 2;  slotY[2] := minD * 0.6;
  slotX[3] := W - minD * 0.4 - 2;  slotY[3] := H / 2 - 1;
  slotX[4] := W - minD * 0.6 - 2;  slotY[4] := H - minD * 0.6 - 2;
  slotX[5] := W / 2 - 1;           slotY[5] := H - minD * 0.6 - 2;
  slotX[6] := minD * 0.6;          slotY[6] := H - minD * 0.6 - 2;
  slotX[7] := minD * 0.6;          slotY[7] := H / 2 - 1;
  for i := 0 to 7 do
  begin
    c := idx8[i];
    s.cx[c] := RngInt(g, 0, 2) + slotX[i];
    s.cy[c] := RngInt(g, 0, 2) + slotY[i];
    s.fixedC[c] := True; placed[c] := True;
  end;

  { --- story sector beside the player's racial sector --- }
  if P.StoryIdx >= 0 then
  begin
    i := humanPos;
    src := idx8[i];
    if (W * 0.15) > s.cx[src] then dirx := 1 else dirx := -1;
    if (H * 0.2) > s.cy[src] then diry := 1 else diry := -1;
    if diry = 1 then src2 := idx8[1] else src2 := idx8[5];
    s.cx[P.StoryIdx] := s.cx[src2] + 6 * dirx;
    s.cy[P.StoryIdx] := s.cy[src2] - 4 * diry;
    s.cx[src2] := s.cx[src2] - 4 * dirx;
    s.fixedC[P.StoryIdx] := True; placed[P.StoryIdx] := True;
  end;

  { --- free centres: best-candidate sampling (Mitchell) --- }
  for i := 8 to s.n - 1 do
  begin
    if s.fixedC[i] then Continue;
    sep := minD; if sep < 7 then sep := 7;
    found := False; bx := 0; by := 0;
    for round := 0 to 40 do
    begin
      bestD := -1; cand := 0; tries := 0;
      while (cand < P.Candidates) and (tries < P.Candidates * 12) do
      begin
        Inc(tries);
        x := RngInt(g, 0, s.W - 1) + 1;
        y := RngInt(g, 0, s.H - 1) + 1;
        if (x < bcoll) or (x > W - bcoll) or (y < bcoll) or (y > H - bcoll) then Continue;
        if not SpotOk(s, placed, i, x, y, sep, nearest) then Continue;
        Inc(cand);
        if nearest > bestD then begin bestD := nearest; bx := x; by := y; end;
      end;
      if bestD >= 0 then begin found := True; Break; end;
      sep := sep * 0.9;                 { spacing too tight: loosen, never accept a bad spot }
      if sep < 1.0 then sep := 1.0;
    end;
    if not found then
    begin
      { exhaustive: any free cell centre }
      for k := 0 to s.cols * s.rows - 1 do
      begin
        x := (k mod s.cols) * LS_CELL + LS_CELL * 0.5;
        y := (k div s.cols) * LS_CELL + LS_CELL * 0.5;
        if SpotOk(s, placed, i, x, y, 0, nearest) then begin bx := x; by := y; found := True; Break; end;
      end;
    end;
    s.cx[i] := bx; s.cy[i] := by; placed[i] := True;
  end;
end;

{ one damped Lloyd step on the free centres. The target must keep the vanilla
  invariants (>= 7 apart, different cells, inside the border margin). }
procedure RelaxCenters(var s: TSim; minD: LongInt; alpha: Double);
var i: LongInt; nx, ny, bc, nearest: Double; placed: array of Boolean;
begin
  bc := minD * 0.4;
  SetLength(placed, s.n);
  for i := 0 to s.n - 1 do placed[i] := True;
  for i := 0 to s.n - 1 do
  begin
    if s.fixedC[i] or (s.area[i] <= 0) then Continue;
    nx := s.cx[i] + alpha * (s.sumx[i] / s.area[i] - s.cx[i]);
    ny := s.cy[i] + alpha * (s.sumy[i] / s.area[i] - s.cy[i]);
    if nx < bc then nx := bc; if nx > s.W - bc then nx := s.W - bc;
    if ny < bc then ny := bc; if ny > s.H - bc then ny := s.H - bc;
    if SpotOk(s, placed, i, nx, ny, 7, nearest) then begin s.cx[i] := nx; s.cy[i] := ny; end;
  end;
end;

{ ---------------------------------------------------------------------------
  evaluation of the current assignment.
    structural: broken loops + non-star-shaped + crossings (hard failures)
    viol: total relative band violation (0 = every sector inside its band)
  --------------------------------------------------------------------------- }
procedure Evaluate(const s: TSim; const P: TLSParams; var polys: array of TLSPoly;
                   var R: TLSResult; out structural: LongInt; out viol: Double);
var i, bad: LongInt; avg, lo, hi: Double;
begin
  structural := 0; viol := 0;
  bad := BuildPolys(s, polys);
  Inc(R.nBad, bad);
  structural := bad;
  for i := 0 to s.n - 1 do
    if polys[i].n >= 3 then
      if not StarShaped(polys[i], s.cx[i], s.cy[i]) then
      begin Inc(structural); Inc(R.nShape); polys[i].n := 0; end;
  if structural = 0 then
    if PolysCross(polys, s.n) then begin Inc(structural); Inc(R.nCross); end;
  avg := Double(s.W) * s.H / s.n;
  for i := 0 to s.n - 1 do
  begin
    if polys[i].n < 3 then Continue;
    lo := P.AreaLo * avg; hi := P.AreaHi * avg;
    if i = P.StoryIdx then lo := P.StoryLo * avg;
    if polys[i].area < lo then viol := viol + (lo - polys[i].area) / avg
    else if polys[i].area > hi then viol := viol + (polys[i].area - hi) / avg;
  end;
  if viol > 0 then Inc(R.nBand);
end;

procedure StoreResult(const s: TSim; const polys: array of TLSPoly; var R: TLSResult;
                      attempts, relaxIters: LongInt; clean: Boolean);
var i: LongInt; mn, mx: Double;
begin
  R.ok := True; R.clean := clean;
  R.attempts := attempts; R.relaxIters := relaxIters;
  R.cols := s.cols; R.rows := s.rows;
  SetLength(R.cx, s.n); SetLength(R.cy, s.n); SetLength(R.poly, s.n);
  SetLength(R.adj, s.n * s.n); SetLength(R.owner, s.cols * s.rows);
  mn := 1.0E30; mx := 0;
  for i := 0 to s.n - 1 do
  begin
    R.cx[i] := s.cx[i]; R.cy[i] := s.cy[i];
    R.poly[i] := polys[i];
    if polys[i].area < mn then mn := polys[i].area;
    if polys[i].area > mx then mx := polys[i].area;
  end;
  Move(s.owner[0], R.owner[0], Length(R.owner) * SizeOf(SmallInt));
  BuildAdjacency(s, R.adj);
  R.minArea := mn; R.maxArea := mx;
end;

function LSGenerate(const P: TLSParams; var R: TLSResult): Boolean;
var
  s: TSim; g: TRng; polys: array of TLSPoly;
  attempt, relax, structural, minD, i, bestAttempt, bestRelax: LongInt;
  viol, bestViol: Double;
  haveBest: Boolean;
  bestPolys: array of TLSPoly;
  bestS: TSim;
begin
  Result := False;
  R.ok := False; R.clean := False; R.attempts := 0; R.relaxIters := 0;
  R.nBad := 0; R.nShape := 0; R.nCross := 0; R.nBand := 0;
  s.W := P.MapX; s.H := P.MapY; s.n := P.NSec;
  s.cols := (s.W + LS_CELL - 1) div LS_CELL;
  s.rows := (s.H + LS_CELL - 1) div LS_CELL;
  if (s.n < 9) or (s.cols < 2) or (s.rows < 2) then Exit;
  SetLength(s.cx, s.n); SetLength(s.cy, s.n); SetLength(s.fixedC, s.n);
  SetLength(s.owner, s.cols * s.rows);
  SetLength(s.area, s.n); SetLength(s.sumx, s.n); SetLength(s.sumy, s.n);
  SetLength(polys, s.n);
  minD := Round(Sqrt(Double(s.H) * s.H / s.n) * 0.75);
  haveBest := False; bestViol := 1.0E30; bestAttempt := 0; bestRelax := 0;

  for attempt := 0 to P.MaxAttempts - 1 do
  begin
    g.s := P.Seed + QWord(attempt) * QWord($D1B54A32D192ED03);
    PlaceCenters(s, P, g, minD);
    for relax := 0 to P.MaxRelax do
    begin
      AssignCells(s);
      Evaluate(s, P, polys, R, structural, viol);
      if (structural = 0) and (viol <= 0) then
      begin
        StoreResult(s, polys, R, attempt + 1, relax, True);
        Exit(True);
      end;
      if (structural = 0) and ((not haveBest) or (viol < bestViol)) then
      begin
        haveBest := True; bestViol := viol; bestAttempt := attempt + 1; bestRelax := relax;
        bestS := s;
        SetLength(bestS.cx, s.n); SetLength(bestS.cy, s.n); SetLength(bestS.owner, Length(s.owner));
        Move(s.cx[0], bestS.cx[0], s.n * SizeOf(Double));
        Move(s.cy[0], bestS.cy[0], s.n * SizeOf(Double));
        Move(s.owner[0], bestS.owner[0], Length(s.owner) * SizeOf(SmallInt));
        SetLength(bestPolys, s.n);
        for i := 0 to s.n - 1 do bestPolys[i] := polys[i];
      end;
      if relax < P.MaxRelax then RelaxCenters(s, minD, 0.5);
    end;
  end;
  R.attempts := P.MaxAttempts;
  if haveBest then
  begin
    StoreResult(bestS, bestPolys, R, bestAttempt, bestRelax, False);
    Result := True;
  end;
end;

end.
