unit nd_warrior;
{ ============================================================================
  nd_warrior -- port of the engine function from the legacy NextDayEngine (source warrior_nextday.inc).
  TWarrior.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport;

procedure TWarrior_NextDay_Full(Ship: TShip);
procedure WarriorRepairHullWithNodes(Ship: TShip);
procedure WarriorRepairEquipmentWithNodes(Ship: TShip);
function WarriorPickRandomDockStation(Ship: TShip): Pointer;
procedure TWarrior_NextDayFlagshipLogic_Full(Ship: TShip);
procedure TWarrior_NextDayLogic_Full(Ship: TShip);
procedure TWarrior_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TWarrior_NextDay_Full(Ship: TShip);
begin
  TNormalShip_NextDay_Full(Ship);   { inherited NextDay }

  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
      Exit;
  end;
  if WarriorType(Ship) = 1 {wtFlagship} then
    Ship.SetMoney(Ship.Money + Max(1000, Min(5000, Galaxy.MaxRangerWealth div 15)));
  TWarrior_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

{ aWarrior.pas:602-646 (nested in NextDayFlagshipLogic), disasm 0x518C80 }
procedure WarriorRepairHullWithNodes(Ship: TShip);
var
  Available, Needed, Restored, HullMissing: LongInt;
  Fraction: Single;
  X: Extended;
  Remap: Double;
  P: TShip;
begin
  if not (PByte(PtrUInt(Ship) + $408)^ in [0, 1]) {oiMaloc, oiPeleng} then Exit;
  if PByte(PtrUInt(Ship) + $3B4)^ = 0 then Exit;            { InFear }
  Available := GetCarriedNodeCount(Ship);
  if Available <= 0 then Exit;
  Remap := RemapClamped(Galaxy.TechLevel, 2, 8, 5, 1);
  HullMissing := Ship.GetHull.Weight - Ship.GetHull.HullPoints;
  X := ShipCombatStatusStrengthX(Ship, 6 {cseBWRepairDebuff});
  X := X * PExtended(Pointer(K_Ext_0_002))^;                  { 0.002 (exe literal) }
  X := X + 1.0;
  X := X * Single(HullMissing);
  X := X / 10.0;
  X := X / 2.0;
  X := X * Remap;
  Needed := Ceil(X);
  if Needed <= 0 then Exit;
  if Needed < Available then Available := Needed;
  ShipConsumeNodes(Ship, Available);
  Fraction := Available / Needed;
  Restored := Ceil(RemapClampedX(Fraction, 0, 1, 0.01,
      Ship.GetHull.Weight - Ship.GetHull.HullPoints));
  Inc(Ship.GetHull.HullPoints, Restored);
  nd_add_combat_status_strength(Ship, 6, Restored / 2);
  Ship.RefreshDerivedStats(True);
  P := GetPlayer;
  if (Pointer(P.CurrentStar) = Pointer(Ship.CurrentStar)) and P.InNormalSpace then
    WarriorSpawnRepairEffect(Ship, Restored);
end;

{ aWarrior.pas:648-705 (nested), disasm 0x518F6C }
procedure WarriorRepairEquipmentWithNodes(Ship: TShip);
var
  I, Available, TotalCost, Threshold: LongInt;
  NeedsRepair: Boolean;
  Fraction: Single;
  Inv: TEngineList;
  Equip: Pointer;

  function Repairable(E: Pointer): Boolean;
  begin
    Result :=
        ((not EngineIsClass(E, TWeaponClassRef))
            or (PByte(PtrUInt(Pointer(VCall(E, $50))) + $70)^ <> 4 {waNotSoldAndNodeRepair}))
        and ShipCanRepairEquipmentTech(Ship, E)
        and (PByte(PtrUInt(E) + $0C)^ <> $2A {t_Hull})
        and (PByte(PtrUInt(E) + $49)^ <> 0);
  end;

begin
  if not (PByte(PtrUInt(Ship) + $408)^ in [3, 4]) {oiFeyan, oiGaal} then Exit;
  Available := GetCarriedNodeCount(Ship);
  if Available <= 0 then Exit;
  NeedsRepair := False;
  TotalCost := 0;
  Threshold := Round(RemapClampedX(Ship.CargoFreeSpace, 0, Ship.GetHull.Weight div 4, 90, 50));
  Inv := TEngineList(PPointer(PtrUInt(Ship) + $3B8)^);
  for I := 1 to Inv.Count - 1 do
  begin
    Equip := Inv[I];
    if Repairable(Equip) then
    begin
      if Threshold >= PDouble(PtrUInt(Equip) + $40)^ then
        NeedsRepair := True;
      Inc(TotalCost, ItemCalculateRepairCost(Equip));
    end;
  end;
  if not NeedsRepair then Exit;
  TotalCost := Round(TotalCost * PExtended(Pointer(K_Ext_0_0025))^ / 2
      * RemapClampedX(Galaxy.TechLevel, 2, 8, 5, 1));
  if TotalCost = 0 then TotalCost := 1;
  if TotalCost < Available then Available := TotalCost;
  Fraction := Available / TotalCost;
  ShipConsumeNodes(Ship, Available);
  for I := 0 to Inv.Count - 1 do
  begin
    Equip := Inv[I];
    if Repairable(Equip) then
    begin
      PDouble(PtrUInt(Equip) + $40)^ :=
          RemapClamped(Fraction, 0, 1, PDouble(PtrUInt(Equip) + $40)^, 100);
      if PDouble(PtrUInt(Equip) + $40)^ > 0 then
        PByte(PtrUInt(Equip) + $48)^ := 0;
    end;
  end;
  Ship.RefreshDerivedStats(True);
end;

{ Stage 19 station roll (aWarrior.pas:821-838): stations of the star that can dock
  us, with standing in [ssCoalitionMilitary..ssNeutral], at least one turn's
  travel away; pick one at random. Uses a local array instead of a TList (not
  observable; RNG consumed only when the list is non-empty, as in the source). }
function WarriorPickRandomDockStation(Ship: TShip): Pointer;
var
  Stations: array of Pointer;
  I, N, Speed: LongInt;
  L: Pointer;
  A, B: TVec2;
begin
  Result := nil;
  N := 0;
  for I := 0 to Ship.CurrentStar.Ships.Count - 1 do
  begin
    L := Ship.CurrentStar.Ships[I];
    if (PByte(PtrUInt(L) + $10)^ in [6..13])
        and ((VCall1(L, $C8, LongInt(Ship)) and $FF) <> 0)     { CanDock(Self) }
        and (PByte(PtrUInt(L) + $4B0)^ in [2..5]) then         { CurrentStanding }
    begin
      A.X := Ship.PositionX; A.Y := Ship.PositionY;
      B.X := PSingle(PtrUInt(L) + $14)^; B.Y := PSingle(PtrUInt(L) + $18)^;
      Speed := VCall(Ship, $4C);                               { CalculateSpeed }
      if PointDistanceSquared_Vec(A, B) >= Extended(Speed * Speed) then
      begin
        SetLength(Stations, N + 1);
        Stations[N] := L;
        Inc(N);
      end;
    end;
  end;
  if N > 0 then
    Result := Stations[RandRangeState(0, N - 1, @Ship.RandomState)];
end;

{ aWarrior.pas:592-889, disasm 0x519250 }
procedure TWarrior_NextDayFlagshipLogic_Full(Ship: TShip);
var
  Planet, Station: Pointer;
begin
  if Ship.CurrentPlanet <> nil then
  begin
    if OwnerInCoalitionMask(PByte(PtrUInt(Ship.CurrentPlanet) + $74)^) then
    begin
      DepositCarriedNodes(Ship);
      VCall(Ship, $60);
      Ship.AutoEquipInventory;
      OptimizeInventory(Ship);
      VCall(Ship, $48);
      Ship.ReloadWeaponAmmo;
      WarriorProcessUnseenProgression(Ship);
      Ship.TrainSkillsAutomatically;
      if Ship.RepairHullAtLocation then
        Exit;
      if Ship.LiberationGroup <> nil then
        ProcessLiberationGroupRoute(Ship);
      if (Pointer(Ship.CurrentPlanet) <> PPointer(PtrUInt(Ship) + $2C)^)
          or (Ship.LiberationGroup <> nil) or IsHomePatrolTurn(Ship) then
        Ship.OrderTakeoff;
    end
    else
      Ship.OrderTakeoff;
  end
  else if Ship.DockedTo <> nil then
  begin
    Ship.SynchronizeDockedLocation;
    DepositCarriedNodes(Ship);
    VCall(Ship, $60);
    Ship.AutoEquipInventory;
    OptimizeInventory(Ship);
    VCall(Ship, $48);
    Ship.ReloadWeaponAmmo;
    WarriorProcessUnseenProgression(Ship);
    Ship.TrainSkillsAutomatically;
    if Ship.RepairHullAtLocation then
      Exit;
    Ship.BuyEquipmentAtLocation(False);
    Ship.RestoreEssentialEquipment;
    if Ship.LiberationGroup <> nil then
      ProcessLiberationGroupRoute(Ship);
    if GalaxyFindMilitaryBaseInTransit = Pointer(Ship.DockedTo) then
      Exit;
    if Ship.DockedTo.InNormalSpace then
      Ship.OrderTakeoff;
  end
  else if Ship.InNormalSpace then
  begin
    VCall(Ship, $84);                    { RecomputeFearState }
    WarriorRepairHullWithNodes(Ship);
    WarriorRepairEquipmentWithNodes(Ship);
    QueueItemsWithinPickupRange(Ship);
    VCall(Ship, $20);                    { AssignWeaponTargetsInStar }
    Ship.AfterburnerActive := 0;
    if PByte(PtrUInt(Ship) + $3B4)^ <> 0 then
    begin
      if (Ship.Order = soLandK) or (Ship.Order = soJumpK) then
        VCall(Ship, $9C);                { UpdateAfterburnerState }
      if Ship.Order <> soLandK then
      begin
        VCall(Ship, $64);                { BuildReachablePlanetQueue }
        Planet := SelectNearestQueuedPlanet(Ship);
        if (Planet <> nil) and (PPointer(PtrUInt(Planet) + $18)^ = Pointer(Ship.CurrentStar)) then
        begin
          OrderLanding(Ship, Planet, True);
          VCall(Ship, $9C);
        end
        else
        begin
          Station := FindNearestDockableStation(Ship, $000C {FriendlyStationMask [2,3]});
          if Station <> nil then
          begin
            OrderLanding(Ship, Station, True);
            VCall(Ship, $9C);
          end
          else if Ship.LiberationGroup = nil then
          begin
            VCall(Ship, $6C);            { SelectEnemyShipInStar }
            ManeuverFlagship(Ship);
          end;
        end;
      end;
    end
    else
    begin
      if Ship.LiberationGroup = nil then
      begin
        VCall(Ship, $6C);
        ManeuverFlagship(Ship);
        if Ship.Order = soNoneK then
        begin
          if RandRangeState(1, 100, @Ship.RandomState) > 80 then
          begin
            Station := WarriorPickRandomDockStation(Ship);
            if Station <> nil then
              OrderLanding(Ship, Station, False);
          end;
          if Ship.Order = soNoneK then
            TryCollectBestFloatingItem(Ship, 50);
          if (Ship.Order = soNoneK) and IsHomePatrolTurn(Ship) then
            WarriorMoveToRandomPlanetOrbit(Ship);
          if (Ship.Order = soNoneK) and not NavigateToHomePlanet(Ship) then
            MoveToRandomPatrolPoint(Ship);
        end;
      end;
    end;
    if Ship.LiberationGroup <> nil then
    begin
      Ship.AfterburnerActive := 0;
      Ship.RefreshDerivedStats(True);
      ProcessLiberationGroupRoute(Ship);
      if Ship.LiberationGroup = nil then
      begin
        VCall(Ship, $6C);
        ManeuverFlagship(Ship);
        if Ship.Order = soNoneK then
          TryCollectBestFloatingItem(Ship, 50);
        if Ship.Order = soNoneK then
        begin
          if RandRangeState(1, 100, @Ship.RandomState) > 40 then
          begin
            Station := FindNearestDockableStation(Ship, 0 {AnyStationMask = empty set});
            if Station <> nil then
              OrderLanding(Ship, Station, False);
          end;
          if (Ship.Order = soNoneK) and not NavigateToHomePlanet(Ship) then
            MoveToRandomPatrolPoint(Ship);
        end;
      end;
    end;
  end;
end;

{ aWarrior.pas:426-590, disasm 0x5185F0 }
procedure TWarrior_NextDayLogic_Full(Ship: TShip);
var
  Planet, Station: Pointer;
begin
  if WarriorType(Ship) = 1 {wtFlagship} then
  begin
    TWarrior_NextDayFlagshipLogic_Full(Ship);
    Exit;
  end;

  if Ship.CurrentPlanet <> nil then
  begin
    if OwnerInCoalitionMask(PByte(PtrUInt(Ship.CurrentPlanet) + $74)^) then
    begin
      VCall(Ship, $60);
      Ship.AutoEquipInventory;
      OptimizeInventory(Ship);
      VCall(Ship, $48);
      Ship.ReloadWeaponAmmo;
      WarriorProcessUnseenProgression(Ship);
      Ship.TrainSkillsAutomatically;
      if Ship.RepairHullAtLocation then
        Exit;
      if Ship.LiberationGroup <> nil then
        ProcessLiberationGroupRoute(Ship);
      if (Pointer(Ship.CurrentPlanet) <> PPointer(PtrUInt(Ship) + $2C)^)
          or (Ship.LiberationGroup <> nil) or IsHomePatrolTurn(Ship) then
        Ship.OrderTakeoff;
    end
    else
      Ship.OrderTakeoff;
  end
  else if Ship.DockedTo <> nil then
  begin
    if not (PByte(PtrUInt(Ship.DockedTo) + $10)^ in [6..13]) then
    begin
      if Ship.DockedTo.InNormalSpace then
        Ship.OrderTakeoff
      else
        Ship.OrderNone(False);
      Exit;
    end;
    Ship.SynchronizeDockedLocation;
    VCall(Ship, $60);
    Ship.AutoEquipInventory;
    OptimizeInventory(Ship);
    VCall(Ship, $48);
    Ship.ReloadWeaponAmmo;
    WarriorProcessUnseenProgression(Ship);
    Ship.TrainSkillsAutomatically;
    if Ship.RepairHullAtLocation then
      Exit;
    Ship.BuyEquipmentAtLocation(False);
    Ship.RestoreEssentialEquipment;
    if Ship.LiberationGroup <> nil then
      ProcessLiberationGroupRoute(Ship);
    if (PByte(PtrUInt(Ship.DockedTo) + $10)^ = 8 {rstMilitaryBase})
        and (PPointer(PtrUInt(Ship.DockedTo) + $558)^ <> nil)
        and (PPointer(PtrUInt(Ship.DockedTo) + $558)^ <> Pointer(TShip(Ship.DockedTo).CurrentStar)) then
      Exit;
    if Ship.DockedTo.InNormalSpace then
      Ship.OrderTakeoff;
  end
  else if Ship.InNormalSpace then
  begin
    VCall(Ship, $84);                    { RecomputeFearState }
    VCall(Ship, $20);                    { AssignWeaponTargetsInStar }
    Ship.AfterburnerActive := 0;
    if PByte(PtrUInt(Ship) + $3B4)^ <> 0 then
    begin
      if (Ship.Order = soLandK) or (Ship.Order = soJumpK) then
        VCall(Ship, $9C);
      if Ship.Order <> soLandK then
      begin
        VCall(Ship, $64);
        Planet := SelectNearestQueuedPlanet(Ship);
        if (Planet <> nil) and (PPointer(PtrUInt(Planet) + $18)^ = Pointer(Ship.CurrentStar)) then
        begin
          OrderLanding(Ship, Planet, True);
          VCall(Ship, $9C);
        end
        else
        begin
          Station := FindNearestDockableStation(Ship, $000C);
          if Station <> nil then
          begin
            OrderLanding(Ship, Station, True);
            VCall(Ship, $9C);
          end
          else if Ship.LiberationGroup = nil then
          begin
            VCall(Ship, $6C);
            VCall(Ship, $70);
            if Ship.Order = soNoneK then
              MoveToRandomPatrolPoint(Ship);
          end;
        end;
      end;
    end
    else
    begin
      if Ship.LiberationGroup = nil then
      begin
        VCall(Ship, $6C);
        VCall(Ship, $70);
        if Ship.Order = soNoneK then
          if IsHomePatrolTurn(Ship) then
            WarriorMoveToRandomPlanetOrbit(Ship)
          else if not NavigateToHomePlanet(Ship) then
            MoveToRandomPatrolPoint(Ship);
      end;
    end;
    if Ship.LiberationGroup <> nil then
    begin
      Ship.AfterburnerActive := 0;
      Ship.RefreshDerivedStats(True);
      ProcessLiberationGroupRoute(Ship);
      if Ship.LiberationGroup = nil then
      begin
        VCall(Ship, $6C);
        VCall(Ship, $70);
        if (Ship.Order = soNoneK) and not NavigateToHomePlanet(Ship) then
          MoveToRandomPatrolPoint(Ship);
      end;
    end;
  end;
end;
procedure TWarrior_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TWarrior_NextDay_Full(TShip(SelfPtr)); end;

end.
