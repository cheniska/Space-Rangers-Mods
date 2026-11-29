unit nd_pirate;
{ ============================================================================
  nd_pirate -- port of the engine function from the legacy NextDayEngine (source pirate_nextday.inc).
  TPirate.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship;

{ ============================================================================
  TPirate.NextDay + TPirate.NextDayLogic -- aPirate.pas:360-681, transcribed
  from GAMESOURCE. Call sequence verified against a FULL disasm of both
  functions (TPirate.NextDay=0x50D718, TPirate.NextDayLogic=0x50D938, 910
  instructions), matched positionally against the source's own Stage:=N
  markers -- every Stage transition in the disasm lines up 1:1 with the
  source. See kr_engine.pas's "TPirate.NextDay / NextDayLogic support"
  block for every trampoline's address/ABI, and
  [[fpc_reimpl_pilot_ship_subclass_nextday]] memory for the discovery trail
  (several IDA names for these helpers turned out to be generic/wrong --
  trusted position + field-offset evidence over the label, same discipline
  as the rest of this project).

  Deliberate deviation (same as every other port here): the outer
  try/except that re-raises "Error in procedure TPirate.NextDay/NextDayLogic
  ... label = N" is not reproduced.
  ============================================================================ }
const
  soMoveK2 = 1;
procedure TPirate_NextDay_Full(Ship: TShip);
procedure TPirate_NextDayLogic_Full(Ship: TShip);
procedure TPirate_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TPirate_NextDay_Full(Ship: TShip);
begin
  TNormalShip_NextDay_Full(Ship);   { inherited NextDay }

  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
    begin
      if PrisonTermRemaining(Ship) > 0 then
        PirateProcessImprisonment(Ship);
      Exit;
    end;
  end;

  TPirate_NextDayLogic_Full(Ship);

  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

procedure TPirate_NextDayLogic_Full(Ship: TShip);
var
  ClanShip: Boolean;
  Planet: Pointer;
  Station, LoopShip: Pointer;
  I, Count: LongInt;
  Collecting: Boolean;
begin
  ClanShip := (PirateType(Ship) <> 0) and (Ship.OwnerId = 7 {oiPirate});

  if Ship.CurrentPlanet <> nil then
  begin
    { -- Stage 1 (aPirate.pas:400-406) -------------------------------------- }
    if (not (PByte(PtrUInt(Ship.CurrentPlanet) + $74)^ in [0..4, 7]) {oiMaloc..oiGaal,oiPirate}
          )
        or (ClanShip
            and not OwnerInPirateClanMask(PByte(PtrUInt(Ship.CurrentPlanet) + $74)^)) then
    begin
      Ship.OrderTakeoff;
      Exit;
    end;
    { -- Stage 2-4 (aPirate.pas:407-428) ------------------------------------- }
    if not ClanShip then
      if PirateProcessImprisonment(Ship) then
        Exit;
    PPointer(PtrUInt(Ship) + $4D0)^ := Ship.CurrentPlanet;  { LastDockedPlanet }
    VCall(Ship, $60);           { RepairBrokenEquipmentAtLocation (virtual) }
    Ship.AutoEquipInventory;
    OptimizeInventory(Ship);
    PirateSellAllCargoGoods(Ship);
    VCall(Ship, $48);           { RefuelAtLocation (virtual) }
    Ship.ReloadWeaponAmmo;
    if Ship.RepairHullAtLocation then
      Exit;
    Ship.BuyEquipmentAtLocation(False);
    Ship.RestoreEssentialEquipment;
    ProcessUnseenProgression(Ship);
    Ship.TrainSkillsAutomatically;
    Ship.OrderTakeoff;
    Exit;
  end;

  if Ship.DockedTo <> nil then
  begin
    { -- Stage 5 (aPirate.pas:434-441) --------------------------------------- }
    if not (PByte(PtrUInt(Ship.DockedTo) + $10)^ in [6..13]) then
    begin
      if Ship.DockedTo.InNormalSpace then
        Ship.OrderTakeoff
      else
        Ship.OrderNone(False);
      Exit;
    end;
    { -- Stage 6-7 (aPirate.pas:443-472) -------------------------------------- }
    Ship.SynchronizeDockedLocation;
    VCall(Ship, $60);
    Ship.AutoEquipInventory;
    OptimizeInventory(Ship);
    PirateSellAllCargoGoods(Ship);
    VCall(Ship, $48);
    Ship.ReloadWeaponAmmo;
    Ship.TrainSkillsAutomatically;
    if Ship.RepairHullAtLocation and not ClanShip then
      Exit;
    Ship.BuyEquipmentAtLocation(False);
    Ship.RestoreEssentialEquipment;
    ProcessUnseenProgression(Ship);
    Ship.TrainSkillsAutomatically;
    if Ship.DockedTo.InNormalSpace
        and ((PPointer(PtrUInt(Ship.DockedTo) + $558)^ = nil)
            or (PPointer(PtrUInt(Ship.DockedTo) + $558)^ = Pointer(Ship.CurrentStar))) then
      Ship.OrderTakeoff
    else
    begin
      if ((PPointer(PtrUInt(Ship.DockedTo) + $558)^ = nil)
              or (StarDominion(PPointer(PtrUInt(Ship.DockedTo) + $558)^) <> Pointer(Ship.DockedTo)))
          and ((Ship.OrderTarget = nil)
              or (not EngineIsClass(Ship.OrderTarget, TStarClassRef))
              or (StarDominion(Ship.OrderTarget) <> Pointer(Ship.DockedTo))) then
        SetRaidPressure(Ship, 0.05 + RaidPressure(Ship));
      Ship.OrderNone(False);
    end;
    Exit;
  end;

  if Ship.InNormalSpace then
  begin
    { -- Stage 8-9 (aPirate.pas:479-486) -------------------------------------- }
    AutoApplyMicroModules(Ship);
    VCall(Ship, $64);           { BuildReachablePlanetQueue (virtual) }
    if (VCall(Ship, $84) and $FF) <> 0 then   { RecomputeFearState (virtual, Boolean) }
      PirateTryOfferRansomToPursuer(Ship);
    VCall(Ship, $A0);           { ProcessCombatDialogue (virtual) }
    VCall(Ship, $20);           { AssignWeaponTargetsInStar (virtual) }
    ReviewPartnership(Ship);
    Ship.AfterburnerActive := 0;
    if ClanShip then
    begin
      { -- Stage 10 -------------------------------------------------------- }
      VCall(Ship, $6C);         { SelectEnemyShipInStar }
      VCall(Ship, $70);         { EngageEnemyShip }
      VCall(Ship, $84);         { RecomputeFearState (result discarded) }
    end;
    { -- Stage 11 (aPirate.pas:496) ------------------------------------------ }
    if TryRetreatFromSystem(Ship) then
      Exit;
    if (PByte(PtrUInt(Ship) + $3B4)^ <> 0) {InFear}
        and ((PByte(PtrUInt(Ship.CurrentStar) + $42)^ = 2 {sfPirates}) or not ClanShip) then
    begin
      { -- Stage 12-14 (aPirate.pas:501-552) ------------------------------- }
      if not (Ship.Order in [soLandK, soJumpK]) and (Ship.OrderAbsolute = 0) then
      begin
        if ClanShip then
        begin
          Planet := SelectNearestQueuedPlanet(Ship);
          if (Planet <> nil) and (PPointer(PtrUInt(Planet) + $18)^ = Pointer(Ship.CurrentStar)) then
            OrderLanding(Ship, Planet, True)
          else
          begin
            Station := FindNearestDockableStation(Ship, NonTargetableStationMaskPirates);
            if Station <> nil then
              OrderLanding(Ship, Station, True)
            else
              VCall(Ship, $70);   { EngageEnemyShip }
          end;
        end
        else
        begin
          if NextRandomUnitFloatX(Ship.RandomState) > 0.8 then
            TryDockAtStation(Ship, $3FC0 {[6..13]});
          if Ship.Order <> soLandK then
          begin
            if NextRandomUnitFloatX(Ship.RandomState) > 0.66 then
              NavigateToEscapePlanet(Ship, True)
            else
              NavigateToQueuedPlanet(Ship, True);
          end;
          if (Ship.Order in [soLandK, soJumpK])
              and (Ship.EstimateOrderTravelTurns > 4)
              and (Ship.EnemyShip <> nil)
              and (PPointer(PtrUInt(Ship.EnemyShip) + $430)^ = Pointer(Ship))
              and (PByte(PtrUInt(Ship.EnemyShip) + $10)^ in [1 {stRanger}, 3 {stPirate}])
              and (TShip(Ship.EnemyShip).EstimateOrderTravelTurns < 3)
              and (NextRandomUnitFloatX(Ship.RandomState) < 0.2)
              and (((LongInt(Ship.Seed) + Galaxy.CurrentTurn) mod 2) = 0) then
            if Ship.JettisonCargoGoodsTowardTargetValue(Max(200, ComputeScaledMiniMoney(Ship.OwnerId))) then
              NotifyFearCargoDrop(Ship, Ship.EnemyShip);
        end;
      end;
      if Ship.Order in [soLandK, soJumpK] then
        VCall(Ship, $9C)          { UpdateAfterburnerState (virtual) }
      else if ClanShip then
        VCall(Ship, $70)          { EngageEnemyShip }
      else if Ship.Order = soNoneK then
      begin
        VCall(Ship, $6C);
        VCall(Ship, $70);
      end;
    end
    else
    begin
      { -- Stage 15-20 (aPirate.pas:556-595) -------------------------------- }
      QueueItemsWithinPickupRange(Ship);
      if Ship.PartnerShip <> nil then
      begin
        if Ship.OrderAbsolute = 0 then
        begin
          if TryMirrorPartnerTravelOrders(Ship) then
            Exit;
        end
        else
          Exit;
      end;
      if not ClanShip then
      begin
        Collecting := TryCollectBestFloatingItem(Ship, 50);
        if not Collecting and (VCall(Ship, $40) > Ship.CargoFreeSpace) then
          if NextRandomUnitFloatX(Ship.RandomState) > 0.8 then
            TryDockAtStation(Ship, $3FC0 {[6..13]})
          else
            NavigateToQueuedPlanet(Ship, True);
        if (Ship.EnemyShip <> nil)
            and (Ship.OrderTarget = Ship.EnemyShip)
            and (TShip(Ship.EnemyShip).CurrentPlanet <> nil)
            and (NextRandomUnitFloatX(Ship.RandomState) < 0.2) then
          Ship.OrderNone(False);
        if (Ship.OrderAbsolute = 0) and not Collecting then
        begin
          VCall(Ship, $6C);
          VCall(Ship, $70);
          if (Ship.Order = soNoneK) and (PByte(PtrUInt(Ship) + $3B4)^ = 0) {not InFear} then
            TryJumpToNearbyBattle(Ship, 0);
          if Ship.Order = soNoneK then
            NavigateToServicePlanet(Ship, False);
        end;
      end;
    end;
    { -- Stage 21-24 (aPirate.pas:597-625) ------------------------------------ }
    if ClanShip then
    begin
      if (Ship.Order = soNoneK) and HasHullDamageOrBrokenEquippedItems(Ship) then
        NavigateToServicePlanet(Ship, False);
      if (Ship.Order = soNoneK)
          and not TryCollectBestFloatingItem(Ship, 50)
          and ((VCall(Ship, $40) > Ship.CargoFreeSpace)
              or (RandRangeState(1, 10, @Ship.RandomState) <= 2)) then
        NavigateToQueuedPlanet(Ship, True);
      if (Ship.Order = soMoveK2)
          and (Ship.PickupTargets = nil)
          and (RandRangeState(1, 10, @Ship.RandomState) <= 3) then
        TryCollectBestFloatingItem(Ship, 50);
      if (Ship.Order = soNoneK) and (RandRangeState(1, 10, @Ship.RandomState) <= 2) then
      begin
        Station := FindNearestDockableStation(Ship, NonTargetableStationMaskPirates);
        if Station <> nil then
          OrderLanding(Ship, Station, True);
      end;
      if Ship.Order = soNoneK then
        SelectIncidentalEnemy(Ship);
    end;
    { -- Stage 25-26 (aPirate.pas:627-653) ------------------------------------ }
    if (StarDominion(Ship.CurrentStar) <> nil)
        and ((VCall1(StarDominion(Ship.CurrentStar), $C8, LongInt(Ship)) and $FF) <> 0) {CanDock(Self)}
        and (PPointer(PtrUInt(StarDominion(Ship.CurrentStar)) + $558)^ <> nil)
        and (PByte(PtrUInt(Ship.CurrentStar) + $48)^ = 0) {Battle} then
    begin
      Count := 0;
      for I := 0 to Ship.CurrentStar.Ships.Count - 1 do
      begin
        LoopShip := Ship.CurrentStar.Ships[I];
        if (PByte(PtrUInt(LoopShip) + $459)^ = 0) {not InHyperspace}
            and EngineIsClass(LoopShip, TPirateClassRef)
            and (PByte(PtrUInt(LoopShip) + $11)^ = 7) {OwnerId=oiPirate}
            and (PPointer(PtrUInt(LoopShip) + $3FC)^ = nil) {PartnerShip=nil}
            and (not TShip(LoopShip).HasScriptControl)
            and (LoopShip <> Pointer(Ship))
            and (PPointer(PtrUInt(LoopShip) + $20)^ <> StarDominion(Ship.CurrentStar)) then
          Inc(Count);
      end;
      if Count >= 3 then
      begin
        OrderLanding(Ship, StarDominion(Ship.CurrentStar), False);
        if Galaxy.CurrentTurn + Ship.EstimateOrderTravelTurns + 1
            > PLongInt(PtrUInt(StarDominion(Ship.CurrentStar)) + $55C)^ then {FlyDate}
          VCall(Ship, $9C);      { UpdateAfterburnerState }
      end;
    end;
    { -- Stage 27 (aPirate.pas:655-667) ---------------------------------------- }
    if (StarDominion(Ship.CurrentStar) <> nil)
        and TShip(StarDominion(Ship.CurrentStar)).InNormalSpace
        and (Ship.Order in [soNoneK, soMoveK2]) then
      for I := 0 to Ship.CurrentStar.Ships.Count - 1 do
      begin
        LoopShip := Ship.CurrentStar.Ships[I];
        if PByte(PtrUInt(LoopShip) + $459)^ <> 0 {InHyperspace} then
          if PByte(PtrUInt(LoopShip) + $445)^ <> 0 {AbductedByPirateClan} then
          begin
            Ship.OrderMove(Pointer(PtrUInt(StarDominion(Ship.CurrentStar)) + $14), False);
            Break;
          end;
      end;
    { -- Stage 28 (aPirate.pas:669-674) ---------------------------------------- }
    if Ship.Order = soNoneK then
      if ClanShip then
        MoveToRandomPlanetOrbit(Ship)
      else
        OrderRandomFreeFlightMove(Ship);
    Exit;
  end;
end;

{ Per-subclass ship ports (see [[fpc_reimpl_pilot_ship_subclass_nextday]]) }
procedure TPirate_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TPirate_NextDay_Full(TShip(SelfPtr)); end;

end.
