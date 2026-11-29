unit nd_ranger;
{ ============================================================================
  nd_ranger -- port of the engine function from the legacy NextDayEngine (source ranger_nextday.inc).
  TRanger.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate;

procedure TRanger_NextDay_Full(Ship: TShip);
procedure TRanger_NextDayLogic_Full(Ship: TShip);
procedure TRanger_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TRanger_NextDay_Full(Ship: TShip);
begin
  TNormalShip_NextDay_Full(Ship);   { inherited NextDay }

  if IsFemaleHumanPilot(Ship) then
    PByte(PtrUInt(Ship) + $51C)^ := 0;          { PreferredCareer := rcTrader }
  RangerProcessCareerActivityAndEminentProgress(Ship);
  RangerProcessQuestTimersAndOutcomes(Ship);
  if Pointer(GetPlayer) = Pointer(Ship) then
  begin
    ClearPlayerEquipmentBrokenThisTurn;
    if not ProcessPendingPlayerFollowTargeting(Pointer(Ship)) then
      Exit;
  end;
  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
    begin
      if PLongWord(PtrUInt(Ship) + $524)^ > 0 then   { PrisonTermRemaining }
        RangerProcessPrisonAndHostileCheck(Ship);
      Exit;
    end;
  end;
  TRanger_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

procedure TRanger_NextDayLogic_Full(Ship: TShip);
var
  Location: Pointer;
  Partner: TShip;
begin
  if Ship.CurrentPlanet <> nil then
  begin
    { -- Stage 1-2 ------------------------------------------------------- }
    if PByte(PtrUInt(Ship.CurrentPlanet) + $74)^ in [0..4, 7] then
    begin
      RangerTryTurnInQuests(Ship);
      if RangerProcessPrisonAndHostileCheck(Ship) then
        Exit;
      VCall(Ship, $48);                 { RefuelAtLocation }
      VCall(Ship, $60);                 { RepairBrokenEquipmentAtLocation }
      Ship.AutoEquipInventory;
      OptimizeInventory(Ship);
      VCall(Ship, $64);                 { BuildReachablePlanetQueue }
      RangerSellCargoGoods(Ship);
      VCall(Ship, $48);                 { RefuelAtLocation }
      Ship.ReloadWeaponAmmo;
      if not Ship.RepairHullAtLocation then
      begin
        Ship.BuyEquipmentAtLocation(False);
        Ship.RestoreEssentialEquipment;
        if (not ScanForCollectableItems(Ship))
            and NeedsWealthCatchup(Ship)
            and (CountWingmen(Ship) = 0)
            and (Ship.PartnerShip = nil) then
          BuyProfitableGoods(Ship);
        if Pointer(GetPlayer) <> Pointer(Ship) then
          SimulateUnseenProgression(Ship);
        Ship.TrainSkillsAutomatically;
        Ship.OrderTakeoff;
      end;
    end
    else
      Ship.OrderTakeoff;
    Exit;
  end;

  if Ship.DockedTo <> nil then
  begin
    { -- Stage 3-4 ------------------------------------------------------- }
    if not (PByte(PtrUInt(Ship.DockedTo) + $10)^ in [6..13]) then
    begin
      if Ship.DockedTo.InNormalSpace then
        Ship.OrderTakeoff
      else
        Ship.OrderNone(False);
      Exit;
    end;
    Ship.SynchronizeDockedLocation;
    case PByte(PtrUInt(Ship.DockedTo) + $10)^ of
      6:  { rstRangerCenter }
      begin
        DepositCarriedNodes(Ship);
        Ship.TrainSkillsAutomatically;
      end;
      8:  { rstMilitaryBase }
        if (PByte(PtrUInt(Ship) + $500)^ < 6)
            or ((GetPlayer <> nil) and (PByte(PtrUInt(GetPlayer) + $500)^ >= 7)) then
          TryPromoteRank(Ship);
    end;
    if Pointer(GetPlayer) <> Pointer(Ship) then
      SimulateUnseenProgression(Ship);
    VCall(Ship, $60);
    Ship.AutoEquipInventory;
    OptimizeInventory(Ship);
    VCall(Ship, $64);
    RangerSellCargoGoods(Ship);
    VCall(Ship, $48);
    Ship.ReloadWeaponAmmo;
    if GalaxyFindMilitaryBaseInTransit = Pointer(Ship.DockedTo) then
      Exit;
    if not Ship.RepairHullAtLocation then
    begin
      Ship.BuyEquipmentAtLocation(False);
      Ship.RestoreEssentialEquipment;
      VCall(Ship, $60);
      if Ship.DockedTo.InNormalSpace then
        Ship.OrderTakeoff
      else
        Ship.OrderNone(False);
    end;
    Exit;
  end;

  { -- Stage 5-7 ---------------------------------------------------------- }
  if not Ship.InNormalSpace then
    Exit;
  if (Pointer(GetPlayer) <> Pointer(Ship))
      and (((LongInt(Ship.Seed) + Galaxy.CurrentTurn) mod 53) = 0) then
    SimulateUnseenProgression(Ship);
  AutoApplyMicroModules(Ship);
  VCall(Ship, $64);
  if (VCall(Ship, $84) and $FF) <> 0 then
    RangerTryOfferRansomToPursuer(Ship);
  VCall(Ship, $20);                     { AssignWeaponTargetsInStar }
  CheckForPartnershipBreakup(Ship);
  TryRecruitWingman(Ship);
  if Ship.PartnerShip <> nil then
  begin
    Partner := TShip(Ship.PartnerShip);
    if PByte(PtrUInt(Ship) + $3B4)^ = 0 then    { not InFear }
    begin
      if ((Ship.OrderTarget = Pointer(Partner)) or (Ship.OrderTarget = Partner.OrderTarget))
          and (Ship.OrderAbsolute = 0)
          and ((Ship.OrderTarget = Pointer(Partner)) or not (Ship.Order in [0, 1])) then
      begin
        TryCollectBestFloatingItem(Ship, 0);
        if TryMirrorPartnerTravelOrders(Ship) then
          Exit;
      end;
    end
    else if (Ship.Order in [soLandK, soJumpK])
        and ((Ship.OrderTarget = Partner.OrderTarget) or (Ship.EstimateOrderTravelTurns < 4)) then
      Exit;
  end;
  if (Ship.EnemyShip <> nil)
      and (Ship.OrderTarget = Ship.EnemyShip)
      and (TShip(Ship.EnemyShip).CurrentPlanet <> nil)
      and (NextRandomUnitFloatX(Ship.RandomState) < 0.2) then
    Ship.OrderNone(False);
  VCall(Ship, $A0);                     { ProcessCombatDialogue }
  Ship.AfterburnerActive := 0;

  if PByte(PtrUInt(Ship) + $3B4)^ <> 0 then
  begin
    { -- Stage 8 (in fear) -------------------------------------------------- }
    if Ship.PartnerShip <> nil then
    begin
      Partner := TShip(Ship.PartnerShip);
      if Partner.CurrentStar = Ship.CurrentStar then
        SelectAlternateReachableDestination(Ship)
      else if (PByte(PtrUInt(Partner.CurrentStar) + $42)^ = 0 {sfCoalition})
          and (Partner.CurrentStar.CustomFaction = '') then
      begin
        if (Partner.Order = soJumpK)
            and EngineIsClass(Partner.OrderTarget, TStarClassRef)
            and (Partner.OrderTarget <> Pointer(Ship.CurrentStar))
            and (Partner.OrderTarget <> Pointer(Partner.CurrentStar))
            and (PByte(PtrUInt(Partner.OrderTarget) + $42)^ = 0)
            and (TStar(Partner.OrderTarget).CustomFaction = '') then
        begin
          OrderJump(Ship, Partner.OrderTarget, True);
          Exit;
        end;
        OrderJump(Ship, Partner.CurrentStar, True);
        Exit;
      end
      else
        SelectAlternateReachableDestination(Ship);
    end
    else
    begin
      SelectAlternateReachableDestination(Ship);
      if GetCarriedNodeCount(Ship) > 0 then
        TryOrderTravelToShipTypeLocation(Ship, 6);
      if (BlazerShip <> nil)
          and (BlazerShip.CurrentStar = Ship.CurrentStar)
          and BlazerShip.InNormalSpace
          and (PByte(PtrUInt(Ship) + $51D)^ < 40) then   { Aggression }
        NavigateToEscapePlanet(Ship, True);
      if (Ship.Order <> soLandK) and (Ship.Order <> soJumpK) then
        VCall(Ship, $70)                { EngageEnemyShip }
      else
      begin
        if (Ship.EstimateOrderTravelTurns > 4)
            and (Ship.EnemyShip <> nil)
            and (PPointer(PtrUInt(Ship.EnemyShip) + $430)^ = Pointer(Ship))
            and (PByte(PtrUInt(Ship.EnemyShip) + $10)^ in [1, 3])
            and (TShip(Ship.EnemyShip).EstimateOrderTravelTurns < 3)
            and (NextRandomUnitFloatX(Ship.RandomState) < 0.2)
            and (((LongInt(Ship.Seed) + Galaxy.CurrentTurn) mod 2) = 0) then
          if Ship.JettisonCargoGoodsTowardTargetValue(Max(200, ComputeScaledMiniMoney(Ship.OwnerId) div 2)) then
            NotifyFearCargoDrop(Ship, Ship.EnemyShip);
      end;
    end;
    if (Ship.Order = soLandK) or (Ship.Order = soJumpK) then
      VCall(Ship, $9C);                 { UpdateAfterburnerState }
  end
  else
  begin
    { -- Stage 9 (not in fear) --------------------------------------------- }
    if Ship.PartnerShip <> nil then
    begin
      Partner := TShip(Ship.PartnerShip);
      if (Partner.CurrentStar = Ship.CurrentStar)
          and (Partner.Order in [0, 1])
          and (Ship.OrderAbsolute = 0) then
        TryCollectBestFloatingItem(Ship, 2)
      else
        TryCollectBestFloatingItem(Ship, 0);
      if (Partner.CurrentStar = Ship.CurrentStar) and (Ship.OrderAbsolute = 0) then
      begin
        if (Partner.EnemyShip <> nil)
            and ((Partner.OrderTarget = Partner.EnemyShip)
                or (PPointer(PtrUInt(Partner.EnemyShip) + $430)^ = Pointer(Partner)))
            and ((not IsFemaleHumanPilot(Ship)) or (not IsFemaleHumanPilot(Partner.EnemyShip))) then
        begin
          Ship.EnemyShip := Partner.EnemyShip;
          VCall(Ship, $70);
        end
        else if (Ship.EnemyShip <> nil)
            and TShip(Ship.EnemyShip).InNormalSpace
            and EngineIsClass(Partner.OrderTarget, TShipClassRef)
            and (Partner.GetRelationLevelToShip(EngineAsClass(Partner.OrderTarget, TShipClassRef)) = 0)
            and (Partner.GetRelationLevelToShip(Ship.EnemyShip) = 0) then
          VCall(Ship, $70);
      end;
      if (Ship.Order = 6 {soFollowShip})
          and (Ship.OrderTarget <> Pointer(Partner))
          and (Ship.GetRelationLevelToShip(EngineAsClass(Ship.OrderTarget, TShipClassRef)) <> 0) then
        Ship.OrderNone(False);
      if (Ship.Order = soNoneK) and Ship.HasCargoGoods
          and (VCall(Ship, $40) > Ship.CargoFreeSpace) then
        SelectNearestReachableDestination(Ship);
      if Ship.Order = soNoneK then
        if (Ship.GetHull.Weight - VCall(Ship, $40) < GetCarriedItemWeight(Ship))
            or ((Ship.GetHullIntegrityPercent < 70) and HasHullDamageOrBrokenEquippedItems(Ship)) then
          SelectNearestReachableDestination(Ship);
      if (Ship.Order = soNoneK)
          and (PByte(PtrUInt(Ship) + $D8)^ <> 0)     { HasInactiveDirectEquipment }
          and (VCall(Ship, $40) > Ship.CargoFreeSpace) then
        SelectNearestReachableDestination(Ship);
      if (Ship.Order = soNoneK)
          or (Ship.OrderTarget = Pointer(Partner))
          or ((Ship.Order = soJumpK) and (Ship.OrderAbsolute = 0)) then
        TryMirrorPartnerTravelOrders(Ship);
      if (Ship.Order = soNoneK) and CanRefuel(Ship) then
        SelectNearestReachableDestination(Ship);
      if (Ship.Order = soNoneK) and (GetCarriedNodeCount(Ship) > 0) then
        TryOrderTravelToShipTypeLocation(Ship, 6);
      if (Ship.Order = soNoneK) and CanPromoteRank(Ship) then
        TryOrderTravelToShipTypeLocation(Ship, 8);
    end
    else
    begin
      if (not TryCollectBestFloatingItem(Ship, 50)) and (Ship.OrderAbsolute = 0) then
      begin
        VCall(Ship, $6C);
        VCall(Ship, $70);
      end;
      if (Ship.Order = soNoneK) and (GetCarriedNodeCount(Ship) > 0) then
        TryOrderTravelToShipTypeLocation(Ship, 6);
      if (Ship.Order = soNoneK) and CanPromoteRank(Ship) then
        TryOrderTravelToShipTypeLocation(Ship, 8);
      if (Ship.Order = soNoneK) and Ship.HasCargoGoods
          and (VCall(Ship, $40) > Ship.CargoFreeSpace) then
        if NeedsWealthCatchup(Ship) then
          OrderBestQueuedTradePlanet(Ship)
        else
          SelectNearestReachableDestination(Ship);
      if Ship.Order = soNoneK then
        if (Ship.GetHull.Weight - VCall(Ship, $40) < GetCarriedItemWeight(Ship))
            or HasHullDamageOrBrokenEquippedItems(Ship)
            or CanRefuel(Ship) then
          SelectNearestReachableDestination(Ship);
      if (Ship.Order = soNoneK)
          and (PByte(PtrUInt(Ship) + $D8)^ <> 0)
          and (VCall(Ship, $40) > Ship.CargoFreeSpace) then
        SelectNearestReachableDestination(Ship);
    end;
    if (Ship.Order = soNoneK) and (PByte(PtrUInt(Ship) + $3B4)^ = 0) then
      SelectIdleFreeFlightDestination(Ship, 0);
    if Ship.Order = soNoneK then
    begin
      Location := SelectBestTradePlanetFromQueue(Ship);
      if (Location = nil) and (Ship.GetHull.HullPoints < Ship.GetHull.Weight) then
        Location := SelectRandomPlanetFromQueue(Ship);
      if Location <> nil then
        if Pointer(Ship.CurrentStar) = PPointer(PtrUInt(Location) + $18)^ then
          OrderLanding(Ship, Location, False)
        else
          OrderJump(Ship, PPointer(PtrUInt(Location) + $18)^, False);
    end;
  end;
  if Ship.Order = soNoneK then
    NavigateToEscapePlanet(Ship, False);
  if Ship.Order = soNoneK then
    OrderRandomFreeFlightMove(Ship);
end;
procedure TRanger_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TRanger_NextDay_Full(TShip(SelfPtr)); end;

end.
