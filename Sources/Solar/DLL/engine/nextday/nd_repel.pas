unit nd_repel;
{ ============================================================================
  nd_repel -- port of the engine function from the legacy NextDayEngine (source repel_following_ships.inc).
  TShip.RepelFollowingShips (lazy speed)
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_config, nd_planet, nd_star_digest, nd_star;

{ ============================================================================
  TShip.RepelFollowingShips -- aShip.pas:13983-14068 (SpaceRangersHD_FPC, the
  branch the exe was built from), engine original @0x771208. Its ONLY caller
  is TStar.NextDay Stage 13 (0x7C88BD), i.e. the RecordFilm (player-star)
  path, once per soMove/soFollowShip ship per film sub-step -> O(ships^2)
  per sub-step.

  "Lazy speed" variant, taken from the _Personal branch (commit 0ad78c2
  "Optimize heavy turn calculation"): the original evaluates, for EVERY other
  following ship, OtherWeight = Max(0.01, Other.CalculateSpeed /
  Max(0.01, PointDistance(Other.RepulsionPosition, Other.Position))) and the
  Fraction built from it, although both are only read inside the
  `Overlap < -0.01` branch. Here they are computed only when that branch is
  taken. Output-preserving:
    * TShip.CalculateSpeed (VMT+0x4C; TKling/TPlayer overrides only wrap
      `inherited`) and all its callees (CalculateMass, CanUseEquipmentTech,
      GetTotalStatBonus, CountActiveArtefacts, CanBoostArtefact,
      CalculateEngineSpeed, IsHealthEffectActive, GetSlotCount ...) are
      read-only: no field writes, no RNG (checked in the source 2026-09-23).
    * PointDistance is pure. SeededRandomIntRange uses the shared RNG when
      chaotic randomness is enabled, so its call must remain before the
      distance/overlap check even for ships that do not collide.
  Everything else is the original, float for float: Single locals where the
  source has Single, the engine's own Dist2 (0x8738C4) for PointDistance,
  and the x87 comparison semantics of the disasm (NaN falls to the same
  side as in the exe -- see the per-compare notes).
  The source's try/except re-raise ("Error in procedure TShip.RepulsionShip")
  is not reproduced (project-wide deviation; the plugin's exception trace
  logs the passing exception instead).
  Selected by ini [NextDay] RepelOptimized=1 (hook on 0x7C88BD + the TStar
  port's own Stage 13 via RepelFollowingShipsHook); =0 installs nothing.
  ============================================================================ }
type
  TEngineDist2 = function(A, B: Pointer): Double; register;

{ Max(0.01, Speed / Max(0.01, PointDistance(RepulsionPosition, Position))),
  evaluated like 0x77125C-0x771316 / 0x771358-0x771450: both Max()es on the
  x87 at extended precision (`fld 0.01; fld x; fcompp; jnb` keeps x only if
  x >= 0.01, NaN -> 0.01), result stored to a Single. }
function RepelWeight(Ship: TShip): Single; inline;
procedure TShip_RepelFollowingShips_Lazy(Ship: TShip);
procedure TShip_RepelFollowingShips_Body(SelfPtr: Pointer; Arg: LongInt);

implementation

{ A conservative axis bound. The source PointDistance stores each coordinate
  difference in Single before sqrt. A collision needs distance below the sum
  of radii plus 4.99. The extra unit covers all Single rounding at the
  accepted radii (0..10000); unusual radii use the original calculation. }
function RepelFarApart(Ship, Other: TShip): Boolean; inline;
var r1, r2, limit: Single;
begin
  r1 := PSingle(PtrUInt(Ship) + $45C)^;
  r2 := PSingle(PtrUInt(Other) + $45C)^;
  Result := False;
  if not ((r1 >= 0) and (r1 <= 10000) and (r2 >= 0) and (r2 <= 10000)) then Exit;
  limit := r1 + r2 + 6;
  Result := (Abs(Ship.RepulsionPositionX - Other.RepulsionPositionX) > limit) or
            (Abs(Ship.RepulsionPositionY - Other.RepulsionPositionY) > limit);
end;

function RepelRdTsc: Int64; assembler; nostackframe;
asm
  rdtsc
end;

function RepelWeight(Ship: TShip): Single; inline;
var d, q: Extended;
begin
  d := TEngineDist2(Pointer(F_Dist2))(@Ship.RepulsionPositionX, @Ship.PositionX);
  if not (d >= 0.01) then d := 0.01;
  q := VCall(Ship, $4C) / d;                      { CalculateSpeed: Integer }
  if not (q >= 0.01) then q := 0.01;
  Result := q;
end;

procedure TShip_RepelFollowingShips_Lazy(Ship: TShip);
var
  i, count, randomWeight, followers, hits, cullRejected, cullMissed,
  rndDeferred, rndVerified, rndMissed, rndChaosCalls: LongInt;
  seed: LongWord;
  other: TShip;
  distance, overlap, vectorLength, angle, deltaY, deltaX, offsetY, offsetX,
  selfWeight, otherWeight, fraction: Single;
  ships: TEngineList;
  t0, hitStart, selfCycles, hitCycles: Int64;
  profile, cull, canDelayRandom, fastRandom, hit: Boolean;
begin
  profile := gProfile;
  selfCycles := 0; hitCycles := 0; followers := 0; hits := 0;
  cullRejected := 0; cullMissed := 0;
  rndDeferred := 0; rndVerified := 0; rndMissed := 0; rndChaosCalls := 0;
  canDelayRandom := False;
  if (gRepelRandomMode <> 0) and (F_EvsChaos <> 0) and (Galaxy <> nil) then
    canDelayRandom := (Tce(Pointer(F_EvsChaos))(Galaxy) and $FF) = 0;
  if (gRepelRandomMode <> 0) and not canDelayRandom then rndChaosCalls := 1;
  fastRandom := canDelayRandom and (gRepelRandomMode = 1);
  ships := Ship.CurrentStar.Ships;
  count := ships.Count;
  offsetX := 0;
  offsetY := 0;
  if profile then t0 := RepelRdTsc;
  selfWeight := RepelWeight(Ship);
  if profile then selfCycles := RepelRdTsc - t0;
  { source: repeat I := 0; while I < Count do ...; until I >= Count -- the
    inner loop always exits with I >= Count, so the body runs exactly once. }
  i := 0;
  while i < count do
  begin
    other := TShip(ships[i]);
    if (Pointer(other) = Pointer(Ship)) or (other.Order <> 6 {soFollowShip}) then
    begin
      Inc(i);
      Continue;
    end;
    if profile then Inc(followers);
    seed := LongWord(Galaxy.CurrentTurn) * (other.Seed + Ship.Seed);
    { Chaotic randomness advances shared RNG; only the seeded mode may defer. }
    if not fastRandom then randomWeight := Rnd(95, 105, seed);
    cull := (gRepelCullMode <> 0) and RepelFarApart(Ship, other);
    if cull then
    begin
      Inc(cullRejected);
      if gRepelCullMode = 1 then
      begin
        if canDelayRandom then
        begin
          Inc(rndDeferred);
          if (gRepelRandomMode = 2) and ((followers and 63) = 0) then
          begin
            Inc(rndVerified);
            if Rnd(95, 105, seed) <> randomWeight then Inc(rndMissed);
          end;
        end;
        Inc(i); Continue;
      end;
    end;
    distance := TEngineDist2(Pointer(F_Dist2))(@Ship.RepulsionPositionX, @other.RepulsionPositionX);
    overlap := distance - PSingle(PtrUInt(Ship) + $45C)^       { CollisionRadius }
                        - PSingle(PtrUInt(other) + $45C)^ - 5;
    if cull and (overlap < -0.01) then Inc(cullMissed);
    hit := overlap < -0.01;                    { 0x7714D9: NaN -> skipped, same }
    if canDelayRandom then
    begin
      if not hit then Inc(rndDeferred);
      if (gRepelRandomMode = 2) and (hit or ((followers and 63) = 0)) then
      begin
        Inc(rndVerified);
        if Rnd(95, 105, seed) <> randomWeight then Inc(rndMissed);
      end;
    end;
    if hit then
    begin
      if profile then begin Inc(hits); hitStart := RepelRdTsc; end;
      if fastRandom then randomWeight := Rnd(95, 105, seed);
      { LAZY: only here are OtherWeight/Fraction actually needed. }
      otherWeight := RepelWeight(other);
      fraction := randomWeight * (selfWeight / (selfWeight + otherWeight)) * 0.01;
      overlap := -overlap;
      if distance > 1 then                     { 0x7714F5 `ja`: NaN -> angle branch, same }
      begin
        distance := 1 / distance * overlap;
        deltaX := (other.RepulsionPositionX - Ship.RepulsionPositionX) * distance;
        deltaY := (other.RepulsionPositionY - Ship.RepulsionPositionY) * distance;
      end
      else
      begin
        angle := HeadingDegreesToRadians(
            Rnd(0, 360, LongWord(Galaxy.CurrentTurn) * (other.Seed + Ship.Seed)));
        deltaX := Sin(angle) * overlap;
        deltaY := -Cos(angle) * overlap;
      end;
      vectorLength := Sqrt(deltaX * deltaX + deltaY * deltaY);
      if vectorLength < 0.01 then
      begin
        deltaX := 0.01 * deltaX / vectorLength;
        deltaY := 0.01 * deltaY / vectorLength;
      end;
      other.RepulsionPositionX := other.RepulsionPositionX + deltaX * fraction;
      other.RepulsionPositionY := other.RepulsionPositionY + deltaY * fraction;
      offsetX := offsetX - (1 - fraction) * deltaX;
      offsetY := offsetY - (1 - fraction) * deltaY;
      if profile then Inc(hitCycles, RepelRdTsc - hitStart);
    end;
    Inc(i);
  end;
  Ship.RepulsionPositionX := Ship.RepulsionPositionX + offsetX;
  Ship.RepulsionPositionY := Ship.RepulsionPositionY + offsetY;
  if profile then
  begin
    InterlockedExchangeAdd(gProfRepelPairs, count);
    InterlockedExchangeAdd(gProfRepelFollowers, followers);
    InterlockedExchangeAdd(gProfRepelHits, hits);
    InterlockedExchangeAdd(gProfRepelCullReject, cullRejected);
    InterlockedExchangeAdd(gProfRepelCullMiss, cullMissed);
    InterlockedExchangeAdd(gProfRepelRndDeferred, rndDeferred);
    InterlockedExchangeAdd(gProfRepelRndVerified, rndVerified);
    InterlockedExchangeAdd(gProfRepelRndMiss, rndMissed);
    InterlockedExchangeAdd(gProfRepelRndChaos, rndChaosCalls);
    EnterCriticalSection(gProfCS);
    Inc(gProfRepelSelfCyc, selfCycles);
    Inc(gProfRepelHitCyc, hitCycles);
    LeaveCriticalSection(gProfCS);
  end;
end;

procedure TShip_RepelFollowingShips_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TShip_RepelFollowingShips_Lazy(TShip(SelfPtr));
end;

end.
