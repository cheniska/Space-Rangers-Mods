unit gen_classic;
{ ============================================================================
  gen_classic -- the CLASSIC galaxy generator: a faithful Pascal port of
  TGalaxy_GenerateConstellationsAndStars (Rangers.exe) with 80-bit Extended arithmetic and the
  engine's own RNG call order (changing the order would desync seeded galaxies).
  Transcribed 1:1 from the legacy SolLegacy.lpr. What changed: it no longer knows about the fast
  generator, arms or sizes (the provider choice lives in generator.pas, the arm loop in
  galaxy_arms.pas); it is just ONE provider that generates ONE arm. Progress goes to gen_progress.
  baseX/baseY/generic: pass-through parameters (callers always use 0,0 + generic<>0 for extra arms).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

procedure ClassicGenerate(gal: Pointer; playerRace: Byte; baseX, baseY, generic: LongInt);

implementation

uses Windows, SysUtils, sol_engine, gg_syms, gg_types, gg_calls, gen_common, gen_progress, galaxy_geometry;

const
  { mod-tuning constants of the classic generator (from the legacy kr_addrs.pas; not addresses) }
  SECTOR_TRIES      = 250;   { re-generation loop #1: sector placement }
  STAR_TRIES        = 50;    { re-generation loop #2: star coordinates }
  FALLBACK_TRIES    = 10;    { retry at the same size while map growth is disabled }
  MAX_RESEED_ROUNDS = 3;    { stop cleanly instead of looping forever on an impossible size }
  {$IFDEF GEN_ALLOW_MAP_GROWTH}
  FALLBACK_GROW_PCT = 10;   { optional map enlargement per fallback pass, percent }
  {$ENDIF}

{ ============================================================================
  THE PORT.  EAX=Galaxy, DL=playerRace in the original register-convention
  call; exposed here as cdecl, matching galaxy_gen.cpp's extern "C" signature
  exactly, so galaxy_gen.dll's dispatcher can call it via GetProcAddress
  through a matching cdecl function-pointer type.

  baseX/baseY/generic: unchanged pass-through parameters for multi-cluster
  callers (galaxy_gen.dll's growgalaxy.cpp/feature.cpp own that orchestration,
  out of this port's scope; with baseX=baseY=0, generic=0 -- the single-galaxy
  path -- this is the whole of what was asked to be ported).
  ============================================================================ }
procedure ClassicGenerate(gal: Pointer; playerRace: Byte; baseX, baseY, generic: LongInt);
var
  cons, stars: Pointer;
  cell_size: LongInt;
  min_area, max_area: Single;
  area_lo, area_hi: Extended;
  polytree: Pointer;
  resPair, aPair: array[0..1] of Single;
  index8, gameRaces: array[0..7] of Byte;
  race2pos: LongInt;
  con: Pointer;
  i, k, t, trip, regen, failFlag: LongInt;
  nSec: LongInt;
  outerTry, genOK, loop1fail: LongInt;
  storyIdx, lastNeutralIdx: LongInt;

  t_start, sec_ms, star_ms, _tphase, _tstar: DWORD;
  outer_used, l1_iters, l2_iters: LongInt;
  fr_area, fr_degen, fr_overlap, fr_edges: LongInt;
  last_min_area, last_max_area, last_bad_area: LongInt;

  fx: Single;
  a, b2, tmp: LongInt;
  dirx, diry: LongInt;
  src, src2: Pointer;

  attempt, collide, minD, mx, my: LongInt;
  bcoll: Extended;
  ck: Pointer;
  d: LongInt;

  totalEdges, degenEdges, failReason, ec, e: LongInt;
  cpoly, lines, candidatePolygon: Pointer;
  sg: PSingle;
  area: Extended;

  sbase, cbase: PPointer;
  nStars, ncon: LongInt;
  st, star, sk, c, sa, sb: Pointer;
  targetSec, g, tb, rb, rr, rrBase, tailBase, rebalance: LongInt;
  best, ratio: Extended;
  cnt: LongInt;
  rectX1, rectY1, sizeCx, sizeCy: LongInt;
  q, avgStep, fuel, threshold, threshold2: LongInt;
  m4: Single;
  attempts, inner, capped, rx, ry: LongInt;
  sx, sy: Extended;
  bad: Boolean;
  vis: array of Byte;
  i1, i2, conn, cnt2: LongInt;
  ax, ay, dx, dy: Single;
  vi, vk: Byte;
  tgt: array of Extended;
  sumA, dfc: Extended;
  nEff, cntMin, cntMax: LongInt;
  denMin, denMax: Extended;
  useAlloc: Boolean;
  origMapX, origMapY, seedRound: LongInt;
  sectorTriesUsed, starTriesUsed, starFailReason: LongInt;
  starPairA, starPairB, fr_starPair, fr_starConnect, fr_starValidate: LongInt;
  passSectorMs, passStarMs: DWORD;
begin
  cons  := GalCons(gal);
  stars := GalStars(gal);

  area_lo := 0.52; area_hi := 1.5;
  race2pos := 0;
  genOK := 0; loop1fail := 0;
  outer_used := 0; l1_iters := 0; l2_iters := 0;
  fr_area := 0; fr_degen := 0; fr_overlap := 0; fr_edges := 0;
  last_min_area := 0; last_max_area := 0; last_bad_area := 0;

  t_start := GetTickCount;
  sec_ms := 0; star_ms := 0;

  { seed Galaxy_RandInt from Galaxy.GenSeed, then Constellations.Clear() }
  PLongInt(PPointer(P_RANDINT_SEED)^)^ := GalGenSeed(gal);
  VListClearC(cons);

  { create GAL_NSEC empty constellations (vanilla 20, or more for a mod) }
  i := 1; trip := GalNSec(gal);
  while trip > 0 do
  begin
    con := TConsCreateC;
    try
      TListAddC(cons, con);
    except
      ObjFreeC(con);
      raise;
    end;
    Dec(trip); Inc(i);
  end;

  { keep the STORY sector at its vanilla ABSOLUTE index 19; a generic cluster
    (no story sector) uses the last constellation as "last neutral". }
  if generic <> 0 then
  begin
    storyIdx       := -1;
    lastNeutralIdx := LCount(cons) - 1;
  end
  else
  begin
    if LCount(cons) >= 20 then storyIdx := 19 else storyIdx := LCount(cons) - 1;
    lastNeutralIdx := storyIdx - 1;
  end;
  nSec := LCount(cons);

  { large-galaxy area-band widening (nSec > vanilla 20) -- see galaxy_gen.cpp's
    long comment on why the map itself must NOT be resized here. }
  if nSec > 20 then
  begin
    { widening saturates at x1.45 (= the 29-sector value): at vanilla density
      a bigger nSec needs no extra slack, and an unbounded factor (82 sectors
      -> 0.13..6.2) would make sectors wildly uneven. }
    if nSec > 29 then rb := 29 else rb := nSec;
    area_lo := 0.52 / (rb / 20.0);
    area_hi := 1.5 * (rb / 20.0);
  end;
  LogPair('MAP', MAPXVal, MAPYVal);
  LogPair('AREAF', Trunc(area_lo * 1000), Trunc(area_hi * 1000));

  { Full attempts stay at the requested map size. The former proportional
    growth is retained below behind GEN_ALLOW_MAP_GROWTH for a later fix of
    the map viewport and arm offsets. Failed attempts are logged in detail. }
  origMapX := MAPXVal; origMapY := MAPYVal; seedRound := 0;
  repeat
  outerTry := 0; genOK := 0; loop1fail := 0;
  while (outerTry < FALLBACK_TRIES) and (genOK = 0) do
  begin
    outer_used := outerTry + 1;
    GP.Pass := outer_used;
    starFailReason := 0; starPairA := -1; starPairB := -1;
    fr_starPair := 0; fr_starConnect := 0; fr_starValidate := 0;
    _tphase := GetTickCount;

    cell_size := RND(Sqrt((MAPYVal * MAPYVal) / Extended(nSec)) * 0.75);
    min_area  := (MAPXVal * area_lo * MAPYVal) / nSec;
    max_area  := (MAPXVal * area_hi * MAPYVal) / nSec;

    { ====================================================================
      RE-GENERATION LOOP #1: sector placement, up to SECTOR_TRIES tries
      ==================================================================== }
    regen := 0;
    repeat
      GP.Phase := 1; GP.Try_ := regen + 1;
      GP.SecIdx := 0; GP.SecTot := LCount(cons);
      polytree := CreateBoxPolygonTree(baseX, baseY, MAPXVal, MAPYVal);
      try
        { frame seed vertices along the box border (geometry, no RNG) }
        fx := 5.0;
        while MAPXVal > fx do
        begin
          aPair[0]   := baseX + fx; aPair[1]   := baseY;
          resPair[0] := baseX + fx; resPair[1] := baseY + MAPYVal;
          AddVertexC(polytree, @aPair[0], @resPair[0]);
          fx := fx + 5.0;
        end;
        fx := 5.0;
        while MAPYVal > fx do
        begin
          aPair[0]   := baseX;         aPair[1]   := baseY + fx;
          resPair[0] := baseX + MAPXVal; resPair[1] := baseY + fx;
          AddVertexC(polytree, @aPair[0], @resPair[0]);
          fx := fx + 5.0;
        end;

        { shuffle 8 race indices }
        for i := 0 to 7 do index8[i] := Byte(i);
        t := RandRange0C(3, gal);
        while t > 0 do
        begin
          for i := 0 to 7 do
          begin
            index8[i] := Byte(ShuffleIdxC(index8[i]));
            index8[i] := Byte(ShuffleIdxC(index8[i]));
          end;
          Dec(t);
        end;

        { compact "playable" races (index<5), remember the slot valued 2 }
        k := 0;
        for i := 0 to 7 do
          if index8[i] < 5 then
          begin
            gameRaces[k] := Byte(i); Inc(k);
            if index8[i] = 2 then race2pos := i;
          end;

        { random swaps until >3 swaps AND player race settled at race2pos }
        k := 0;
        repeat
          repeat
            a  := gameRaces[RandRange0C(4, gal)];
            b2 := gameRaces[RandRange0C(4, gal)];
          until a <> b2;
          tmp := index8[a];
          index8[a]  := index8[b2];
          index8[b2] := Byte(tmp);
          Inc(k);
        until (k > 3) and (playerRace = index8[race2pos]);

        { -------- 8 racial sector centres around the perimeter -------- }
        con := LGet(cons, index8[0]); ClearListsC(con);   { top-left }
        ConXP(con)^ := baseX + RandIntC(0, 2) + cell_size * 0.6;
        ConYP(con)^ := baseY + RandIntC(0, 2) + cell_size * 0.6;

        con := LGet(cons, index8[1]); ClearListsC(con);   { top-centre }
        ConXP(con)^ := baseX + RandIntC(0, 2) + (MAPXVal / 2.0 - 1.0);
        ConYP(con)^ := baseY + RandIntC(0, 2) + cell_size * 0.6;

        con := LGet(cons, index8[2]); ClearListsC(con);   { top-right }
        ConXP(con)^ := baseX + RandIntC(0, 2) + (MAPXVal - cell_size * 0.6 - 2.0);
        ConYP(con)^ := baseY + RandIntC(0, 2) + cell_size * 0.6;

        con := LGet(cons, index8[3]); ClearListsC(con);   { right-centre }
        ConXP(con)^ := baseX + RandIntC(0, 2) + (MAPXVal - cell_size * 0.4 - 2.0);
        ConYP(con)^ := baseY + RandIntC(0, 2) + (MAPYVal / 2.0 - 1.0);

        con := LGet(cons, index8[4]); ClearListsC(con);   { bottom-right }
        ConXP(con)^ := baseX + RandIntC(0, 2) + (MAPXVal - cell_size * 0.6 - 2.0);
        ConYP(con)^ := baseY + RandIntC(0, 2) + (MAPYVal - cell_size * 0.6 - 2.0);

        con := LGet(cons, index8[5]); ClearListsC(con);   { bottom-centre }
        ConXP(con)^ := baseX + RandIntC(0, 2) + (MAPXVal / 2.0 - 1.0);
        ConYP(con)^ := baseY + RandIntC(0, 2) + (MAPYVal - cell_size * 0.6 - 2.0);

        con := LGet(cons, index8[6]); ClearListsC(con);   { bottom-left }
        ConXP(con)^ := baseX + RandIntC(0, 2) + cell_size * 0.6;
        ConYP(con)^ := baseY + RandIntC(0, 2) + (MAPYVal - cell_size * 0.6 - 2.0);

        con := LGet(cons, index8[7]); ClearListsC(con);   { left-centre }
        ConXP(con)^ := baseX + RandIntC(0, 2) + cell_size * 0.6;
        ConYP(con)^ := baseY + RandIntC(0, 2) + (MAPYVal / 2.0 - 1.0);

        { -------- story sector: beside the player's racial sector -------- }
        if generic = 0 then
        begin
          i := 0;
          while (i <> 8) and (index8[i] <> playerRace) do Inc(i);
          src := LGet(cons, index8[i]);
          if (MAPXVal * 0.15) > ConXP(src)^ then dirx := 1 else dirx := -1;
          if (MAPYVal * 0.2)  > ConYP(src)^ then diry := 1 else diry := -1;
          if diry = 1 then src2 := LGet(cons, index8[1]) else src2 := LGet(cons, index8[5]);
          con := LGet(cons, storyIdx);
          ConXP(con)^  := ConXP(src2)^;
          ConYP(con)^  := ConYP(src2)^;
          ConXP(con)^  := ConXP(con)^  + 6 * dirx;
          ConYP(con)^  := ConYP(con)^  - 4 * diry;
          ConXP(src2)^ := ConXP(src2)^ - 4 * dirx;
        end;

        { the 8 racial centres (and the story sector, if any) are placed }
        GP.SecIdx := 8;
        if generic = 0 then Inc(GP.SecIdx);

        { -------- neutral sectors: indices 8..Count-1 except the story one -- }
        for i := 8 to LCount(cons) - 1 do
        begin
          if i = storyIdx then Continue;
          con := LGet(cons, i);
          ClearListsC(con);
          ConXP(con)^ := 0.0;
          ConYP(con)^ := 0.0;

          for attempt := 1 to 100 do
          begin
            collide := 0;
            ConXP(con)^ := baseX + RandIntC(0, MAPXVal - 1) + 1;
            ConYP(con)^ := baseY + RandIntC(0, MAPYVal - 1) + 1;

            { reject inside the cell*0.4 border of any box edge }
            bcoll := cell_size * 0.4;
            if (ConXP(con)^ < baseX + bcoll) or (ConXP(con)^ > baseX + MAPXVal - bcoll) or
               (ConYP(con)^ < baseY + bcoll) or (ConYP(con)^ > baseY + MAPYVal - bcoll) then Continue;

            { reject if it lands in the same polygon cell as a prior centre }
            candidatePolygon := FindContainC(polytree, ConXP(con));
            for k := 0 to i do
            begin
              if k = i then
              begin
                if generic <> 0 then Continue;
                ck := LGet(cons, storyIdx);
              end
              else ck := LGet(cons, k);
              if candidatePolygon = FindContainC(polytree, ConXP(ck)) then
              begin collide := 1; Break; end;
            end;
            if collide <> 0 then Continue;

            { nearest prior centre must be >= cell_size and >= 7 }
            mx := MAPXVal; my := MAPYVal;
            if mx <= my then minD := my else minD := mx;
            for k := 0 to i do
            begin
              if k = i then
              begin
                if generic <> 0 then Continue;
                ck := LGet(cons, storyIdx);
              end
              else ck := LGet(cons, k);
              d := IDist(ConXP(con)^, ConYP(con)^, ConXP(ck)^, ConYP(ck)^);
              if d < minD then minD := d;
            end;
            if minD < cell_size then Continue;
            if minD < 7 then Continue;
            Break;                                    { accepted }
          end;
          Inc(GP.SecIdx);                             { this sector is placed }
        end;
        GP.SecIdx := GP.SecTot;

        { assign stars, free polytree, chain edges, build boundaries }
        AssignStarsC(gal, polytree);
      finally
        ObjFreeC(polytree);
      end;

      failFlag := 0;
      for i := 0 to LCount(cons) - 1 do ChainEdgesC(LGet(cons, i));
      BuildDistListC(gal);
      for i := 0 to LCount(cons) - 1 do BuildBoundaryC(gal, i);

      { validate sector geometry }
      totalEdges := 0; degenEdges := 0; failReason := 0;
      for i := 0 to LCount(cons) - 1 do
      begin
        con   := LGet(cons, i);
        cpoly := ConPoly(con);

        area := CalcAreaC(cpoly);
        if (area < min_area) or (area > max_area) then
        begin failFlag := 1; failReason := 1; last_bad_area := Trunc(area); Break; end;
        if IsDegenerateC(cpoly) then begin failFlag := 1; failReason := 2; Break; end;

        lines := ConLines(con);
        ec := LCount(lines);
        Inc(totalEdges, ec);
        for e := 0 to ec - 1 do
        begin
          sg := PSingle(LGet(lines, e));
          if (sg[1] = sg[3]) or (sg[0] = sg[2]) then Inc(degenEdges);
        end;
        for k := i + 1 to LCount(cons) - 1 do
        begin
          ck := LGet(cons, k);
          if CheckOverlapC(cpoly, ConPoly(ck)) then
          begin failFlag := 1; failReason := 3; Break; end;
        end;
        if failFlag <> 0 then Break;
      end;
      if 7 * degenEdges > totalEdges then
      begin failFlag := 1; if failReason = 0 then failReason := 4; end;

      { tally which check rejected this attempt (log summary) }
      if failReason = 1 then Inc(fr_area)
      else if failReason = 2 then Inc(fr_degen)
      else if failReason = 3 then Inc(fr_overlap)
      else if failReason = 4 then Inc(fr_edges);
      last_min_area := Trunc(min_area);
      last_max_area := Trunc(max_area);

      Inc(regen);
    until (regen > SECTOR_TRIES) or (failFlag = 0);
    loop1fail := failFlag;
    sectorTriesUsed := regen;
    passSectorMs := GetTickCount - _tphase;
    Inc(sec_ms, passSectorMs);
    Inc(l1_iters, regen);

    { ====================================================================
      RE-GENERATION LOOP #2: star coordinates, up to STAR_TRIES tries.
      MUST run UNCONDITIONALLY (see galaxy_gen.cpp's long comment: skipping
      it on a loop-1 failure leaves Star.Constellation NULL and crashes
      TStar_InitProperties during planet creation).
      ==================================================================== }
    _tstar := GetTickCount;
    regen := 0;
    repeat
      GP.Phase := 2; GP.Try_ := regen + 1; GP.Idx := 0;
      failFlag := 0;
      starFailReason := 0; starPairA := -1; starPairB := -1;

      cbase := PPointer(LBase(cons)); ncon := LCount(cons);
      for i := 0 to ncon - 1 do ClearStarsC(cbase[i]);
      sbase := PPointer(LBase(stars)); nStars := LCount(stars);
      for i := 0 to nStars - 1 do
      begin
        st := sbase[i];
        StarXP(st)^ := 0.0;
        StarYP(st)^ := 0.0;
      end;

      { -------- area-proportional star budget per sector --------
        Used for every star of a generic arm and for the extra stars (index
        >= 73) of the home arm: each sector's target = its share of the
        polygon area (story sector excluded), so density is even instead of
        the vanilla "mod 18/19 round-robin + 60% rebalance" which starves the
        mod's extra sectors 20+ (about half the density of sectors 0..18). }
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

      { -------- place every star -------- }
      GP.Tot := nStars;
      for i := 0 to nStars - 1 do
      begin
        GP.Idx := i;
        star := sbase[i];
        useAlloc := (generic <> 0) or ((i >= 73) and (i <> nStars - 1));

        if useAlloc then
        begin
          { sector with the largest deficit (target - already placed) }
          targetSec := 0; best := -1.0E30;
          for k := 0 to ncon - 1 do
            if k <> storyIdx then
            begin
              dfc := tgt[k] - LCount(ConStars(cbase[k]));
              if dfc > best then begin best := dfc; targetSec := k; end;
            end;
        end
        else if (i = 70) or (i = 71) then
          targetSec := storyIdx                       { story sector }
        else if i = nStars - 1 then
          targetSec := 6                               { Гралгар/Terron -> Кайо }
        else if i = 42 then
        begin
          { Шомма swapped out to Гралгар's natural tail sector }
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
          { COUNT-INDEPENDENT distribution: modulo bases pinned to vanilla
            18/19 whenever the galaxy is >= vanilla size, so named stars
            never move when the sector count changes. }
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
            targetSec := lastNeutralIdx;               { stars 65-68 }
            if i > 68 then
            begin
              rr := i mod tailBase;
              if rr < storyIdx then targetSec := rr else targetSec := rr + 1;
            end;
          end;
          { first ~nStars/1.46 stars, 60% chance: spread to the sector with
            the largest area-per-star ratio }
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
        rectX1 := ConRectX1(con);
        rectY1 := ConRectY1(con);
        sizeCx := ConSizeCx(con);
        sizeCy := ConSizeCy(con);

        { avgStep = round( sqrt( area / (nStars div nSec) ) * 0.5 ) }
        area := RecalcRectC(con);
        q := nStars div ncon;
        if useAlloc then
        begin
          { spacing from the sector's own star budget: constant global density }
          if tgt[targetSec] < 1.0 then dfc := 1.0 else dfc := tgt[targetSec];
          avgStep := RND(Sqrt(area / dfc) * 0.5);
        end
        else
          avgStep := RND(Sqrt(area / q) * 0.5);

        { threshold = CalcStarDistThreshold( round(FuelTankAvg * mult4) ) }
        fuel := PLongInt(PPointer(P_FUELTANK)^)^;
        m4   := PSingle(ADR_ITEMSIZEMULT_FLD)^;
        threshold := CalcStarThrC(RND(Extended(fuel) * m4));

        { coordinate search (<=100 attempts) }
        attempts := 0;
        while True do
        begin
          inner := 0; capped := 0;
          while True do
          begin
            if sizeCx > 0 then rx := RandIntC(0, sizeCx - 1) else rx := 0;
            if sizeCy > 0 then ry := RandIntC(0, sizeCy - 1) else ry := 0;
            Inc(inner);
            { hard cap: a degenerate sector could otherwise hang here }
            if inner > 300 then begin capped := 1; Break; end;
            StarXP(star)^ := rectX1 + rx;
            StarYP(star)^ := rectY1 + ry;
            sx := StarXP(star)^ + 0.5;
            sy := StarYP(star)^ + 0.5;
            if (sx < baseX + 8) or (sx > baseX + MAPXVal - 8) or
               (sy < baseY + 5) or (sy > baseY + MAPYVal - 8) then Continue;
            if PtInSectorC(con, StarXP(star)) then Break;
          end;

          if capped <> 0 then
          begin
            { last candidate failed the bounds/sector test -- drop the star
              onto its sector centre (always inside the box) and accept it }
            StarXP(star)^ := ConXP(con)^;
            StarYP(star)^ := ConYP(con)^;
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
            if minD < 4 then Break;               { can't get better; will reject }
          end;
          if minD < 4 then Continue;
          if (minD > threshold) and (playerRace = targetSec) and (GalNSec(gal) < i) then Continue;
          bad := (minD < avgStep) and (attempts < 20);
          if not bad then Break;
        end;
      end;

      { -------- global spacing + connectivity validation -------- }
      GP.Phase := 3;
      failFlag := 0;
      SetLength(vis, nStars + 1);
      conn := 0;
      for k := 0 to nStars - 1 do vis[k] := 0;
      vis[playerRace] := 1;

      fuel := PLongInt(PPointer(P_FUELTANK)^)^;
      m4   := PSingle(ADR_ITEMSIZEMULT_FLD)^;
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
            if (dx < 7.0) and (dy < 2.0) then
            begin
              failFlag := 1; starFailReason := 1;
              starPairA := i1; starPairB := i2;
              Inc(fr_starPair);
              Break;
            end;
          end;
          d := IDist(ax, ay, StarXP(sb)^, StarYP(sb)^);
          if d <= threshold2 then
          begin
            vi := vis[i1]; vk := vis[i2];
            if ((vi <> 0) and (vk = 0)) or ((vi = 0) and (vk <> 0)) then
            begin
              vis[i1] := 1; vis[i2] := 1;
              Inc(conn);
              if conn > 2 then i2 := cnt2;         { enough -> stop inner }
            end;
          end;
          Inc(i2);
        end;
        if failFlag <> 0 then Break;
      end;
      if conn < 3 then
      begin
        failFlag := 1;
        if starFailReason = 0 then begin starFailReason := 2; Inc(fr_starConnect); end;
      end;
      if (failFlag = 0) and (not ValidateAllC(gal)) then
      begin failFlag := 1; starFailReason := 3; Inc(fr_starValidate); end;

      Inc(regen);
    until (regen > STAR_TRIES) or (failFlag = 0);
    starTriesUsed := regen;
    passStarMs := GetTickCount - _tstar;
    Inc(star_ms, passStarMs);
    Inc(l2_iters, regen);

    { per-sector star counts / density spread (story sector excluded) }
    cntMin := MaxInt; cntMax := 0; denMin := 1.0E30; denMax := 0.0;
    cbase := PPointer(LBase(cons)); ncon := LCount(cons);
    for k := 0 to ncon - 1 do
      if k <> storyIdx then
      begin
        cnt := LCount(ConStars(cbase[k]));
        if cnt < cntMin then cntMin := cnt;
        if cnt > cntMax then cntMax := cnt;
        area := RecalcRectC(cbase[k]);
        LogPair('SECSTARS', k, cnt);        { sector idx, star count }
        LogPair('SECAREA', k, Trunc(area)); { sector idx, polygon area }
        if area >= 1.0 then
        begin
          sx := cnt / area;
          if sx < denMin then denMin := sx;
          if sx > denMax then denMax := sx;
        end;
      end;
    LogPair('STARCNT', cntMin, cntMax);
    if denMin > 0.0 then LogPair('DENSRATIO_X100', Trunc(denMax / denMin * 100), generic)
    else LogPair('DENSRATIO_X100', -1, generic);

    vis := nil;

    { ---- fallback decision ---- }
    if (loop1fail = 0) and (failFlag = 0) then genOK := 1 else genOK := 0;
    if genOK = 0 then
    begin
      LogPair('FAIL_ARM_SEEDROUND', generic, seedRound);
      LogPair('FAIL_PASS_MAPX', outer_used, MAPXVal);
      LogPair('FAIL_MAPY_SECTORS', MAPYVal, nSec);
      LogPair('FAIL_SECTOR', loop1fail, sectorTriesUsed);
      LogPair('FAIL_SECTOR_REASON', failReason, last_bad_area);
      LogPair('FAIL_SECTOR_COUNTS', fr_area, fr_degen);
      LogPair('FAIL_SECTOR_COUNTS2', fr_overlap, fr_edges);
      LogPair('FAIL_STAR', failFlag, starTriesUsed);
      LogPair('FAIL_STAR_REASON', starFailReason, conn);
      LogPair('FAIL_STAR_COUNTS', fr_starPair, fr_starConnect);
      LogPair('FAIL_STAR_VALIDATE', fr_starValidate, threshold2);
      LogPair('FAIL_STAR_PAIR', starPairA, starPairB);
      LogPair('FAIL_STAR_DENSITY', cntMin, cntMax);
      LogPair('FAIL_AREA_BAND', last_min_area, last_max_area);
      LogPair('FAIL_ELAPSED_MS', LongInt(passSectorMs), LongInt(passStarMs));
      {$IFDEF GEN_ALLOW_MAP_GROWTH}
      if outerTry + 1 < FALLBACK_TRIES then
      begin
      { grow BOTH axes by the SAME %, preserving width:height ratio }
      SetMAPXVal((MAPXVal * (100 + FALLBACK_GROW_PCT) + 50) div 100);
      SetMAPYVal((MAPYVal * (100 + FALLBACK_GROW_PCT) + 50) div 100);
      LogPair('GROW', MAPXVal, MAPYVal);
      GP.MapX := MAPXVal; GP.MapY := MAPYVal; GP.Phase := 4;
      end;
      {$ENDIF}
    end;

    Inc(outerTry);
  end;   { end fallback loop }

  if genOK = 0 then
  begin
    if seedRound + 1 >= MAX_RESEED_ROUNDS then
    begin
      LogPair('GIVEUP_MAP', origMapX, origMapY);
      LogPair('GIVEUP_SEED_ROUNDS', GalGenSeed(gal), seedRound + 1);
      raise Exception.Create('Classic galaxy generation failed at fixed map size; see SolHook.log FAIL_* records');
    end;
    Inc(seedRound);
    GP.SeedRound := seedRound; GP.Phase := 6;
    LogPair('RESEED', seedRound, GalGenSeed(gal) + seedRound * 104729);
    SetMAPXVal(origMapX); SetMAPYVal(origMapY);
    GP.MapX := origMapX; GP.MapY := origMapY;
    PLongInt(PPointer(P_RANDINT_SEED)^)^ := GalGenSeed(gal) + seedRound * 104729;
  end;
  until genOK <> 0;

  LogPair('OUTER',    outer_used, genOK);
  LogPair('SECTOR',   LongInt(sec_ms), l1_iters);
  LogPair('STAR',     LongInt(star_ms), l2_iters);
  LogPair('GENALL',   LongInt(GetTickCount - t_start), MAPXVal);
  LogPair('SECFAIL',  fr_area, fr_overlap);
  LogPair('SECFAIL2', fr_degen, fr_edges);
  LogPair('AREABAND', last_min_area, last_max_area);
  LogPair('BADAREA',  last_bad_area, 0);
end;

end.
