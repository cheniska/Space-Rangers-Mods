unit nd_transport;
{ ============================================================================
  nd_transport -- port of the engine function from the legacy NextDayEngine (source transport_nextday.inc).
  TTransport.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger;

procedure TTransport_NextDay_Full(Ship: TShip);
procedure TTransport_NextDayLogic_Full(Ship: TShip);
procedure TTransport_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TTransport_NextDay_Full(Ship: TShip);
begin
  TNormalShip_NextDay_Full(Ship);   { inherited NextDay }

  if TransportTradeExperience(Ship) > 0 then
  begin
    if Ship.IsHealthEffectActive(22) then
      Ship.GainExperience(Round(TransportTradeExperience(Ship) * 1.5), 4)
    else
      Ship.GainExperience(TransportTradeExperience(Ship), 4);
    PLongInt(PtrUInt(Ship) + $398)^ := 0;
  end;
  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
      Exit;
  end;
  TTransport_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

procedure TTransport_NextDayLogic_Full(Ship: TShip);
var
  Planet: Pointer;
  Dest: array[0..1] of Single;
  TransportType: Byte;
begin
  if Ship.CurrentPlanet <> nil then
  begin
    if PByte(PtrUInt(Ship.CurrentPlanet) + $74)^ in [0..4, 7] then
    begin
      VCall(Ship, $60);                 { RepairBrokenEquipmentAtLocation }
      Ship.AutoEquipInventory;
      OptimizeInventory(Ship);
      VCall(Ship, $48);                 { RefuelAtLocation }
      Ship.ReloadWeaponAmmo;
      if Ship.RepairHullAtLocation then
        Exit;
      TransportProcessTrading(Ship);
      Ship.BuyEquipmentAtLocation(False);
      Ship.RestoreEssentialEquipment;
      TransportOnLandingQuestBonus(Ship);   { ProcessUnseenProgression }
      Ship.TrainSkillsAutomatically;
      TransportType := PByte(PtrUInt(Ship) + $510)^;
      if TransportType = 1 {ttLiner} then
        Ship.SetMoney(Ship.Money
            + ComputeScaledMiniMoney(PByte(PtrUInt(Ship.CurrentPlanet) + $74)^));
      if TransportType = 2 {ttDiplomat} then
        Ship.SetMoney(Ship.Money
            + ((LongWord(ShipGetEffectiveSkillLevel(Ship, 4 {psCharisma})) + 1) shr 1)
              * ComputeScaledMiniMoney(PByte(PtrUInt(Ship.CurrentPlanet) + $74)^));
    end;
    Ship.OrderTakeoff;
  end
  else if Ship.DockedTo <> nil then
  begin
    if Ship.DockedTo.InNormalSpace then
      Ship.OrderTakeoff
    else
      Ship.OrderNone(False);
  end
  else if Ship.InNormalSpace then
  begin
    VCall(Ship, $64);                   { BuildReachablePlanetQueue }
    if (VCall(Ship, $84) and $FF) <> 0 then
      TransportTryOfferRansomToPursuer(Ship);
    VCall(Ship, $A0);                   { ProcessCombatDialogue }
    VCall(Ship, $20);                   { AssignWeaponTargetsInStar }
    if PByte(PtrUInt(Ship) + $3B4)^ = 0 then
    begin
      VCall(Ship, $6C);
      VCall(Ship, $70);
    end
    else
    begin
      if (Ship.Order <> soLandK) and (Ship.Order <> soJumpK) then
        NavigateToEscapePlanet(Ship, True);
      if (Ship.Order in [soLandK, soJumpK])
          and (Ship.EstimateOrderTravelTurns > 4)
          and (Ship.EnemyShip <> nil)
          and (PPointer(PtrUInt(Ship.EnemyShip) + $430)^ = Pointer(Ship))
          and (PByte(PtrUInt(Ship.EnemyShip) + $10)^ in [1, 3])
          and (TShip(Ship.EnemyShip).EstimateOrderTravelTurns < 3)
          and (NextRandomUnitFloatX(Ship.RandomState) < 0.2)
          and (((LongInt(Ship.Seed) + Galaxy.CurrentTurn) mod 2) = 0) then
        if Ship.JettisonCargoGoodsTowardTargetValue(Max(200, ComputeScaledMiniMoney(Ship.OwnerId) div 2)) then
          NotifyFearCargoDrop(Ship, Ship.EnemyShip);
    end;
    if Ship.Order = soNoneK then
    begin
      Planet := TransportSelectRepairOrTradePlanet(Ship);
      if Planet = nil then
      begin
        Dest[0] := RandRangeState(-2000, 2000, @Ship.RandomState);
        Dest[1] := RandRangeState(-2000, 2000, @Ship.RandomState);
        Ship.OrderMove(@Dest[0], False);
      end
      else if Pointer(Ship.CurrentStar) = PPointer(PtrUInt(Planet) + $18)^ then
        OrderLanding(Ship, Planet, False)
      else
        OrderJump(Ship, PPointer(PtrUInt(Planet) + $18)^, False);
    end;
  end;
end;
procedure TTransport_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TTransport_NextDay_Full(TShip(SelfPtr)); end;

end.
