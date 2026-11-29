unit nd_ruins;
{ ============================================================================
  nd_ruins -- port of the engine function from the legacy NextDayEngine (source ruins_nextday.inc).
  TRuins.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_config;

procedure TRuins_NextDay_Full(Ship: TShip);
function RuinsFindDominionHomeStar(Ship: TShip): Pointer;
procedure TRuins_NextDayLogic_Full(Ship: TShip);
procedure TRuins_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TRuins_NextDay_Full(Ship: TShip);
begin
  Ship.NextDay;                                       { inherited -> TShip.NextDay }
  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
      Exit;
  end;
  TRuins_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

function RuinsFindDominionHomeStar(Ship: TShip): Pointer;
var
  I: LongInt;
  Star, Origin: Pointer;
begin
  Result := nil;
  Origin := PPointer(PtrUInt(Ship) + $28)^;           { TransitOriginStar }
  if (Origin <> nil) and (StarDominion(Origin) = Pointer(Ship)) then
  begin
    Result := Origin;
    Exit;
  end;
  for I := 0 to Galaxy.Stars.Count - 1 do
  begin
    Star := Galaxy.Stars[I];
    if StarDominion(Star) = Pointer(Ship) then
    begin
      Result := Star;
      Exit;
    end;
  end;
end;

{ A CB whose star is controlled by Dominators leaves for the nearest free pirate star (Lang DominionFleeDominators).
  Same bookkeeping as the vanilla TRuins.TryRelocateToPirateStar: Dominion pointers moved, FlyToStar/FlyDate set, RelocationAge reduced.
  TStar: +42 ControlFaction (1 dominators, 2 pirates), +44 CustomFaction (WideString), +48 Battle, +DC Dominion, +14/+18 map X/Y. }
function RuinsFleeDominatorStar(Ship: TShip): Boolean;
var
  I: LongInt;
  Cur, Star, Best: Pointer;
  DX, DY, D, BestD: Single;
begin
  Result := False;
  Cur := Ship.CurrentStar;
  if (Cur = nil) or (PByte(PtrUInt(Cur) + $42)^ <> 1) then
    Exit;
  Best := nil;
  BestD := 0;
  for I := 0 to Galaxy.Stars.Count - 1 do
  begin
    Star := Galaxy.Stars[I];
    if Star = Cur then Continue;
    if PByte(PtrUInt(Star) + $42)^ <> 2 then Continue;
    if PByte(PtrUInt(Star) + $48)^ <> 0 then Continue;
    if StarDominion(Star) <> nil then Continue;
    if PPointer(PtrUInt(Star) + $44)^ <> nil then Continue;
    DX := PSingle(PtrUInt(Star) + $14)^ - PSingle(PtrUInt(Cur) + $14)^;
    DY := PSingle(PtrUInt(Star) + $18)^ - PSingle(PtrUInt(Cur) + $18)^;
    D := DX * DX + DY * DY;
    if (Best = nil) or (D < BestD) then
    begin
      Best := Star;
      BestD := D;
    end;
  end;
  if Best = nil then
    Exit;
  PPointer(PtrUInt(Cur) + $DC)^ := nil;
  PPointer(PtrUInt(Best) + $DC)^ := Pointer(Ship);
  PPointer(PtrUInt(Ship) + $558)^ := Best;
  PLongInt(PtrUInt(Ship) + $55C)^ := Galaxy.CurrentTurn + 1;
  PLongInt(PtrUInt(Ship) + $554)^ := (PLongInt(PtrUInt(Ship) + $554)^ - 150) div 2;
  Result := True;
end;

procedure TRuins_NextDayLogic_Full(Ship: TShip);
var
  Imbalance, LocalBalance: Single;
  Pir, Mx, Dom, Coal: Extended;
  Factor: Single;
  DiffIdx: LongInt;
  TurnNow: LongInt;
  FlyDate: PLongInt;
  Dest: array[0..1] of Single;
  Star: Pointer;
begin
  if ShipIsDocked(Ship) then
    Ship.OrderTakeoff;
  if not Ship.InNormalSpace then
    Exit;
  TurnNow := Galaxy.CurrentTurn;
  FlyDate := PLongInt(PtrUInt(Ship) + $55C);

  { -- Stage 1-2 ---------------------------------------------------------- }
  if (Ship.EnemyShip <> nil) and (TShip(Ship.EnemyShip).CurrentStar <> Ship.CurrentStar) then
    Ship.EnemyShip := nil;
  if RandRangeState(1, 60, @Ship.RandomState) = 1 then
  begin
    VCall(Ship, $60);
    RuinsReloadWeapons(Ship);
    if GalaxyIsStationShopUpdateEnabled and (PByte(PtrUInt(Ship) + $565)^ = 0) then
    begin
      Ship.BuyEquipmentAtLocation(False);
      VCall(Ship, $60);
    end;
  end;
  { -- Stage 3-4 ---------------------------------------------------------- }
  VCall(Ship, $20);
  QueueItemsWithinPickupRange(Ship);
  { -- Stage 5 ------------------------------------------------------------ }
  if Ship.TypeId = 7 {rstPirateBase} then
  begin
    DiffIdx := PByte(PtrUInt(Galaxy) + $57)^;              { DifficultyLevels[7] }
    Factor := PSingle(PtrUInt(PPointer(Pointer(G_DifficultyFactor34))^) + PtrUInt(DiffIdx) * 56)^;
    if GalaxyHasUnresolvedDominatorSeries(7)
        and ((Galaxy.CurrentTurn mod 60) = 0)
        and (Ship.DaysSincePlayerSeen > 30)
        and (PLongInt(PtrUInt(Ship) + $3A4)^
              < Max(500, PLongInt(PtrUInt(GetPlayer) + $3A8)^ div 10))
        and (PLongInt(PtrUInt(Ship) + $3A4)^ < 200.0 / Factor) then
      Inc(PLongInt(PtrUInt(Ship) + $3A4)^,
          RandRangeState(0, Round(250.0 / Factor), @Ship.RandomState));
  end
  else if Ship.TypeId = 12 {rstDominion} then
  begin
    { -- Stage 7 ---------------------------------------------------------- }
    AutoApplyMicroModules(Ship);
    RuinsApplyInventoryMicroModulesToShopItems(Ship);
    Inc(PLongInt(PtrUInt(Ship) + $554)^);                   { RelocationAge }
    if StarDominion(Ship.CurrentStar) = Pointer(Ship) then
    begin
      if (PPointer(PtrUInt(Ship) + $558)^ <> nil)
          and (PByte(PtrUInt(Ship.CurrentStar) + $48)^ <> 0) then     { Battle }
      begin
        PPointer(PtrUInt(Ship) + $558)^ := nil;
        FlyDate^ := 0;
        Ship.OrderNone(False);
      end;
      if (PPointer(PtrUInt(Ship) + $558)^ = nil) and (Ship.Order = soNoneK) then
      begin
        { a successful flee from a Dominator star sets FlyToStar/FlyDate, then the vanilla attempts are skipped }
        if not (gDomFlee and RuinsFleeDominatorStar(Ship)) then
          if (not RuinsTryRelocateToPirateStar(Ship)) and (not RuinsTryStartAbductionCycle(Ship)) then
            RuinsTryRepositionInStar(Ship);
      end;
    end
    else
    begin
      if Pointer(Ship.CurrentStar) = PPointer(PtrUInt(Ship) + $558)^ then
      begin
        PPointer(PtrUInt(Ship) + $558)^ := nil;
        FlyDate^ := TurnNow + 30;
      end;
      Pir := StarCachedFactionStrengthX(Ship.CurrentStar, 2 {sfPirates});
      if Pir >= PExtended(Pointer(K_Ext_0_001))^ then       { Max(0.001, Pir) }
        Mx := Pir
      else
        Mx := PExtended(Pointer(K_Ext_0_001))^;
      Dom := StarCachedFactionStrengthX(Ship.CurrentStar, 1 {sfDominators}) * 2.5;
      Coal := StarCachedFactionStrengthX(Ship.CurrentStar, 0 {sfCoalition});
      Imbalance := Abs(Coal - Dom) / Mx;
      LocalBalance := RuinsEvaluateLocalForceBalanceX(Ship);
      if ((LocalBalance < -150) or (Imbalance > 30))
          and (FlyDate^ < TurnNow + 25)
          and (FlyDate^ > TurnNow) then
      begin
        PPointer(PtrUInt(Ship) + $558)^ := RuinsFindDominionHomeStar(Ship);
        if PPointer(PtrUInt(Ship) + $558)^ <> nil then
          FlyDate^ := TurnNow + 1
        else
          FlyDate^ := 0;
      end
      else if (Imbalance > 1.5) or (LocalBalance < -8) then
        FlyDate^ := Min(FlyDate^, Max(FlyDate^ - 15, TurnNow + 4))
      else if (Imbalance > PExtended(Pointer(K_Ext_1_37))^ {1.37}) or (LocalBalance < -4) then
        FlyDate^ := Min(FlyDate^, Max(FlyDate^ - 7, TurnNow + 4))
      else if (Imbalance > 1.25) or (LocalBalance < -2) then
        FlyDate^ := Min(FlyDate^, Max(FlyDate^ - 3, TurnNow + 4))
      else if (Imbalance > PExtended(Pointer(K_Ext_1_12))^ {1.12}) or (LocalBalance < -1) then
        FlyDate^ := Min(FlyDate^, Max(FlyDate^ - 1, TurnNow + 4));
      if FlyDate^ < TurnNow + 3 then
        PPointer(PtrUInt(Ship) + $558)^ := RuinsFindDominionHomeStar(Ship);
    end;
  end;
  { -- Stage 9-12 --------------------------------------------------------- }
  if Ship.CargoFreeSpace < 0 then
    Ship.DropCargoUntilNotOverloaded;
  if RandRangeState(1, 17, @Ship.RandomState) = 1 then
    RuinsRegenerateSatelliteOffer(Ship);
  RuinsRefreshShopInventory(Ship);
  RuinsUpdateGoodsMarketState(Ship);
  { -- Stage 13 ----------------------------------------------------------- }
  Star := PPointer(PtrUInt(Ship) + $558)^;
  if Star <> nil then
  begin
    if Pointer(Ship.CurrentStar) = Star then
    begin
      PPointer(PtrUInt(Ship) + $558)^ := nil;
      FlyDate^ := 0;
    end
    else if FlyDate^ <= Galaxy.CurrentTurn then
    begin
      RuinsSelectTeleportArrivalPoint(Ship, Star, @Dest[0]);
      nd_order_teleport(Ship, Star, @Dest[0], 10, 1);
    end;
  end;
end;
procedure TRuins_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TRuins_NextDay_Full(TShip(SelfPtr)); end;

end.
