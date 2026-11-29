unit nd_kling;
{ ============================================================================
  nd_kling -- port of the engine function from the legacy NextDayEngine (source kling_nextday.inc).
  TKling.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior;

procedure TKling_NextDay_Full(Ship: TShip);
procedure TKling_NextDayLogic_Full(Ship: TShip);
procedure TKling_MiniBossNextDayLogic_Full(Ship: TShip);
procedure TKling_BlazerNextDayLogic_Full(Ship: TShip);
procedure TKling_KellerNextDayLogic_Full(Ship: TShip);
procedure TKling_TerronNextDayLogic_Full(Ship: TShip);
procedure TKling_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TKling_NextDay_Full(Ship: TShip);
var KlingType: Byte;
begin
  if ((LongInt(Ship.Seed) + Galaxy.CurrentTurn) mod 100) = 0 then
    KlingCalculateStrength(Ship);
  PByte(PtrUInt(Ship) + $4D9)^ := 0;                 { AuraEffectShownThisTurn }
  Ship.NextDay;                                       { inherited -> TShip.NextDay }
  KlingType := PByte(PtrUInt(Ship) + $4D0)^;
  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if (Ship.ScriptShip <> nil) and (KlingType <> 0 {ktBoss}) then
      Exit;
  end;
  if KlingType = 0 {ktBoss} then
  begin
    if Pointer(Ship) = Pointer(BlazerShip) then
      TKling_BlazerNextDayLogic_Full(Ship)
    else if Pointer(Ship) = Pointer(KellerShip) then
      TKling_KellerNextDayLogic_Full(Ship)
    else if Pointer(Ship) = Pointer(TerronShip) then
      TKling_TerronNextDayLogic_Full(Ship)
    else
      TKling_NextDayLogic_Full(Ship);
  end
  else if KlingType = 6 {ktBertor} then
    TKling_MiniBossNextDayLogic_Full(Ship)
  else
    TKling_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

{ aKling.pas:926-1049, disasm 0x5EA50C }
procedure TKling_NextDayLogic_Full(Ship: TShip);
var
  Leader: Pointer;
  Distance: Extended;
  Minimum: LongInt;
  X, Y: Single;
begin
  if Ship.CurrentPlanet <> nil then
  begin
    VCall(Ship, $60);                    { RepairBrokenEquipmentAtLocation }
    VCall(Ship, $48);                    { RefuelAtLocation }
    Ship.RefreshDerivedStats(True);
    Ship.OrderTakeoff;
    Exit;
  end
  else if ((BlazerShip <> nil) and (Ship.DockedTo = BlazerShip))
      or ((KellerShip <> nil) and (Ship.DockedTo = KellerShip)) then
  begin
    Ship.OrderTakeoff;
    Exit;
  end
  else if (TerronShip <> nil) and (Ship.DockedTo = TerronShip) then
  begin
    PByte(PtrUInt(Ship) + $460)^ := 1;   { DestroyQueued }
    Exit;
  end
  else if Ship.InNormalSpace then
  begin
    if KlingIsProgramActive(Ship, 11 {prgDisconnection}) then Exit;
    VCall(Ship, $20);                    { AssignWeaponTargetsInStar }
    if KlingIsProgramActive(Ship, 8 {prgInsanity}) then
    begin
      KlingMoveToRandomPatrolPoint(Ship);
      Exit;
    end;
    if (PByte(PtrUInt(Ship) + $4D1)^ = 2 {dsTerron})
        and (TerronShip <> nil)
        and (not HasIndependentScriptFaction(Ship))
        and (GalaxyTerronToStarTurn >= $40000000) then
    begin
      if Ship.CurrentStar <> TerronShip.CurrentStar then
        OrderJump(Ship, TerronShip.CurrentStar, False)
      else
        OrderLanding(Ship, TerronShip, False);
    end
    else
    begin
      if (Ship.Order = 6 {soFollowShip})
          and (Ship.OrderTarget <> nil)
          and EngineIsClass(Ship.OrderTarget, TShipClassRef)
          and (Ship.OrderTarget <> Ship.EnemyShip)
          and not (TShip(Ship.OrderTarget).Order in [1 {soMove}, 3 {soJump}]) then
        Ship.OrderNone(False);
      if (Ship.PartnerShip <> nil)
          and (TShip(Ship.PartnerShip).CurrentStar <> Ship.CurrentStar) then
        OrderJump(Ship, TShip(Ship.PartnerShip).CurrentStar, True)
      else if (Ship.PartnerShip <> nil)
          and TShip(Ship.PartnerShip).InNormalSpace
          and (TShip(Ship.PartnerShip).Order = 3 {soJump})
          and (TShip(Ship.PartnerShip).EstimateOrderTravelTurns <= 3) then
        nd_order_follow_ship(Ship, Ship.PartnerShip, 0, 1)
      else if ((Ship.OrderAbsolute = 0) or (not EngineIsClass(Ship.OrderTarget, TShipClassRef)))
          and ((not EngineIsClass(Ship.OrderTarget, TStarClassRef))
              or (Ship.EstimateOrderTravelTurns >= 3)) then
      begin
        VCall(Ship, $6C);                { SelectEnemyShipInStar }
        VCall(Ship, $70);                { EngageEnemyShip }
        VCall(Ship, $9C);                { UpdateAfterburnerState }
        if (Ship.Order = soNoneK) and HasHullDamageOrBrokenEquippedItems(Ship) then
          KlingLandOnRandomFriendlyPlanet(Ship, False);
        if (Ship.Order = soNoneK)
            and (Ship.CurrentStar.Id = Galaxy.KellerResearchTargetStarId)
            and (KellerShip <> nil)
            and (RandRangeState(0, 99, @Ship.RandomState) < 20)
            and (not HasIndependentScriptFaction(Ship)) then
          KlingLandOnRandomFriendlyPlanet(Ship, False);
        if (Ship.Order = soNoneK)
            and (KellerShip <> nil)
            and (Ship.CurrentStar = KellerShip.CurrentStar)
            and KellerShip.InNormalSpace
            and (RandRangeState(0, 99, @Ship.RandomState) < 20) then
          Ship.OrderMove(Pointer(PtrUInt(KellerShip) + $14), False);
        if Ship.Order in [soNoneK..1 {soMove}] then
        begin
          Leader := KlingSelectBertorLeader(Ship);
          if Leader <> nil then
          begin
            X := PSingle(PtrUInt(Leader) + $14)^;
            Y := PSingle(PtrUInt(Leader) + $18)^;
            Distance := Sqrt(Extended(X) * Extended(X) + Extended(Y) * Extended(Y));
            if 8 * PLongInt(PtrUInt(Leader) + $C4)^ < 2 * Ship.Speed then
              Minimum := 8 * PLongInt(PtrUInt(Leader) + $C4)^
            else
              Minimum := 2 * Ship.Speed;
            if Distance > Minimum then
              nd_order_follow_ship(Ship, Leader, 1, 0);
          end;
        end;
        if Ship.Order = soNoneK then
          KlingMoveToRandomPatrolPoint(Ship);
      end;
    end;
  end;
end;

{ aKling.pas:1057-1148, disasm 0x5EABD0 }
procedure TKling_MiniBossNextDayLogic_Full(Ship: TShip);
var Modulus: Int64;
begin
  if Ship.CurrentPlanet <> nil then
  begin
    VCall(Ship, $60);
    VCall(Ship, $48);
    Ship.RefreshDerivedStats(True);
    Ship.OrderTakeoff;
    Exit;
  end
  else if (TerronShip <> nil) and (Ship.DockedTo = TerronShip) then
  begin
    PByte(PtrUInt(Ship) + $460)^ := 1;
    Exit;
  end
  else if Ship.DockedTo <> nil then
  begin
    Ship.OrderTakeoff;
    Exit;
  end;
  if not Ship.InNormalSpace then
    Exit;
  VCall(Ship, $20);
  if (PByte(PtrUInt(Ship) + $4D1)^ = 2 {dsTerron})
      and (TerronShip <> nil)
      and (GalaxyTerronToStarTurn >= $40000000) then
  begin
    if Ship.CurrentStar <> TerronShip.CurrentStar then
      OrderJump(Ship, TerronShip.CurrentStar, False)
    else
      OrderLanding(Ship, TerronShip, False);
    Exit;
  end;
  if ((Ship.OrderAbsolute <> 0) and EngineIsClass(Ship.OrderTarget, TShipClassRef))
      or (EngineIsClass(Ship.OrderTarget, TStarClassRef) and (Ship.EstimateOrderTravelTurns < 3)) then
    Exit;
  VCall(Ship, $6C);
  VCall(Ship, $70);
  if (Ship.Order = soNoneK) and HasHullDamageOrBrokenEquippedItems(Ship) then
    KlingLandOnRandomFriendlyPlanet(Ship, False);
  if (Ship.Order = soNoneK)
      and (Ship.CurrentStar.Id = Galaxy.KellerResearchTargetStarId)
      and (KellerShip <> nil)
      and (RandRangeState(0, 99, @Ship.RandomState) < 20) then
    KlingLandOnRandomFriendlyPlanet(Ship, False);
  if (Ship.Order = soNoneK)
      and (KellerShip <> nil)
      and (Ship.CurrentStar = KellerShip.CurrentStar)
      and KellerShip.InNormalSpace
      and (RandRangeState(0, 99, @Ship.RandomState) < 20) then
    Ship.OrderMove(Pointer(PtrUInt(KellerShip) + $14), False);
  if (Ship.Order in [soNoneK..1 {soMove}])
      and ((Ship.CurrentStar.Id <> Galaxy.KellerResearchTargetStarId) or (KellerShip = nil)) then
  begin
    Modulus := 200 - 20 * Round(GalaxyGetEffectiveDifficultyLevel / 8);
    if Int64(Galaxy.CurrentTurn + LongInt(Ship.Seed)) mod Modulus = 0 then
      KlingRelocateBertorWithinConstellation(Ship);
  end;
  if Ship.Order = soNoneK then
    KlingMoveToRandomPatrolPoint(Ship);
  if Ship.Order <> soJumpK then
    if KlingSpawnEscortShips(Ship, 7 {ktKlig}, 5) > 0 then
      Ship.OrderNone(False);
end;

{ aKling.pas:1150-1215, disasm 0x5EB140 }
procedure TKling_BlazerNextDayLogic_Full(Ship: TShip);
var Modulus: Int64;
begin
  if Ship.CurrentStar.ShipTypeCounts[0 {stKling}] = Ship.CurrentStar.Ships.Count then
  begin
    VCall(Ship, $60);
    Ship.GetHull.HullPoints := Ship.GetHull.Weight;
    VCall(Ship, $48);
    Ship.RefreshDerivedStats(True);
  end
  else if GetPlayer.CurrentStar <> Ship.CurrentStar then
  begin
    VCall(Ship, $60);
    Ship.GetHull.HullPoints := Max(Ship.GetHull.HullPoints, Ship.GetHull.Weight div 4);
    VCall(Ship, $48);
  end;
  if Ship.InNormalSpace then
  begin
    if GalaxyBlazerLandingPlanetId > 0 then
      OrderLanding(Ship, GalaxyIdToPlanet(GalaxyBlazerLandingPlanetId), False)
    else
    begin
      KlingCoordinateSeriesInvasions(Ship, 0 {dsBlazer});
      if Ship.OrderAbsolute = 0 then
      begin
        if Ship.DaysSincePlayerSeen > 3 then
        begin
          Modulus := 10 - Round(GalaxyGetEffectiveDifficultyLevel / 8);
          if (Int64(Galaxy.CurrentTurn + LongInt(Ship.Seed)) mod Modulus = 0)
              and (Ship.CurrentStar.ShipTypeCounts[0 {stKling}] >= 1) then
            KlingRetreatToReinforcedStar(Ship);
        end;
        if Ship.Order = soNoneK then
          KlingMoveToRandomPatrolPoint(Ship);
      end;
      VCall(Ship, $20);                  { AssignWeaponTargetsInStar }
      if (not KlingRetreatIfHullCritical(Ship))
          and (GetPlayer.CurrentStar = Ship.CurrentStar) then
      begin
        VCall(Ship, $6C);
        VCall(Ship, $70);
      end;
    end;
  end;
end;

{ aKling.pas:1217-1278, disasm 0x5EB568 }
procedure TKling_KellerNextDayLogic_Full(Ship: TShip);
var
  IntervalBonus: LongInt;
  Hole: Pointer;
  Trigger: Boolean;
  P: TShip;
begin
  VCall(Ship, $60);
  VCall(Ship, $48);
  if GetPlayer.CurrentStar <> Ship.CurrentStar then
    Ship.GetHull.HullPoints := Max(Ship.GetHull.HullPoints, Ship.GetHull.Weight div 2);
  KlingSelectKellerMission(Ship);
  KlingSelectKellerReinforcementMission(Ship);
  if Ship.InNormalSpace then
  begin
    KlingCoordinateSeriesInvasions(Ship, 1 {dsKeller});
    if (Galaxy.CountFactionStars(1 {sfDominators}) < 2)
        and (GetPlayer <> nil)
        and (GetPlayer.IsOutsideStarSpace or (GetPlayer.CurrentStar <> Ship.CurrentStar)) then
      IntervalBonus := 30
    else
      IntervalBonus := 1;
    P := GetPlayer;
    Trigger :=
        ((Galaxy.KellerResearchTargetStarId <> 0)
            and (Galaxy.KellerResearchTargetStarId <> Ship.CurrentStar.Id))
        or ((Galaxy.CurrentTurn mod GalaxyScaleIntByTechLevel(5, IntervalBonus + 30)) = 0)
        or (Ship.GetHull.HullPoints < 1300)
        or ((P <> nil)
            and ((P.CurrentStar = Ship.CurrentStar) or (P.OrderTarget = Pointer(Ship.CurrentStar)))
            and (Galaxy.TechLevel < 7)
            and (Galaxy.GetFactionControlPercent(0 {sfCoalition}) < 70));
    if Trigger then
    begin
      Hole := Galaxy.FindHoleInStarByKind(Ship.CurrentStar, 4);
      if Hole <> nil then
        if ((PLongInt(PtrUInt(Hole) + $20)^ + 3 <= Galaxy.CurrentTurn)
                and ((Galaxy.KellerResearchTargetStarId = 0) or (Ship.GetHull.HullPoints < 700)))
            or ((Galaxy.KellerResearchTargetStarId <> 0)
                and (Galaxy.KellerResearchTargetStarId <> Ship.CurrentStar.Id)) then
        begin
          OrderJumpHole(Ship, Hole, False);
          Galaxy.KellerMissionState := 4;
        end;
    end;
    if Ship.Order = soNoneK then
      KlingMoveNearKellerMissionHole(Ship);
    VCall(Ship, $20);
  end;
end;

{ aKling.pas:1280-1315, disasm 0x5EB9F0 }
procedure TKling_TerronNextDayLogic_Full(Ship: TShip);
var Pt: array[0..1] of Single;
begin
  VCall(Ship, $60);
  VCall(Ship, $48);
  if GetPlayer.CurrentStar <> Ship.CurrentStar then
    Ship.GetHull.HullPoints := Max(Ship.GetHull.HullPoints, Ship.GetHull.Weight div 4);
  if Ship.InNormalSpace then
  begin
    if GalaxyTerronToStarTurn > 0 then
    begin
      Pt[0] := -100; Pt[1] := -100;
      Ship.OrderMove(@Pt[0], False);
    end
    else
    begin
      KlingCoordinateSeriesInvasions(Ship, 2 {dsTerron});
      Pt[0] := 0; Pt[1] := 0;
      Ship.OrderMove(@Pt[0], False);
      if GalaxyTerronWeaponLockTurn = 0 then
        VCall(Ship, $20);
      if GetPlayer.CurrentStar = Ship.CurrentStar then
        VCall(Ship, $6C);
    end;
  end;
end;
procedure TKling_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TKling_NextDay_Full(TShip(SelfPtr)); end;

end.
