unit nd_ship;
{ ============================================================================
  nd_ship -- port of the engine function from the legacy NextDayEngine (source ship_nextday.inc).
  TShip.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy;

{ ============================================================================
  TShip.NextDay  --  aShip.pas:2466-2696, transcribed from the engine source;
  every callee / global / field was cross-checked against the live IDB
  disasm of 0x74E3E8 (build 2026-08-25). Stage numbers = source checkpoints.

  Deliberate deviation (see galaxy_nextday.inc): the outer try/except that
  logs the exception and re-raises "Error in procedure TShip.NextDay <name>
  label = N" is not reproduced (a Delphi exception cannot be caught by an FPC
  try/except).

  Floating-point fidelity: the engine does all of these expressions on the x87
  stack in Extended, rounding to Double only when the value is pushed as a
  Double argument. The port therefore keeps RNG results as Extended, uses the
  exe's own Extended literals (Ext01/Ext03) and the Single 0.5 / WearFactor
  operands exactly as the binary does.
  ============================================================================ }
const
  soNoneK = 0; soMoveK = 1; soLandK = 2; soJumpK = 3; soTakeoffK = 5; soFollowShipK = 6;
  stRangerK = 1;
  rlHostileK = 0;
  screenPlanetQuestK = 7;
  sskAfterburnerK = 9;
  t_ArtefactFuelK = 11;
  t_ArtefactPowerK = 13;
  t_ArtefactNanoK = 17;
  prgShipwreckK = 6;
  prgWeaponBlockingK = 7;
  prgShockK = 9;

{ Stage 9 "engine has no power for the jump" bubble. Kept out of NextDay so the
  hot path has no managed (WideString) locals, i.e. no implicit try/finally frame. }
type
  TShipNd = class helper for TShip
    procedure NextDay;
  end;

procedure ShipNoPowerJumpBubble(Ship: TShip; TargetStar: Pointer);
procedure TShip_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation

procedure ShipNoPowerJumpBubble(Ship: TShip; TargetStar: Pointer);
var
  Msg, Tmp, ColorTag, Token: WideString;
  Bubble: Pointer;
begin
  Tmp := LocalizedText('Items.Engine.NoPowerJump');
  ColorTag := '<color=255,240,100>';
  Token := '<Star>';
  Msg := '';
  { Replacement = TStar.Name (@+0x10): pass the engine's BSTR as-is, never
    through a WideString hard-cast (FPC would free it). }
  nd_format_text1(Pointer(Tmp), Pointer(ColorTag), Pointer(Token),
      PPointer(PtrUInt(TargetStar) + $10)^, @Msg);
  Bubble := AddOrUpdatePlayerBubble(8, Galaxy.CurrentTurn, Msg, '');
  PLongInt(PtrUInt(Bubble) + $24)^ := Ship.Id;   { .Targets[0].ShipId }
end;

procedure TShip_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TShip(SelfPtr).NextDay;
end;

procedure TShipNd.NextDay;
var
  I: LongInt;
  WearFactor: Single;
  Portion: Double;
  Kling, TargetStar: Pointer;
  Amount: LongInt;
begin
  TraceStageShip := 0;
  if EnemyShip = Pointer(Self) then
    EnemyShip := nil;
  if Order = soFollowShipK then
    if GetRelationLevelToShip(OrderTarget) > rlHostileK then
      if PartnerShip <> OrderTarget then
        if (not EngineIsClass(Self, TTranclucatorClassRef))
            or (PPointer(PtrUInt(EngineAsClass(Self, TTranclucatorClassRef)) + $4D8)^ <> OrderTarget) then
          if (Pointer(GetPlayer) <> Pointer(Self)) and (not HasScriptControl) then
            OrderNone(False);
  TraceStageShip := 1;
  CancelInvalidTravelOrder;
  if (InHyperspace <> 0) or (CurrentPlanet <> nil) then
    TruceShip := nil;
  if not InNormalSpace then
  begin
    ClearCombatStatusEffects;
    ClearRecentlyDroppedItems;
  end;
  RefreshTechKnowledgeAtLocation;
  TraceStageShip := 2;
  if (Galaxy.CurrentTurn > LastProcessedTurn)
      or (StasisModEnabled and (Pointer(GetPlayer) = Pointer(Self))) then
  begin
    if ((CurrentPlanet <> nil) or (DockedTo <> nil))
        and not ((Pointer(GetPlayer) = Pointer(Self)) and (CurrentScreenId = screenPlanetQuestK)) then
      Inc(ConsecutiveDockedDays)
    else
      ConsecutiveDockedDays := 0;
    Inc(DaysSincePlayerSeen);
    LastProcessedTurn := Galaxy.CurrentTurn;
    SimulateNpcHealthEffects;
    TraceStageShip := 3;
    if (Pointer(GetPlayer) <> Pointer(Self)) and (TypeId <> stTranclucator) then
    begin
      AutoEquipInventory;
      AutoEquipArtefacts;
      if InNormalSpace then
        DropCargoUntilNotOverloaded;
      if (not EngineIsClass(Self, TRuinsClassRef))
          and (DaysSincePlayerSeen > 100)
          and ((Galaxy.CurrentTurn + Id) mod 50 = 0) then
        ReloadWeaponAmmo;
    end;
    if (PartnerShip <> nil) and (PartnershipDaysRemaining > 0) then
      Dec(PartnershipDaysRemaining);
    TraceStageShip := 4;
    if GetHull.Weight > GetHull.HullPoints then
      ApplyRepairDroidHealing;
    if GetHull.EnergyMax > GetHull.Energy then
      GetHull.Energy := Min(GetHull.EnergyMax, GetHull.Energy + GetHullEnergyRegeneration);
    TraceStageShip := 5;
    if (GetEngine <> nil) and (ItemOutputPercent(GetEngine)^ < 100) then
    begin
      RefreshDerivedStats(True);
      if LongInt(ItemOutputPercent(GetEngine)^) + 10 > 100 then
        ItemOutputPercent(GetEngine)^ := 100
      else
        ItemOutputPercent(GetEngine)^ := Byte(ItemOutputPercent(GetEngine)^ + 10);
    end;
    TraceStageShip := 6;
    ProcessBrokenFuelTankLeak;
    TraceStageShip := 7;
    if Artefacts.Count > 0 then
    begin
      if GetFuelTanks <> nil then
        if FuelTankFuel(GetFuelTanks)^ < LongInt(FuelTankCapacity(GetFuelTanks)^) then
        begin
          Amount := Min(
              (FuelArtefactBase
                      + FuelArtefactBoost
                          * Ord(CanBoostArtefact(t_ArtefactFuelK, nil, False)))
                  * CountActiveArtefacts(t_ArtefactFuelK),
              LongInt(FuelTankCapacity(GetFuelTanks)^) - FuelTankFuel(GetFuelTanks)^);
          Inc(FuelTankFuel(GetFuelTanks)^, Amount);
        end;
      if (GetEngine <> nil) and (ItemOutputPercent(GetEngine)^ < 100) then
      begin
        Amount := Min(
            (EngineArtefactBase
                    + EngineArtefactBoost
                        * Ord(CanBoostArtefact(t_ArtefactPowerK, GetEngine, False)))
                * CountActiveArtefacts(t_ArtefactPowerK),
            100 - LongInt(ItemOutputPercent(GetEngine)^));
        ItemOutputPercent(GetEngine)^ := Byte(LongInt(ItemOutputPercent(GetEngine)^) + Amount);
      end;
      for I := 1 to CountActiveArtefacts(t_ArtefactNanoK) do
        ApplyNanoArtefactRepair;
      RefreshDerivedStats(True);
    end;
    TraceStageShip := 8;
    if Pointer(GetPlayer) = Pointer(Self) then
    begin
      if InNormalSpace then
      begin
        TraceStageShip := 9;
        if IsHealthEffectActive(10) then
          WearFactor := 3
        else
          WearFactor := 1;
        if Order in [soMoveK, soLandK, soJumpK, soTakeoffK, soFollowShipK] then
        begin
          Portion := RemapClamped(CalculateMass, WearMassMin, WearMassMax, 1, 10);
          ApplyItemDegradation(GetEngine, idkUse,
              NextRandomUnitFloatX(RandomState) * 0.5 * Portion * WearFactor);
          ApplyItemDegradation(GetFuelTanks, idkUse,
              NextRandomUnitFloatX(RandomState) * 0.5 * WearFactor);
          if GetEngine <> nil then
            if ItemBrokenFlag(GetEngine)^ <> 0 then
              if Order = soJumpK then
              begin
                TargetStar := EngineAsClass(OrderTarget, TStarClassRef);
                if Int64(GetFuelLimitedJumpRange)
                    < Round(PointDistance(
                          PSingle(PtrUInt(TargetStar) + $14)^, PSingle(PtrUInt(TargetStar) + $18)^,
                          PSingle(PtrUInt(CurrentStar) + $14)^, PSingle(PtrUInt(CurrentStar) + $18)^)) then
                begin
                  ShipNoPowerJumpBubble(Self, EngineAsClass(OrderTarget, TStarClassRef));
                  OrderMove(@OrderDestinationX, False);
                end;
              end;
        end;
        if GetRadar <> nil then
          ApplyItemDegradation(GetRadar, idkUse,
              NextRandomUnitFloatX(RandomState) * Ext03 * WearFactor);
        if GetScanner <> nil then
          ApplyItemDegradation(GetScanner, idkUse,
              NextRandomUnitFloatX(RandomState) * Ext03 * WearFactor);
        if GetDefGenerator <> nil then
          ApplyItemDegradation(GetDefGenerator, idkUse,
              NextRandomUnitFloatX(RandomState) * Ext03 * WearFactor);
        ApplyArtefactUseDegradation(
            nd_rand_float_range(@RandomState, Ext01 * WearFactor, Ext03 * WearFactor));
      end;
      if DockedTo <> nil then
      begin
        TraceStageShip := 10;
        SynchronizeDockedLocation;
      end;
    end
    else if InNormalSpace then
    begin
      TraceStageShip := 11;
      ApplyArtefactUseDegradation(nd_rand_float_range(@RandomState, 0.1, 0.3));
      if (TypeId in [stRangerK, stTransport, stPirate])
          and (CalculateMass > WearMassMin)
          and (Order <> soNoneK) then
      begin
        Portion := RemapClamped(CalculateMass, WearMassMin, WearMassMax, 0, 9);
        ApplyItemDegradation(GetEngine, idkUse,
            NextRandomUnitFloatX(RandomState) * 0.5 * Portion * 0.5);
      end;
      if AfterburnerActive <> 0 then
      begin
        AfterburnerActive := 0;
        if EngineIsClass(Self, TTranclucatorClassRef) then
          AfterburnerActive := Ord(
              (GetSlotCount(sskAfterburnerK) > 0)
                  and (GetEngine <> nil)
                  and (ItemConditionPercent(GetEngine)^ > 10)
                  and (EstimateOrderTravelTurns > 1));
      end;
      if EngineIsClass(Self, TKlingClassRef)
          and (PLongInt(PtrUInt(EngineAsClass(Self, TKlingClassRef)) + $4D4)^ > 0) then
      begin
        TraceStageShip := 12;
        Kling := EngineAsClass(Self, TKlingClassRef);
        case PByte(PtrUInt(Kling) + $4D8)^ of
          prgShipwreckK:
            PLongInt(PtrUInt(Kling) + $4D4)^ := 0;
          prgWeaponBlockingK..prgShockK:
            if Galaxy.CurrentTurn - ProgramDuration(PByte(PtrUInt(Kling) + $4D8)^)
                > PLongInt(PtrUInt(Kling) + $4D4)^ then
              PLongInt(PtrUInt(Kling) + $4D4)^ := 0;
        end;
      end;
    end;
    TraceStageShip := 13;
    DecayCombatStatusEffects;
    UpdateSpeedTrackingMetrics;
  end;
end;

end.
