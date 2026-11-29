unit nd_star_digest;
{ ============================================================================
  nd_star_digest -- port of the engine function from the legacy NextDayEngine (source star_digest.inc).
  StarDigest diagnostic (per-star state hash)
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet;

{ ============================================================================
  StarDigest -- per-star state hash after TStar.NextDay (Lang StarDigest=1).
  Used to compare two deterministic runs from the same save (Star=0 original
  vs Star=1 port): the first (turn, star) whose hash differs pinpoints the
  divergence, and the component hashes (S star scalars / P ships / A asteroids /
  M missiles) say which part. Only pointer-free scalar state is hashed, so the
  logs of two processes are comparable. Hooked from GalaxyEngineStarNextDay
  (non-player stars only). Output through gDigestWrite (set by the plugin).
  ============================================================================ }
const DIG_BUFFER_BYTES = 65536;
var
  gDigBuf: PAnsiChar = nil;
  gDigLen: LongInt = 0;
  gDigTurn: LongInt = -1;
procedure DigMix(var H: LongWord; V: LongWord); inline;
procedure DigMixF(var H: LongWord; const V: Single); inline;
procedure DigMixD(var H: LongWord; const V: Double);
procedure DigPutC(C: AnsiChar);
procedure DigPutDec(V: LongInt);
procedure DigPutHex(V: LongWord);
type TDigestOutput = procedure(P: PAnsiChar; N: LongInt; Final: Boolean);
procedure SetDigestOutput(writer: TDigestOutput);
procedure StarDigestAfter(Star: TStar);
procedure DigTraceS14(Star: TStar; Sh: TShip; const P: TVec2; WV, WS: Single);
procedure DigTraceS14Out(Sh: TShip);

implementation

var gDigestLock: TRTLCriticalSection;


procedure DigMix(var H: LongWord; V: LongWord); inline;
begin
  H := (H xor V) * $9E3779B1;
  H := (H shl 15) or (H shr 17);
end;

procedure DigMixF(var H: LongWord; const V: Single); inline;
begin DigMix(H, PLongWord(@V)^); end;

procedure DigMixD(var H: LongWord; const V: Double);
begin
  DigMix(H, PLongWord(@V)^);
  DigMix(H, PLongWord(PtrUInt(@V) + 4)^);
end;

function DigEnsureBuffer: Boolean;
begin
  if gDigBuf = nil then gDigBuf := HeapAlloc(GetProcessHeap, 0, DIG_BUFFER_BYTES);
  Result := gDigBuf <> nil;
end;

procedure DigPutC(C: AnsiChar);
begin
  if gDigBuf = nil then Exit;
  gDigBuf[gDigLen] := C; Inc(gDigLen);
end;

procedure DigPutDec(V: LongInt);
var S: string[12]; I: Integer;
begin
  Str(V, S);
  for I := 1 to Length(S) do DigPutC(S[I]);
end;

procedure DigPutHex(V: LongWord);
const HX: array[0..15] of AnsiChar = '0123456789abcdef';
var I: Integer;
begin
  for I := 7 downto 0 do DigPutC(HX[(V shr (I * 4)) and 15]);
end;

procedure DigFlush(Final: Boolean);
begin
  try
    if Assigned(gDigestWrite) and ((gDigLen > 0) or Final) then
      gDigestWrite(gDigBuf, gDigLen, Final);
  finally
    gDigLen := 0;
    if Final and (gDigBuf <> nil) then
    begin
      HeapFree(GetProcessHeap, 0, gDigBuf);
      gDigBuf := nil;
    end;
  end;
end;

procedure SetDigestOutput(writer: TDigestOutput);
begin
  EnterCriticalSection(gDigestLock);
  try
    if not Assigned(writer) then
    try
      if gDigBuf <> nil then DigFlush(True);
    finally
      gDigestWrite := nil;
      gDigTurn := -1;
    end
    else gDigestWrite := writer;
  finally
    LeaveCriticalSection(gDigestLock);
  end;
end;

procedure StarDigestAfter(Star: TStar);
const
  SEED = $811C9DC5;
var
  I, K: LongInt;
  hS, hP, hA, hM: LongWord;
  Ship: TShip;
  Hull: THull;
  Ast: TAsteroid;
  Mis: TMissile;
  Turn: LongInt;
  G: array[0..5] of LongWord;
begin
  EnterCriticalSection(gDigestLock);
  try
    if not Assigned(gDigestWrite) then Exit;
    if not DigEnsureBuffer then Exit;
    Turn := Galaxy.CurrentTurn;
    if Turn <> gDigTurn then
    begin
      DigFlush(False);
      gDigTurn := Turn;
    end;
    if gDigLen > (DIG_BUFFER_BYTES - 1) - 200 then DigFlush(False);

    hS := SEED; hP := SEED; hA := SEED; hM := SEED;

    DigMix(hS, Star.RandomState); DigMix(hS, Star.GenerationSeed);
    DigMix(hS, LongWord(Star.MapDiameter)); DigMix(hS, LongWord(Star.Radius));
    DigMixF(hS, Star.SafeRadius); DigMixF(hS, Star.DamageRadius);
    DigMix(hS, LongWord(Star.DaysSincePlayerVisit));
    DigMix(hS, LongWord(Star.DaysSinceLastNpcShipSpawn));
    DigMix(hS, LongWord(Star.PlayerPresenceLevel));
    DigMix(hS, Star.ControlFaction or (Star.Battle shl 8) or (Star.PlayerCombatOccurred shl 16)
               or (Star.InterruptLongTravel shl 24));
    for K := 0 to 7 do DigMix(hS, LongWord(Star.ShipTypeCounts[K]));
    DigMix(hS, LongWord(Star.MovementStepCount));
    DigMix(hS, LongWord(Star.SimulationStepCount));
    DigMix(hS, LongWord(Star.CurrentStepIndex));
    DigMix(hS, LongWord(Star.Planets.Count));
    DigMix(hS, LongWord(Star.Asteroids.Count));
    DigMix(hS, LongWord(Star.Ships.Count));
    DigMix(hS, LongWord(Star.Items.Count));
    DigMix(hS, LongWord(Star.MovingDropItems.Count));
    DigMix(hS, LongWord(Star.Missiles.Count));
    DigMix(hS, LongWord(Star.CombatEvents.Count));

    for I := 0 to Star.Ships.Count - 1 do
    begin
      Ship := TShip(Star.Ships.Get(I));
      for K := 0 to 5 do G[K] := SEED;
      DigMix(G[0], LongWord(Ship.Id));
      DigMix(G[0], Ship.TypeId or (Ship.OwnerId shl 8) or (Ship.Order shl 16)
                 or (Ship.CurrentStanding shl 24));
      DigMix(G[0], Ship.InHyperspace or (Ship.DestroyQueued shl 8)
                 or (Ship.AfterburnerActive shl 16) or (Ship.OrderAbsolute shl 24));
      DigMix(G[0], LongWord(Ship.OrderStateData));
      DigMixF(G[1], Ship.PositionX); DigMixF(G[1], Ship.PositionY);
      DigMix(G[1], LongWord(Ship.Speed));
      DigMixF(G[1], Ship.OrderDestinationX); DigMixF(G[1], Ship.OrderDestinationY);
      DigMixD(G[1], Ship.MovementSpeed); DigMixD(G[1], Ship.MovementDirection);
      DigMix(G[2], LongWord(Ship.Wealth)); DigMix(G[2], LongWord(Ship.Money));
      DigMix(G[2], LongWord(Ship.TotalExperience)); DigMix(G[2], LongWord(Ship.CargoFreeSpace));
      for K := 0 to 7 do
      begin
        DigMix(G[2], LongWord(Ship.CargoGoods[K].Count));
        DigMix(G[2], LongWord(Ship.CargoGoods[K].TotalCost));
      end;
      DigMix(G[3], Ship.Seed); DigMix(G[3], Ship.RandomState);
      DigMix(G[3], LongWord(Ship.LastProcessedTurn));
      DigMix(G[4], LongWord(Ship.SmoothedSpeed)); DigMix(G[4], LongWord(Ship.SmoothedEnemySpeed));
      DigMix(G[4], LongWord(Ship.SmoothedWealth));
      DigMixF(G[4], Ship.SmoothedEquipmentEffectiveness);
      DigMixF(G[4], Ship.SmoothedMoneyFraction);
      DigMixF(G[4], Ship.SmoothedFreeCapacityFraction);
      DigMix(G[5], LongWord(Ship.ConsecutiveDockedDays));
      DigMix(G[5], LongWord(Ship.DaysSincePlayerSeen));
      DigMix(G[5], LongWord(Ship.PartnershipDaysRemaining));
      DigMix(G[5], Ord(Ship.EnemyShip <> nil) or (Ord(Ship.TruceShip <> nil) shl 1)
                 or (Ord(Ship.PartnerShip <> nil) shl 2) or (Ord(Ship.DockedTo <> nil) shl 3)
                 or (Ord(Ship.CurrentPlanet <> nil) shl 4) or (Ord(Ship.MovementPath <> nil) shl 5)
                 or (Ord(Ship.OrderTarget <> nil) shl 6));
      if Ship.Inventory <> nil then DigMix(G[5], LongWord(Ship.Inventory.Count));
      if Ship.Artefacts <> nil then DigMix(G[5], LongWord(Ship.Artefacts.Count));
      Hull := Ship.GetHull;
      if Hull <> nil then DigMix(G[5], LongWord(Hull.HullPoints));
      for K := 0 to 5 do DigMix(hP, G[K]);
      if gDigestLevel >= 2 then
      begin
        if gDigLen > (DIG_BUFFER_BYTES - 1) - 400 then DigFlush(False);
        DigPutC('q'); DigPutDec(Turn); DigPutC(' '); DigPutDec(Star.Id);
        DigPutC(' '); DigPutDec(Ship.Id);
        for K := 0 to 5 do begin DigPutC(' '); DigPutHex(G[K]); end;
        DigPutC(' '); DigPutHex(PLongWord(@Ship.PositionX)^); DigPutC(' '); DigPutHex(PLongWord(@Ship.PositionY)^);
        DigPutC(' '); DigPutHex(LongWord(Ship.Speed));
        DigPutC(' '); DigPutHex(PLongWord(@Ship.OrderDestinationX)^); DigPutC(' '); DigPutHex(PLongWord(@Ship.OrderDestinationY)^);
        DigPutC(' '); DigPutHex(PLongWord(@Ship.MovementSpeed)^); DigPutHex(PLongWord(PtrUInt(@Ship.MovementSpeed) + 4)^);
        DigPutC(' '); DigPutHex(PLongWord(@Ship.MovementDirection)^); DigPutHex(PLongWord(PtrUInt(@Ship.MovementDirection) + 4)^);
        DigPutC(' '); DigPutDec(Ship.ConsecutiveDockedDays);
        DigPutC(' '); DigPutDec(Ship.DaysSincePlayerSeen);
        DigPutC(' '); DigPutDec(Ship.PartnershipDaysRemaining);
        DigPutC(' '); DigPutDec(Ord(Ship.EnemyShip <> nil) or (Ord(Ship.TruceShip <> nil) shl 1)
                 or (Ord(Ship.PartnerShip <> nil) shl 2) or (Ord(Ship.DockedTo <> nil) shl 3)
                 or (Ord(Ship.CurrentPlanet <> nil) shl 4) or (Ord(Ship.MovementPath <> nil) shl 5)
                 or (Ord(Ship.OrderTarget <> nil) shl 6));
        if Ship.Inventory <> nil then begin DigPutC(' '); DigPutDec(Ship.Inventory.Count); end else DigPutC('-');
        if Ship.Artefacts <> nil then begin DigPutC(' '); DigPutDec(Ship.Artefacts.Count); end else DigPutC('-');
        if Hull <> nil then begin DigPutC(' '); DigPutDec(Hull.HullPoints); end else DigPutC('-');
        DigPutC(#10);
      end;
    end;

    for I := 0 to Star.Asteroids.Count - 1 do
    begin
      Ast := TAsteroid(Star.Asteroids.Get(I));
      DigMix(hA, LongWord(Ast.Id));
      DigMixF(hA, Ast.PositionX); DigMixF(hA, Ast.PositionY);
      DigMix(hA, LongWord(Ast.MineralCount));
    end;

    for I := 0 to Star.Missiles.Count - 1 do
    begin
      Mis := TMissile(Star.Missiles.Get(I));
      DigMix(hM, Mis.Id); DigMix(hM, LongWord(Mis.WeaponId));
      DigMix(hM, LongWord(Mis.MinDamage)); DigMix(hM, LongWord(Mis.MaxDamage));
      DigMix(hM, Mis.ItemType or (Mis.TechLevel shl 8));
    end;

    DigPutC('t'); DigPutDec(Turn);
    DigPutC(' '); DigPutC('s'); DigPutDec(Star.Id);
    DigPutC(' '); DigPutC('R'); DigPutHex(Star.RandomState);
    DigPutC(' '); DigPutC('S'); DigPutHex(hS);
    DigPutC(' '); DigPutC('P'); DigPutHex(hP);
    DigPutC(' '); DigPutC('A'); DigPutHex(hA);
    DigPutC(' '); DigPutC('M'); DigPutHex(hM);
    DigPutC(' '); DigPutC('n'); DigPutDec(Star.Ships.Count);
    DigPutC(#10);
  finally
    LeaveCriticalSection(gDigestLock);
  end;
end;

{ stage-14 trace (port only): inputs and outputs of the follow-ship re-aim. }
procedure DigTraceS14(Star: TStar; Sh: TShip; const P: TVec2; WV, WS: Single);
begin
  EnterCriticalSection(gDigestLock);
  try
    if not Assigned(gDigestWrite) then Exit;
    if not DigEnsureBuffer then Exit;
    if gDigLen > (DIG_BUFFER_BYTES - 1) - 400 then DigFlush(False);
    DigPutC('x'); DigPutDec(Galaxy.CurrentTurn); DigPutC(' '); DigPutDec(Star.Id);
    DigPutC(' '); DigPutDec(Sh.Id);
    DigPutC(' '); DigPutHex(PLongWord(@Sh.PositionX)^); DigPutC(' '); DigPutHex(PLongWord(@Sh.PositionY)^);
    DigPutC(' '); DigPutHex(PLongWord(@Sh.OrderDestinationX)^); DigPutC(' '); DigPutHex(PLongWord(@Sh.OrderDestinationY)^);
    DigPutC(' '); DigPutHex(PLongWord(@Star.SafeRadius)^);
    DigPutC(' '); DigPutHex(PLongWord(@P.X)^); DigPutC(' '); DigPutHex(PLongWord(@P.Y)^);
    DigPutC(' '); DigPutHex(PLongWord(@WV)^); DigPutC(' '); DigPutHex(PLongWord(@WS)^);
  finally
    LeaveCriticalSection(gDigestLock);
  end;
end;

procedure DigTraceS14Out(Sh: TShip);
begin
  EnterCriticalSection(gDigestLock);
  try
    if not Assigned(gDigestWrite) then Exit;
    DigPutC(' '); DigPutHex(PLongWord(@Sh.OrderDestinationX)^); DigPutC(' '); DigPutHex(PLongWord(@Sh.OrderDestinationY)^);
    DigPutC(#10);
  finally
    LeaveCriticalSection(gDigestLock);
  end;
end;

initialization
  InitializeCriticalSection(gDigestLock);
finalization
  { Avoid calling a diagnostic writer after shutdown of its host unit. }
  gDigestWrite := nil;
  SetDigestOutput(nil);
  DeleteCriticalSection(gDigestLock);

end.
