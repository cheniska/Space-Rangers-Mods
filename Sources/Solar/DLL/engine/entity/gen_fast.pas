unit gen_fast;
{ ============================================================================
  gen_fast -- OPTIONAL fast/robust replacement for the sector-layout half
  of GenerateConstellationsAndStars (see gen_layout_sim.pas for the algorithm
  and why it is ~100x faster). Enabled by Lang `Constellations.GalaxyFastGen`=1
  (default off -> the classic provider gen_classic runs untouched).

  FastGenerate does, for one arm/cluster (map origin 0,0):
    1. creates the constellations (as the classic code does),
    2. LSGenerate -> centres + simplified CCW outlines + adjacency (pure Pascal),
    3. materialises them into engine objects: MapCenter, fan triangles
       (TPolygon2D.CreateTriangle(P_i,P_i+1,centre) chained via Next/Previous --
       byte-for-byte what SimplifyConstellationOutline builds), SetOutlinePolygon
       (the engine itself rebuilds OutlineSegments + bounds), AddNeighbor in the
       vanilla (I asc, J>I) order,
    4. optionally cross-checks the result with the engine's own predicates
       (Lang `Constellations.GalaxyFastVerify`, default 0),
    5. places the stars (the classic star phase, copied; map is NEVER grown),
  and returns False (-> the caller runs the classic generator) if anything
  fails. The map size is never changed.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

{ Lang switch (read each call; cheap) }
function FastGenEnabled: Boolean;

{ playerRace = DL of the original call, generic<>0 -> no story sector.
  False = nothing usable was produced; run the classic generator. }
function FastGenerate(gal: Pointer; playerRace: Byte; generic: LongInt): Boolean;

implementation

uses
  Windows, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, gen_common, gen_progress, gen_layout_sim;

const
  STAR_TRIES_FAST = 50;
  LAYOUT_ROUNDS   = 4;

procedure Log(tag: PAnsiChar; a, b: LongInt);
var sa, sb: ShortString;
begin
  Str(a, sa); Str(b, sb);
  GeLog('gen_fast ' + AnsiString(tag) + ' ' + AnsiString(sa) + ' ' + AnsiString(sb));
end;

function FastGenEnabled: Boolean;
begin
  Result := LangGetInt('Constellations.GalaxyFastGen', 0) <> 0;
end;

{ ---- engine calls that only the fast provider needs (everything else comes from gen_common) ---------- }
procedure FSetOutline(c, poly: Pointer); inline;
begin TFnV2(Pointer(F_SetOutline))(c, poly); end;
procedure FAddNeighbor(c, o: Pointer); inline;
begin TFnV2(Pointer(F_AddNeighbor))(c, o); end;

{ TPolygon2D.CreateTriangle(A,B,C): EAX=class, DL=1, ECX=@A, stack @B then @C }
function FCreateTri(cls, a, b, c: Pointer): Pointer; cdecl; assembler;
asm
  push ebx
  mov  eax, cls
  mov  dl, 1
  mov  ecx, a
  push b
  push c
  mov  ebx, dword ptr [F_CreateTriangle]
  call ebx
  pop  ebx
end;

function Qpc: Int64;
var v: Int64;
begin QueryPerformanceCounter(v); Result := v; end;

function QpcUs(t0, t1: Int64): LongInt;
var f: Int64;
begin
  QueryPerformanceFrequency(f);
  if f <= 0 then Exit(0);
  Result := LongInt((t1 - t0) * 1000000 div f);
end;

{ ---------------------------------------------------------------------------
  materialise one layout into the engine's constellation objects
  --------------------------------------------------------------------------- }
function Materialize(cons: Pointer; const R: TLSResult; n: LongInt): Boolean;
var i, j, k, m: LongInt; con, head, prev, tri, cls: Pointer;
    a, b, c: array[0..1] of Single;
begin
  Result := False;
  cls := PPointer(P_META_POLY)^;
  for i := 0 to n - 1 do
  begin
    con := LGet(cons, i);
    ClearListsC(con);
    ConXP(con)^ := R.cx[i];
    ConYP(con)^ := R.cy[i];
  end;
  for i := 0 to n - 1 do
  begin
    con := LGet(cons, i);
    m := R.poly[i].n;
    if m < 3 then Exit;
    head := nil; prev := nil;
    c[0] := R.cx[i]; c[1] := R.cy[i];
    try
      for j := 0 to m - 1 do
      begin
        k := (j + 1) mod m;
        a[0] := R.poly[i].v[j].x; a[1] := R.poly[i].v[j].y;
        b[0] := R.poly[i].v[k].x; b[1] := R.poly[i].v[k].y;
        tri := FCreateTri(cls, @a[0], @b[0], @c[0]);
        if tri = nil then Exit;
        if head = nil then head := tri
        else
        begin
          PPointer(PtrUInt(prev) + 4)^ := tri;     { Next }
          PPointer(PtrUInt(tri) + 8)^ := prev;     { Previous }
        end;
        prev := tri;
      end;
      FSetOutline(con, head);      { frees the placeholder, rebuilds OutlineSegments + bounds }
    finally
      { The engine can raise rebuilding edges after it has taken ownership. }
      if (head <> nil) and (ConPoly(con) <> head) then ObjFreeC(head);
    end;
  end;
  { vanilla adjacency order: I ascending, J > I; AddNeighbor(I,J) then (J,I) }
  for i := 0 to n - 1 do
    for j := i + 1 to n - 1 do
      if LSAdj(R, i, j) then
      begin
        FAddNeighbor(LGet(cons, i), LGet(cons, j));
        FAddNeighbor(LGet(cons, j), LGet(cons, i));
      end;
  Result := True;
end;

{ the engine's TPolygon2D.GetArea (aVector.pas) for the fan triangles
  (P_i, P_i+1, centre): NOT the exact area -- when the angle at the first
  vertex is obtuse (Square < 0) it substitutes 0.01 and over-estimates by
  2..9%. The vanilla band check and the star-density targets use this value. }
function EngineFanArea(const p: TLSPoly; cx, cy: Double): Double;
var i, k: LongInt; a, b, c, sq, h2: Double;
begin
  Result := 0;
  for i := 0 to p.n - 1 do
  begin
    k := (i + 1) mod p.n;
    a := Sqrt(Sqr(p.v[k].x - p.v[i].x) + Sqr(p.v[k].y - p.v[i].y));
    b := Sqrt(Sqr(cx - p.v[i].x) + Sqr(cy - p.v[i].y));
    c := Sqrt(Sqr(cx - p.v[k].x) + Sqr(cy - p.v[k].y));
    if a = 0 then a := 1;
    sq := a * a + b * b - c * c;
    if sq < 0 then sq := 0.01;
    h2 := b * b - sq * sq / (4 * a * a);
    if h2 < 0 then h2 := 0.01;
    Result := Result + 0.5 * Sqrt(h2) * a;
  end;
end;

{ cross-check of the materialised result with the engine's own predicates.
  full=False: area of every chain + degenerate test + overlap of ADJACENT pairs. }
function VerifyEngine(cons: Pointer; const R: TLSResult; n: LongInt; full: Boolean;
                      out mism, bad: LongInt): Boolean;
var i, j: LongInt; ea, na: Double; con, pi_: Pointer;
begin
  mism := 0; bad := 0;
  for i := 0 to n - 1 do
  begin
    con := LGet(cons, i); pi_ := ConPoly(con);
    ea := RecalcRectC(con);
    na := EngineFanArea(R.poly[i], R.cx[i], R.cy[i]);
    if Abs(ea - na) > 0.01 * na + 0.5 then
    begin
      Inc(mism);
      if mism <= 4 then
      begin
        Log('FAST_MISM_IDX', i, R.poly[i].n);
        Log('FAST_MISM_AREA', Trunc(ea * 100), Trunc(na * 100));
      end;
    end;
    if IsDegenerateC(pi_) then Inc(bad);
  end;
  if bad = 0 then
    for i := 0 to n - 1 do
      for j := i + 1 to n - 1 do
        if full or LSAdj(R, i, j) then
          if CheckOverlapC(ConPoly(LGet(cons, i)), ConPoly(LGet(cons, j))) then Inc(bad);
  Result := (mism = 0) and (bad = 0);
end;

{ ---------------------------------------------------------------------------
  star phase: the classic port's loop #2, copied (map never grown, no engine
  dynamic array). True = stars placed and the engine's validation accepted.
  --------------------------------------------------------------------------- }
function PlaceStars(gal: Pointer; playerRace: Byte; generic, storyIdx, lastNeutralIdx: LongInt;
                    out tries: LongInt): Boolean;
var
  cons, stars: Pointer;
  regen, failFlag, nStars, ncon, i, k, g, tb, rb, rr, rrBase, tailBase, rebalance: LongInt;
  cbase, sbase: PPointer;
  tgt: array of Extended;
  vis: array of Byte;
  sumA, dfc, best, ratio, area, bcoll: Extended;
  nEff, targetSec, cnt, q, avgStep, fuel, threshold, threshold2, minD, d: LongInt;
  rectX1, rectY1, sizeCx, sizeCy, attempts, inner, rx, ry, conn, cnt2, i1, i2, mapX, mapY: LongInt;
  useAlloc, capped, bad: Boolean;
  con, star, st, sk, sa, sb, c: Pointer;
  m4: Single; ax, ay, dx, dy: Single; sx, sy: Extended; vi, vk: Byte;
begin
  cons := GalCons(gal); stars := GalStars(gal);
  mapX := MAPXVal; mapY := MAPYVal;
  regen := 0; Result := False; failFlag := 1;
  repeat
    GP.Phase := 2; GP.Try_ := regen + 1; GP.Idx := 0;
    failFlag := 0;
    cbase := PPointer(LBase(cons)); ncon := LCount(cons);
    for i := 0 to ncon - 1 do ClearStarsC(cbase[i]);
    sbase := PPointer(LBase(stars)); nStars := LCount(stars);
    for i := 0 to nStars - 1 do
    begin
      st := sbase[i]; StarXP(st)^ := 0.0; StarYP(st)^ := 0.0;
    end;

    SetLength(tgt, ncon);
    sumA := 0.0;
    for k := 0 to ncon - 1 do
      if k <> storyIdx then
      begin
        area := RecalcRectC(cbase[k]);
        if area < 1.0 then area := 1.0;
        tgt[k] := area; sumA := sumA + area;
      end
      else tgt[k] := 0.0;
    if (generic = 0) and (nStars > 71) then nEff := nStars - 2 else nEff := nStars;
    for k := 0 to ncon - 1 do tgt[k] := tgt[k] / sumA * nEff;

    GP.Tot := nStars;
    for i := 0 to nStars - 1 do
    begin
      GP.Idx := i;
      star := sbase[i];
      useAlloc := (generic <> 0) or ((i >= 73) and (i <> nStars - 1));

      if useAlloc then
      begin
        targetSec := 0; best := -1.0E30;
        for k := 0 to ncon - 1 do
          if k <> storyIdx then
          begin
            dfc := tgt[k] - LCount(ConStars(cbase[k]));
            if dfc > best then begin best := dfc; targetSec := k; end;
          end;
      end
      else if (i = 70) or (i = 71) then targetSec := storyIdx
      else if i = nStars - 1 then targetSec := 6
      else if i = 42 then
      begin
        g := nStars - 1;
        if ncon >= 20 then tb := 19 else tb := ncon - 1;
        if ncon >= 20 then rb := 18 else rb := ncon - 2;
        if g > 68 then
        begin
          rr := g mod tb;
          if rr < storyIdx then targetSec := rr else targetSec := rr + 1;
        end
        else
        begin
          rr := g mod rb;
          if rr < lastNeutralIdx then targetSec := rr else targetSec := rr + 2;
        end;
      end
      else
      begin
        rebalance := 0;
        if ncon >= 20 then rrBase := 18 else rrBase := ncon - 2;
        if ncon >= 20 then tailBase := 19 else tailBase := ncon - 1;
        if i < 65 then
        begin
          rr := i mod rrBase;
          if rr < lastNeutralIdx then targetSec := rr else targetSec := rr + 2;
        end
        else
        begin
          targetSec := lastNeutralIdx;
          if i > 68 then
          begin
            rr := i mod tailBase;
            if rr < storyIdx then targetSec := rr else targetSec := rr + 1;
          end;
        end;
        if (i > nStars / 1.46) and (RandExtC < 0.6) then rebalance := 1;
        if rebalance <> 0 then
        begin
          best := 0.0;
          for k := 0 to ncon - 1 do
            if (k <> storyIdx) and ((i < 65) or (k >= 8)) and (not ((k > storyIdx) and (i < 8))) then
            begin
              c := cbase[k];
              area := RecalcRectC(c);
              cnt := LCount(ConStars(c));
              if cnt <> 0 then ratio := area / cnt else ratio := area * 2.0;
              if ratio > best then begin targetSec := k; best := ratio; end;
            end;
        end;
      end;

      con := cbase[targetSec];
      InitStarsC(con, star);
      rectX1 := ConRectX1(con); rectY1 := ConRectY1(con);
      sizeCx := ConSizeCx(con); sizeCy := ConSizeCy(con);

      area := RecalcRectC(con);
      q := nStars div ncon;
      if useAlloc then
      begin
        if tgt[targetSec] < 1.0 then dfc := 1.0 else dfc := tgt[targetSec];
        avgStep := RND(Sqrt(area / dfc) * 0.5);
      end
      else
        avgStep := RND(Sqrt(area / q) * 0.5);

      fuel := PLongInt(PPointer(P_FUELTANK)^)^;
      m4 := PSingle(ADR_ITEMSIZEMULT_FLD)^;
      threshold := CalcStarThrC(RND(Extended(fuel) * m4));

      attempts := 0;
      while True do
      begin
        inner := 0; capped := False;
        while True do
        begin
          if sizeCx > 0 then rx := RandIntC(0, sizeCx - 1) else rx := 0;
          if sizeCy > 0 then ry := RandIntC(0, sizeCy - 1) else ry := 0;
          Inc(inner);
          if inner > 300 then begin capped := True; Break; end;
          StarXP(star)^ := rectX1 + rx;
          StarYP(star)^ := rectY1 + ry;
          sx := StarXP(star)^ + 0.5; sy := StarYP(star)^ + 0.5;
          if (sx < 8) or (sx > mapX - 8) or (sy < 5) or (sy > mapY - 8) then Continue;
          if PtInSectorC(con, StarXP(star)) then Break;
        end;
        if capped then
        begin
          StarXP(star)^ := ConXP(con)^; StarYP(star)^ := ConYP(con)^;
          Break;
        end;
        Inc(attempts);
        if attempts > 100 then Break;
        if PtNearBndC(con, StarXP(star)) then Continue;
        minD := $7FFFFFFF;
        for k := 0 to i - 1 do
        begin
          sk := sbase[k];
          d := IDist(StarXP(star)^, StarYP(star)^, StarXP(sk)^, StarYP(sk)^);
          if minD > d then minD := d;
          if minD < 4 then Break;
        end;
        if minD < 4 then Continue;
        if (minD > threshold) and (playerRace = targetSec) and (GalNSec(gal) < i) then Continue;
        bad := (minD < avgStep) and (attempts < 20);
        if not bad then Break;
      end;
    end;

    { global spacing + connectivity validation }
    GP.Phase := 3;
    failFlag := 0;
    SetLength(vis, nStars + 1);
    for k := 0 to nStars do vis[k] := 0;
    conn := 0;
    vis[playerRace] := 1;
    fuel := PLongInt(PPointer(P_FUELTANK)^)^;
    m4 := PSingle(ADR_ITEMSIZEMULT_FLD)^;
    threshold2 := CalcStarThrC(RND(Extended(fuel) * m4));
    cnt2 := LCount(stars);
    for i1 := 0 to cnt2 - 1 do
    begin
      sa := sbase[i1];
      ax := StarXP(sa)^; ay := StarYP(sa)^;
      i2 := 0;
      while i2 < cnt2 do
      begin
        sb := sbase[i2];
        if i1 <> i2 then
        begin
          dx := ax - StarXP(sb)^; if dx < 0 then dx := -dx;
          dy := ay - StarYP(sb)^; if dy < 0 then dy := -dy;
          if (dx < 7.0) and (dy < 2.0) then begin failFlag := 1; Break; end;
        end;
        d := IDist(ax, ay, StarXP(sb)^, StarYP(sb)^);
        if d <= threshold2 then
        begin
          vi := vis[i1]; vk := vis[i2];
          if ((vi <> 0) and (vk = 0)) or ((vi = 0) and (vk <> 0)) then
          begin
            vis[i1] := 1; vis[i2] := 1;
            Inc(conn);
            if conn > 2 then i2 := cnt2;
          end;
        end;
        Inc(i2);
      end;
      if failFlag <> 0 then Break;
    end;
    if conn < 3 then failFlag := 1;
    if (failFlag = 0) and (not ValidateAllC(gal)) then failFlag := 1;
    Inc(regen);
  until (regen > STAR_TRIES_FAST) or (failFlag = 0);
  tries := regen;
  Result := failFlag = 0;
end;

{ ---------------------------------------------------------------------------
  entry
  --------------------------------------------------------------------------- }
function FastGenerate(gal: Pointer; playerRace: Byte; generic: LongInt): Boolean;
var
  cons, newCon: Pointer; nSec, storyIdx, lastNeutralIdx, trip, round_, i, starTries, mism, bad: LongInt;
  P: TLSParams; R: TLSResult; ok: Boolean;
  t0, t1, t2, t3, t4: Int64;
  verify, bandLo, bandHi, spread, usF: LongInt;
  seed: LongInt;
  tl: Int64;
  idGal: Pointer; idBefore: LongInt;
begin
  Result := False;
  t0 := Qpc;
  cons := GalCons(gal);
  seed := GalGenSeed(gal);
  if (GP.Arm > 1) then seed := seed + (GP.Arm - 1) * LongInt($1B873593);
  PLongInt(PPointer(P_RANDINT_SEED)^)^ := seed;

  { TConstellation.Create does Id := Galaxy_.NextConstellationId++ (gal+4):
    constellations created here and then abandoned (fallback to the classic
    generator, which creates its own) would shift every later id and break
    TGalaxy.IdToConstellation ("Galaxy create exception, label = 5"). }
  idGal := PPointer(P_Galaxy)^;
  if idGal <> nil then idBefore := PLongInt(PtrUInt(idGal) + 4)^ else idBefore := 0;

  VListClearC(cons);
  trip := GalNSec(gal);
  while trip > 0 do
  begin
    newCon := TConsCreateC;
    try
      TListAddC(cons, newCon);
    except
      ObjFreeC(newCon);
      raise;
    end;
    Dec(trip);
  end;
  nSec := LCount(cons);
  if nSec < 10 then
  begin
    if idGal <> nil then PLongInt(PtrUInt(idGal) + 4)^ := idBefore;
    Exit;
  end;
  if generic <> 0 then
  begin
    storyIdx := -1; lastNeutralIdx := nSec - 1;
  end
  else
  begin
    if nSec >= 20 then storyIdx := 19 else storyIdx := nSec - 1;
    lastNeutralIdx := storyIdx - 1;
  end;

  verify := LangGetInt('Constellations.GalaxyFastVerify', 0);
  bandLo := LangGetInt('Constellations.GalaxyFastBandLo', 50);
  bandHi := LangGetInt('Constellations.GalaxyFastBandHi', 160);
  spread := LangGetInt('Constellations.GalaxyFastSpread', 6);
  if bandLo < 10 then bandLo := 10;
  if bandHi < 110 then bandHi := 110;
  if spread < 1 then spread := 1;
  if spread > 32 then spread := 32;

  P.MapX := MAPXVal; P.MapY := MAPYVal; P.NSec := nSec;
  P.StoryIdx := storyIdx; P.PlayerRace := playerRace;
  P.AreaLo := bandLo / 100.0; P.AreaHi := bandHi / 100.0; P.StoryLo := 0.25;
  P.Candidates := spread; P.MaxAttempts := 300; P.MaxRelax := 25;
  Log('FAST_MAP', P.MapX, P.MapY);

  for round_ := 0 to LAYOUT_ROUNDS - 1 do
  begin
    GP.Phase := 1; GP.Try_ := round_ + 1; GP.Pass := round_ + 1;
    GP.SecIdx := 0; GP.SecTot := nSec;
    P.Seed := QWord(Cardinal(seed)) * QWord($9E3779B1) + QWord(round_) * QWord(1000003) + 12345;
    t1 := Qpc;
    R := Default(TLSResult);
    ok := LSGenerate(P, R);
    t2 := Qpc;
    if ok then GP.SecIdx := nSec;                { the layout is built in one go }
    Log('FAST_SECTOR_US', QpcUs(t1, t2), R.attempts);
    Log('FAST_RELAX', R.relaxIters, Ord(R.clean));
    Log('FAST_FAILS', R.nBad, R.nShape);
    Log('FAST_FAILS2', R.nCross, R.nBand);
    if not ok then begin Log('FAST_LAYOUT_FAIL', round_, 0); Continue; end;

    if not Materialize(cons, R, nSec) then begin Log('FAST_MATERIALIZE_FAIL', round_, 0); Continue; end;
    t3 := Qpc;
    Log('FAST_MATERIALIZE_US', QpcUs(t2, t3), 0);

    if verify <> 0 then
    begin
      ok := VerifyEngine(cons, R, nSec, verify > 1, mism, bad);
      Log('FAST_VERIFY', mism, bad);
      Log('FAST_VERIFY_US', QpcUs(t3, Qpc), 0);
      if not ok then Continue;
    end;

    if PlaceStars(gal, playerRace, generic, storyIdx, lastNeutralIdx, starTries) then
    begin
      t4 := Qpc;
      Log('FAST_STAR_US', QpcUs(t3, t4), starTries);
      Log('FAST_TOTAL_US', QpcUs(t0, t4), round_ + 1);
      Log('FAST_AREA', Trunc(R.minArea), Trunc(R.maxArea));
      GP.Phase := 0;
      Result := True;
      Exit;
    end;
    Log('FAST_STARS_FAIL', round_, starTries);
  end;
  Log('FAST_GIVEUP', LAYOUT_ROUNDS, 0);
  if idGal <> nil then PLongInt(PtrUInt(idGal) + 4)^ := idBefore;
end;

end.
