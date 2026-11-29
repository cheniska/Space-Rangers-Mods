unit nd_planet;
{ ============================================================================
  nd_planet -- port of the engine function from the legacy NextDayEngine (source planet_nextday.inc).
  TPlanet.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, gov_reroll;

type
  TPlanetNd = class helper for TPlanet
    procedure NextDay;
  end;

function ClanHomeWarriorCount(Planet: TPlanet): LongInt;
procedure TPlanet_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation

type
  TShipListSnapshot = record
    Ships: TEngineList;
    Original: array of Pointer;
  end;

function IsClanRaidShip(Item: Pointer): Boolean;
var
  Ship: TShip;
begin
  Result := False;
  if Item = nil then Exit;
  Ship := TShip(Item);
  Result := EngineIsClass(Ship, TPirateClassRef)
    and (Ship.OwnerId = Byte(oiPirate)) and (PirateType(Ship) <> 0);
end;

{ The original dispatcher counts every eligible pirate and takes the first ships in
  the star list. Keep its fleet size, target choice and eligibility checks intact;
  only put clan warriors first while that one synchronous engine call runs. }
procedure DispatchPirateAttacksPreferClan(Planet: TPlanet);
var
  Snapshots: array of TShipListSnapshot;
  Star: TStar;
  Ships: TEngineList;
  StarIndex, I, N, ClanCount, OutIndex, SnapshotIndex: LongInt;
begin
  SetLength(Snapshots, 0);
  try
    for StarIndex := 0 to Galaxy.Stars.Count - 1 do
    begin
      Star := TStar(Galaxy.Stars[StarIndex]);
      if (Star.ControlFaction <> Byte(sfPirates)) or (Star.Battle <> 0)
        or (Star.CustomFaction <> '') then Continue;
      Ships := Star.Ships;
      N := Ships.Count;
      if N < 2 then Continue;
      ClanCount := 0;
      for I := 0 to N - 1 do
        if IsClanRaidShip(Ships[I]) then Inc(ClanCount);
      if (ClanCount = 0) or (ClanCount = N) then Continue;

      SnapshotIndex := Length(Snapshots);
      SetLength(Snapshots, SnapshotIndex + 1);
      Snapshots[SnapshotIndex].Ships := Ships;
      SetLength(Snapshots[SnapshotIndex].Original, N);
      for I := 0 to N - 1 do
        Snapshots[SnapshotIndex].Original[I] := Ships[I];

      OutIndex := 0;
      for I := 0 to N - 1 do
        if IsClanRaidShip(Snapshots[SnapshotIndex].Original[I]) then
        begin
          Ships[OutIndex] := Snapshots[SnapshotIndex].Original[I];
          Inc(OutIndex);
        end;
      for I := 0 to N - 1 do
        if not IsClanRaidShip(Snapshots[SnapshotIndex].Original[I]) then
        begin
          Ships[OutIndex] := Snapshots[SnapshotIndex].Original[I];
          Inc(OutIndex);
        end;
    end;
    Planet.TryDispatchPirateAttacks;
  finally
    for SnapshotIndex := 0 to High(Snapshots) do
    begin
      Ships := Snapshots[SnapshotIndex].Ships;
      N := Length(Snapshots[SnapshotIndex].Original);
      if Ships.Count <> N then Continue;
      for I := 0 to N - 1 do
        Ships[I] := Snapshots[SnapshotIndex].Original[I];
    end;
  end;
end;

{ Lang DLLSettings.NextDay.ClanWarriorK (gClanWarriorK): clan-planet warrior spawn modelled
  on the coalition garrison rule. This counts the clan warriors (TPirate, PirateType <> 0)
  homed on Planet that are present in its star space; like TStar.CountPirateForces it skips
  ships outside the star space and ssCustom ones. }
function ClanHomeWarriorCount(Planet: TPlanet): LongInt;
const
  ssCustom = 9;
var
  I: LongInt;
  Star: TStar;
  Ship: TShip;
begin
  Result := 0;
  Star := Planet.CurrentStar;
  for I := 0 to Star.Ships.Count - 1 do
  begin
    Ship := TShip(Star.Ships[I]);
    if not EngineIsClass(Ship, TPirateClassRef) then Continue;
    if (Ship.OwnerId <> Byte(oiPirate)) or (PirateType(Ship) = 0) then Continue;
    if Ship.HomePlanet <> Planet then Continue;
    if Ship.IsOutsideStarSpace or (Ship.CurrentStanding = ssCustom) then Continue;
    Inc(Result);
  end;
end;

{ Port bodies: uniform (EAX=Self, EDX=Arg) register signature so the plugin can
  drive them through one generic dispatcher. Arg = RecordFilm for TStar, unused
  otherwise. Callers must have checked PortLayoutOk first. }
procedure TPlanet_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TPlanet(SelfPtr).NextDay;
end;

procedure TPlanetNd.NextDay;
var
  Good: Byte;
  I, N: Integer;
  ClanN: Integer;
  ClanK: Double;
  Strength: Extended;
  Ship: TShip;
  PirateSpawnFactor, GarrisonSpawnFactor, PirateLimitFactor, GarrisonLimitFactor: Double;
  Boost, Budget, SystemRatio: Double;
  PirateKills, ClanShips, IndependentShips: Integer;
  NearbyStar: TStar;
begin
  if GetPlayer = nil then Exit;
  I := 4;
  Orbit.AngleDegrees := WrapHeadingDegrees(Orbit.AngleDegrees);
  if Galaxy.SpecialSimulationMode <> 0 then Exit;
  if (OwnerId <> Byte(oiUninhabited)) and (CurrentStar.CustomFaction <> '') then
  begin
    if NextRandomUnitFloat(RandomState) < 0.7 then AdvanceInventionProgress;
    Exit;
  end;

  case OwnerId of
    oiMaloc..oiGaal:
    begin
      if CalculateBasePopulation < Population then Inc(Population, 300)
      else Inc(Population, Trunc(Population * 0.02));
      TryTriggerEconomicEvent;
      UpdateMarketState;
      Inc(Money, Trunc(Population * 0.001));
      if (IsMainPiratePlanet = 0) and (NoAutomaticShipSpawning = 0) then
      begin
        if TConstellation(CurrentStar.Constellation).Id <> 20 then
        begin
          if (Galaxy.CountEligibleRangers
                  < Min(Galaxy.CountFactionStars(sfCoalition) * 1.5, 63) + Galaxy.GetExtraRangerCount)
              and (CurrentStar.CountEligibleRangersInSpace < Galaxy.GetExtraRangerCount + 1)
              and (NextRandomUnitFloat(RandomState) < 0.04) then
            BuyRanger(100);
          if (CurrentStar.ShipTypeCounts[stTransport] < 5)
              and (Galaxy.CountFactionStars(sfPirates) * 3 + Galaxy.CountFactionStars(sfCoalition) * 9
                  > Galaxy.TransportCount)
              and (NextRandomUnitFloat(RandomState) < 0.05)
              and (HomeTransportCount < 2) then
            SpawnTransport(0, 100);
          if (CurrentStar.ShipTypeCounts[stPirate] < 2)
              and (Galaxy.CountFactionStars(sfCoalition) > Galaxy.PirateCount) then
            if NextRandomUnitFloat(RandomState) < Sqr(PlanetRacePirateFactor(RaceId) / 10) then
              BuyPirate(100);
        end;
        if Galaxy.CountFactionStars(sfCoalition) > 1 then N := 1 else N := 2;
        if NextRandomUnitFloat(RandomState) < 0.01 * N then
          if Warriors.Count < RemapClamped(Radius, 60, 100, 1, 3) * N then
            BuyWarrior(100)
          else if (Galaxy.RangerSpawnQuotas[RaceId] > 0)
              and (NextRandomUnitFloat(RandomState) < 0.1) then
            BuyFlagship(200);
      end;
      AdvanceInventionProgress;
      RefreshEquipmentShopInventory;
      if HasHostileShipsInSystem then
      begin
        for I := 0 to Warriors.Count - 1 do
        begin
          Ship := TShip(Warriors[I]);
          if Ship.CurrentPlanet = Self then
          begin
            if CurrentStar.Ships.IndexOf(Ship) = -1 then CurrentStar.Ships.Add(Ship);
            if not Ship.RepairHullAtLocation then Ship.OrderTakeoff;
          end;
        end;
      end
      else
        for I := Warriors.Count - 1 downto 0 do
        begin
          Ship := TShip(Warriors[I]);
          if (Ship.ScriptShip = nil) and (Ship.LiberationGroup = nil)
              and (Ship.CurrentPlanet = Self) then
          begin
            N := CurrentStar.Ships.IndexOf(Ship);
            if N >= 0 then
            begin
              CurrentStar.Ships.Delete(N);
              Ship.EnemyShip := nil;
              Ship.TruceShip := nil;
              Ship.PartnerShip := nil;
              Ship.GetHull.HullPoints := Ship.GetHull.Weight;
            end
            else
            begin
              if NextRandomUnitFloat(RandomState) < 0.2 then Ship.BuyEquipmentAtLocation(False);
              if NextRandomUnitFloat(RandomState) < 0.02 then
              begin
                Ship.RefreshDerivedStats(True);
                if (Ship.Wealth < Galaxy.MaxRangerWealth * 0.3)
                    or (Ship.StrengthInAverageRanger < 0.7) then
                  if NextRandomUnitFloat(RandomState) < 0.8 then
                    Ship.SetMoney(Ship.Money + Max(1000, Min(5000, Galaxy.MaxRangerWealth div 15)))
                  else
                    Ship.SetMoney(Ship.Money + Max(2000, Min(10000, Galaxy.MaxRangerWealth div 7)));
                if (Galaxy.GetFactionControlPercent(sfCoalition) <= 5)
                    and (Ship.Wealth < Galaxy.MaxRangerWealth * 0.6) then
                  Ship.SetMoney(Ship.Money + Max(3000, Min(15000, Galaxy.MaxRangerWealth div 7)));
                Ship.RestoreEssentialEquipment;
                if (WarriorType(Ship) <> wtFlagship)
                    and ((Ship.StrengthInBestRanger < 0.2)
                        or (NextRandomUnitFloat(RandomState) < 0.1)) then
                  Ship.GenerateExtraWeapon;
                if (Ship.StrengthInBestRanger < 0.5)
                    and (NextRandomUnitFloat(RandomState) < 0.2) then
                  Ship.ImproveRandomEquipment(True);
                if (Ship.StrengthInBestRanger < 0.3)
                    and (NextRandomUnitFloat(RandomState) < 0.1) then
                begin
                  Ship.GainExperience(RandRangeState(500, 1500, @RandomState), 0);
                  Ship.TrainSkillsAutomatically;
                end;
                Ship.RefreshDerivedStats(True);
              end;
            end;
            if (Galaxy.GetFactionControlPercent(sfCoalition) <= 5)
                and (NextRandomUnitFloat(RandomState) < 0.05) then
              Ship.ImproveRandomEquipment(True);
            if (Galaxy.GetFactionControlPercent(sfCoalition) <= 2)
                and (NextRandomUnitFloat(RandomState) < 0.05) then
            begin
              Ship.BuyEquipmentAtLocation(False);
              Ship.RestoreEssentialEquipment;
              Ship.ImproveRandomEquipment(True);
            end;
            if IsHomePatrolTurn(Ship) then
            begin
              Ship.BuyEquipmentAtLocation(False);
              Ship.BuyEquipmentAtLocation(False);
              CurrentStar.Ships.Add(Ship);
              Ship.OrderTakeoff;
              if WarriorType(Ship) = wtFlagship then ReassignFlagshipHomePlanet(Ship);
            end;
          end;
        end;
    end;

    oiDominator:
    begin
      for Good := 0 to 7 do Goods[Good].Count := 0;
      Money := 0;
      if NextRandomUnitFloat(RandomState) < 0.7 then AdvanceInventionProgress;
      if NextRandomUnitFloat(RandomState) < 0.2 then RefreshEquipmentShopInventory;
      if NoAutomaticShipSpawning = 0 then TrySpawnDominator;
      if HasHostileShipsInSystem then
        for I := 0 to CurrentStar.Ships.Count - 1 do
        begin
          Ship := TShip(CurrentStar.Ships[I]);
          if Ship.CurrentPlanet = Self then Ship.OrderTakeoff;
        end;
    end;

    oiUninhabited: TryResetSurfaceLootAfterLongAbsence;

    oiPirate:
    begin
      if (IsMainPiratePlanet <> 0) and (Galaxy.PirateWinType <> 3) then
      begin
        if (Galaxy.GetFactionControlPercent(sfPirates)
                > (Integer(Galaxy.GetFactionControlPercent(sfCoalition)) and $7F) * 2)
            and (Galaxy.GetFactionControlPercent(sfPirates) > 10)
            and (Galaxy.CoalitionDefeatedTurn = 0) then
          for I := 0 to Galaxy.Rangers.Count - 1 do
          begin
            Ship := TShip(Galaxy.Rangers[I]);
            if not ExcludedFromRating(Ship) and (Ship.OwnerId <> Byte(oiPirate))
                and not Ship.IsInPrison then
              ChangeRelationToRanger(Ship, -1);
          end;
        if (Galaxy.GetFactionControlPercent(sfPirates)
                > (Integer(Galaxy.GetFactionControlPercent(sfCoalition)) and $7F) * 4)
            and (Galaxy.GetFactionControlPercent(sfPirates) > 20)
            and (Galaxy.CoalitionDefeatedTurn = 0) then
          for I := 0 to Galaxy.Rangers.Count - 1 do
          begin
            Ship := TShip(Galaxy.Rangers[I]);
            if not ExcludedFromRating(Ship) and (Ship.OwnerId <> Byte(oiPirate))
                and not Ship.IsInPrison then
              ChangeRelationToRanger(Ship, -1);
          end;
        if gClanRaidPreference then DispatchPirateAttacksPreferClan(Self)
        else TryDispatchPirateAttacks;
        if NoRandomEvents = 0 then TrySpawnPirateBaseRaid;
        Government := pgAnarchy;
        Economy := peIndustrial;
      end;
      if CalculateBasePopulation < Population then Inc(Population, 300)
      else Inc(Population, Trunc(Population * 0.02));
      UpdateMarketState;
      Inc(Money, Trunc(Population * 0.001));
      PirateSpawnFactor := 1; GarrisonSpawnFactor := 1;
      PirateLimitFactor := 1; GarrisonLimitFactor := 1;
      if Galaxy.CountFactionStars(sfPirates) > 0 then
        SystemRatio := Galaxy.GetCoalitionToPirateSystemRatio
      else SystemRatio := 0;
      case Galaxy.PirateWinType of
        0: begin PirateSpawnFactor := 1 + 0.125 * SystemRatio; GarrisonSpawnFactor := 1 + 0.125 * SystemRatio; end;
        1: begin PirateSpawnFactor := 1 - 0.125 * SystemRatio; GarrisonSpawnFactor := 1 + 0.375 * SystemRatio;
                 PirateLimitFactor := 1 - 0.125 * SystemRatio; GarrisonLimitFactor := 1 + 0.375 * SystemRatio; end;
        2: begin PirateSpawnFactor := 1 + 0.375 * SystemRatio; GarrisonSpawnFactor := 1 - 0.125 * SystemRatio;
                 PirateLimitFactor := 1 + 0.375 * SystemRatio; GarrisonLimitFactor := 1 - 0.125 * SystemRatio; end;
        3: begin PirateSpawnFactor := 1 - 0.125 * SystemRatio; GarrisonSpawnFactor := 1 - 0.25 * SystemRatio;
                 PirateLimitFactor := 1 - 0.125 * SystemRatio; GarrisonLimitFactor := 1 - 0.25 * SystemRatio; end;
        5: begin PirateSpawnFactor := 1.25; GarrisonSpawnFactor := 1.125; PirateLimitFactor := 1.25; GarrisonLimitFactor := 1.125; end;
      end;
      case Galaxy.DifficultyLevels[0] of
        0: begin PirateSpawnFactor := PirateSpawnFactor * 0.5;  GarrisonSpawnFactor := GarrisonSpawnFactor * 0.5;  end;
        1: begin PirateSpawnFactor := PirateSpawnFactor * 0.85; GarrisonSpawnFactor := GarrisonSpawnFactor * 0.85; end;
        2: begin PirateSpawnFactor := PirateSpawnFactor * 1;    GarrisonSpawnFactor := GarrisonSpawnFactor * 1;    end;
        3: begin PirateSpawnFactor := PirateSpawnFactor * 1.12; GarrisonSpawnFactor := GarrisonSpawnFactor * 1.12; end;
      else
        PirateSpawnFactor := PirateSpawnFactor * (1.12 + (Galaxy.DifficultyLevels[0] - 3) * 0.12);
        GarrisonSpawnFactor := GarrisonSpawnFactor * (1.12 + (Galaxy.DifficultyLevels[0] - 3) * 0.12);
      end;
      PirateLimitFactor := PirateLimitFactor * Min(2, 1 + 0.04 * SystemRatio * SystemRatio);
      GarrisonLimitFactor := GarrisonLimitFactor * Min(2, 1 + 0.04 * SystemRatio * SystemRatio);
      Budget := 200;
      if TConstellation(CurrentStar.Constellation).Id <> 20 then
      begin
        N := 0;
        for I := 1 to Min(10, Galaxy.Stars.Count - 1) do
        begin
          NearbyStar := CurrentStar.StarDistances[I].Star;
          if (NearbyStar.ControlFaction = sfDominators)
              or (NearbyStar.CustomFaction <> '') then Dec(N)
          else if NearbyStar.ControlFaction = sfCoalition then Inc(N, 2);
        end;
        PirateSpawnFactor := PirateSpawnFactor * RemapClamped(N, -10, 20, 0.5, 2);
        GarrisonSpawnFactor := GarrisonSpawnFactor * RemapClamped(N, -10, 20, 0.5, 2);
        PirateLimitFactor := PirateLimitFactor * RemapClamped(N, -10, 20, 0.8, 1.2);
        GarrisonLimitFactor := GarrisonLimitFactor * RemapClamped(N, -10, 20, 0.8, 1.2);
        Budget := RemapClamped(N, -10, 20, 50, 200);
      end;
      if (TConstellation(CurrentStar.Constellation).Id <> 20)
          or (GetPlayer.CurrentStar = CurrentStar) then
      begin
        PirateKills := 0;
        for I := 0 to CurrentStar.Ships.Count - 1 do
        begin
          Ship := TShip(CurrentStar.Ships[I]);
          if (Ship.OwnerId <> Byte(oiPirate)) and EngineIsClass(Ship, TNormalShipClassRef) then
            Inc(PirateKills, KillsPirate(Ship));
        end;
        PirateSpawnFactor := PirateSpawnFactor * (1 - PirateKills / 15);
        GarrisonSpawnFactor := GarrisonSpawnFactor * (1 - PirateKills / 15);
      end;
      if CurrentStar.Battle <> 0 then
      begin
        PirateSpawnFactor := PirateSpawnFactor * 0.4;
        GarrisonSpawnFactor := GarrisonSpawnFactor * 0.4;
      end;
      if (CurrentStar.Id = Galaxy.KellerResearchTargetStarId) and (KellerShip <> nil) then
      begin
        if (KellerShip.CurrentStar = CurrentStar) and (KellerShip.InHyperspace = 0) then
        begin
          if NoAutomaticShipSpawning = 0 then TrySpawnDominator;
          AdvanceInventionProgress;
          for I := 0 to CurrentStar.Ships.Count - 1 do
          begin
            Ship := TShip(CurrentStar.Ships[I]);
            if (Ship.OwnerId = Byte(oiDominator)) and (Ship.CurrentPlanet = Self)
                and (NextRandomUnitFloat(RandomState) < 0.2) then
              { the engine's draw first (the stream is untouched); gov_regime may replace the result by the race's Lang rolls (GovRegime.Roll / Gen) }
              Government := Byte(GovReroll(PtrUInt(Self), RandRangeState(0, 4, @RandomState), GOVREROLL_DOMINATOR));
          end;
        end;
      end
      else if NoAutomaticShipSpawning = 0 then
      begin
        ClanShips := CurrentStar.CountPirateForces(False, Strength, False, True);
        IndependentShips := CurrentStar.CountPirateForces(False, Strength, True, False);
        PirateSpawnFactor := PirateSpawnFactor / Max(ClanShips / 9, 1);
        GarrisonSpawnFactor := GarrisonSpawnFactor / Max(IndependentShips / 21, 1);
        if (ClanShips < 3 * PirateLimitFactor)
            and (Galaxy.PirateClanCount
                < (3 * PirateLimitFactor + 6 * GarrisonLimitFactor) * Galaxy.CountFactionStars(sfPirates))
            and (NextRandomUnitFloat(RandomState) < 0.02 * PirateSpawnFactor) then
        begin
          Ship := TShip(BuyPirate(Round(Budget)));
          if (TConstellation(CurrentStar.Constellation).Id = 20) and (Galaxy.PirateWinType <> 3) then
          begin
            Boost := PirateLimitFactor;
            while Boost > 1 do
            begin
              Ship.ImproveRandomEquipment(True);
              Ship.GainExperience(Ship.TotalExperience div 7, 0);
              Ship.SetMoney((Ship.Money div 7) * 8);
              Boost := Boost * 0.85;
            end;
            Ship.TrainSkillsAutomatically;
            Ship.BuyEquipmentAtLocation(False);
            Ship.BuyEquipmentAtLocation(False);
            Ship.BuyEquipmentAtLocation(False);
          end;
        end;
        ClanK := gClanWarriorK * 0.01;
        if Galaxy.CountFactionStars(sfCoalition) > 1 then ClanN := 1 else ClanN := 2;
        if ((gClanWarriorK <= 0)
              and (IndependentShips < 7 * GarrisonLimitFactor)
              and (NextRandomUnitFloat(RandomState) < 0.05 * GarrisonSpawnFactor))
            or ((gClanWarriorK > 0)
              and (NextRandomUnitFloat(RandomState) < 0.01 * ClanN * ClanK)
              and (ClanHomeWarriorCount(Self) < RemapClamped(Radius, 60, 100, 1, 3) * ClanN * ClanK)) then
        begin
          Ship := TShip(BuyWarrior(Round(Budget)));
          if (TConstellation(CurrentStar.Constellation).Id = 20) and (Galaxy.PirateWinType <> 3) then
          begin
            Boost := GarrisonLimitFactor;
            while Boost > 1 do
            begin
              Ship.ImproveRandomEquipment(True);
              Ship.GainExperience(Ship.TotalExperience div 7, 0);
              Ship.SetMoney((Ship.Money div 7) * 8);
              Boost := Boost * 0.85;
            end;
            Ship.TrainSkillsAutomatically;
            Ship.BuyEquipmentAtLocation(False);
            Ship.BuyEquipmentAtLocation(False);
            Ship.BuyEquipmentAtLocation(False);
          end;
        end;
        if (TConstellation(CurrentStar.Constellation).Id <> 20)
            and (CurrentStar.CountPirateForces(False, Strength, True, False) > 0) then
        begin
          if (Galaxy.CoalitionDefeatedTurn = 0)
              and (CurrentStar.ShipTypeCounts[stTransport] < 5)
              and (Galaxy.CountFactionStars(sfPirates) * 3 + Galaxy.CountFactionStars(sfCoalition) * 9
                  > Galaxy.TransportCount)
              and (NextRandomUnitFloat(RandomState) < 0.02)
              and (HomeTransportCount < 1) then
            SpawnTransport(0, 100);
          if (Galaxy.CoalitionDefeatedTurn > 0)
              and (CurrentStar.ShipTypeCounts[stTransport] < 5)
              and (Galaxy.CountFactionStars(sfPirates) * 5 > Galaxy.TransportCount)
              and (NextRandomUnitFloat(RandomState) < 0.05)
              and (HomeTransportCount < 2) then
            SpawnTransport(0, 100);
        end;
      end;
      if (NextRandomUnitFloat(RandomState) < 0.85) or (IsMainPiratePlanet <> 0) then
        AdvanceInventionProgress;
      if (NextRandomUnitFloat(RandomState) < 0.5) or (IsMainPiratePlanet <> 0) then
        RefreshEquipmentShopInventory;
    end;
  end;

  if NextRandomUnitFloat(RandomState) < 0.01 then GenerationSeed := RandomState;
end;

end.
