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
{$IFDEF GE_TESTHOOKS}
function HostilePlanetDay_SelfTest: LongInt;
{$ENDIF}

implementation

uses gg_types,npc_behavior,SysUtils,sol_engine;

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
        or (Star.HostileFaction <> '') then Continue;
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

{ Only inspect orders issued by this synchronous dispatcher. Save the fields
  written by OrderJump and the old RaidPressure. No extra random draws. }
procedure PlanClanRaid(planet:TPlanet);
type
  TBefore=record
    ship:TShip; pressure:Single; state:LongInt; target:Pointer;
    x,y:Single; order:Byte; keep,issued:Boolean
  end;
var i,j,k,n,first,last,sent,eligible,quarter,cut,pass:LongInt;
    st:TStar;g:TShip; a:array of TBefore;
  procedure Restore(idx:LongInt);
  begin
    with a[idx] do begin
      ship.Order:=order;ship.OrderStateData:=state;ship.OrderTarget:=target;
      ship.OrderDestinationX:=x;ship.OrderDestinationY:=y;ship.OrderAbsolute:=0;
      SetRaidPressure(ship,pressure);issued:=False
    end
  end;
  procedure Dispatch;
  begin
    if gClanRaidPreference then DispatchPirateAttacksPreferClan(planet)
    else planet.TryDispatchPirateAttacks
  end;
begin
  if not RebuildActive then begin Dispatch;Exit end;
  a:=nil;n:=0;
  try
    for i:=0 to Galaxy.Stars.Count-1 do begin
      st:=TStar(Galaxy.Stars[i]);
      if (st.ControlFaction<>sfPirates) or (st.Battle<>0) or (st.HostileFaction<>'') then Continue;
      for j:=0 to st.Ships.Count-1 do begin
        g:=TShip(st.Ships[j]);
        if (g=nil) or not EngineIsClass(g,TPirateClassRef) or (g.OwnerId<>7) or (g.OrderAbsolute<>0) or
          (g.ScriptShip<>nil) or (g.PartnerShip<>nil) or (PByte(PtrUInt(g)+$44C)^<>0) or
          not g.InNormalSpace then Continue;
        if n>=Length(a) then SetLength(a,n*2+32);
        with a[n] do begin
          ship:=g;pressure:=RaidPressure(g);state:=g.OrderStateData;target:=g.OrderTarget;
          x:=g.OrderDestinationX;y:=g.OrderDestinationY;order:=g.Order;
          keep:=RebuildAuthority(g) or RebuildPunisher(g);
          if keep then g.OrderAbsolute:=1
        end;
        Inc(n)
      end
    end;
    Dispatch
  finally
    for i:=0 to n-1 do if a[i].keep then a[i].ship.OrderAbsolute:=0
  end;
  first:=0;
  while first<n do begin
    st:=a[first].ship.CurrentStar;last:=first;sent:=0;eligible:=0;cut:=0;
    while (last<n) and (a[last].ship.CurrentStar=st) do begin
      with a[last] do if not keep then begin
        Inc(eligible);
        issued:=RaidPressure(ship)>pressure;
        if issued then Inc(sent)
      end;
      Inc(last)
    end;
    if sent>0 then begin
      quarter:=eligible div 4;
      if (sent=quarter+1) or (sent=eligible-quarter+1) then begin
        { Stable clan-first partition is restored by the wrapper before we return. }
        k:=-1;
        for pass:=0 to 1 do begin
          for j:=last-1 downto first do
            if a[j].issued and (not gClanRaidPreference or (Ord(IsClanRaidShip(a[j].ship))=pass)) then
              begin k:=j;Break end;
          if k>=0 then Break
        end;
        if k>=0 then begin Restore(k);Inc(cut) end
      end;
      for j:=last-1 downto first do begin
        g:=a[j].ship;
        if not a[j].issued or not IsClanRaidShip(g) or (g.HomePlanet=nil) or
          (g.HomePlanet.CurrentStar<>st) or (g.HomePlanet.OwnerId<>7) then Continue;
        k:=first;
        while k<last do begin
          if not a[k].keep and not a[k].issued and (a[k].ship.HomePlanet=g.HomePlanet) and
             IsClanRaidShip(a[k].ship) and (a[k].ship.Order<>3) then Break;
          Inc(k)
        end;
        if k=last then begin Restore(j);Inc(cut) end
      end;
      if RebuildTracing then GeLog('Rebuild: dispatch day='+IntToStr(Galaxy.CurrentTurn)+
        ' star='+IntToStr(st.Id)+' eligible='+IntToStr(eligible)+' ordered='+IntToStr(sent)+
        ' held='+IntToStr(cut))
    end;
    first:=last
  end
end;


{ Lang DLLSettings.NextDay.ClanWarriorK (gClanWarriorK): clan-planet warrior spawn modelled
  on the coalition garrison rule. This counts the clan warriors (TPirate, PirateType <> 0)
  homed on Planet that are present in its star space; like TStar.CountPirateForces it skips
  ships outside the star space and ssCustom ones. }
function CountHome(Planet:TPlanet;out reserved:LongInt;out ids:AnsiString):LongInt;
const
  ssCustom = 9;
var
  I: LongInt;
  Star: TStar;
  Ship: TShip;
begin
  Result := 0;reserved:=0;ids:='';
  Star := Planet.CurrentStar;
  for I := 0 to Star.Ships.Count - 1 do
  begin
    Ship := TShip(Star.Ships[I]);
    if not EngineIsClass(Ship, TPirateClassRef) then Continue;
    if (Ship.OwnerId <> Byte(oiPirate)) or (PirateType(Ship) = 0) then Continue;
    if Ship.HomePlanet <> Planet then Continue;
    if Ship.IsOutsideStarSpace or (Ship.CurrentStanding = ssCustom) then Continue;
    if RebuildPunisher(Ship) then Continue;
    if RebuildReserve and RebuildAuthority(Ship) then begin Inc(reserved);Continue end;
    if RebuildTracing then ids:=ids+IntToStr(Ship.Id)+',';
    Inc(Result);
  end;
end;


function ClanHomeWarriorCount(Planet:TPlanet):LongInt;
var reserved:LongInt;ids:AnsiString;
begin Result:=CountHome(Planet,reserved,ids) end;

function GroundedGuard(p:TPlanet):Boolean;
var i:LongInt;g:TShip;
begin
  Result:=False;
  for i:=0 to p.CurrentStar.Ships.Count-1 do begin
    g:=TShip(p.CurrentStar.Ships[i]);
    if (g<>nil) and (g.HomePlanet=p) and ((g.CurrentPlanet<>nil) or (g.DockedTo<>nil)) and
       IsClanRaidShip(g) and (g.CurrentStanding<>9) and not RebuildAuthority(g) and
       not RebuildPunisher(g) then Exit(True)
  end
end;

function RecruitClanWarrior(p:TPlanet;mult:LongInt;scale:Double):Boolean;
var roll,prob,limit:Double;used,reserved:LongInt;ids:AnsiString;
begin
  { Same RNG draw as the stock fix, including when a garrison is full. }
  roll:=NextRandomUnitFloat(p.RandomState);
  prob:=0.01*mult*scale;
  if (roll>=prob*RebuildRecovery) and not RebuildTracing then Exit(False);
  used:=CountHome(p,reserved,ids);
  if (used=0) and (RebuildRecovery>1) and not GroundedGuard(p) then prob:=prob*RebuildRecovery;
  limit:=RemapClamped(p.Radius,60,100,1,3)*mult*scale;
  Result:=(roll<prob) and (used<limit);
  if RebuildTracing then GeLog('Rebuild: recruit day='+IntToStr(Galaxy.CurrentTurn)+
    ' planet='+IntToStr(p.Id)+' star='+IntToStr(p.CurrentStar.Id)+
    ' used='+IntToStr(used)+' reserve='+IntToStr(reserved)+' cap='+IntToStr(Ceil(limit))+
    ' rollok='+IntToStr(Ord(roll<prob))+' permit='+IntToStr(Ord(Result))+
    ' marginal='+IntToStr(Ord(Result and (used+reserved>=limit)))+' list='+ids)
end;

{ Port bodies: uniform (EAX=Self, EDX=Arg) register signature so the plugin can
  drive them through one generic dispatcher. Arg = RecordFilm for TStar, unused
  otherwise. Callers must have checked PortLayoutOk first. }
procedure TPlanet_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TPlanet(SelfPtr).NextDay;
end;

function ApplyHostilePlanetDay(planet: TPlanet): Boolean;
begin
  Result := (planet.OwnerId <> Byte(oiUninhabited)) and (planet.CurrentStar.HostileFaction <> '');
  if not Result then Exit;
  { 6B0A7494 TPlanet.NextDay: planet activity depends on the star owner.
    Both branches skip the standard turn, including new ships and news events. }
  if not StarFactionSlotsSplit then
  begin
    if NextRandomUnitFloat(planet.RandomState) < 0.7 then planet.AdvanceInventionProgress;
  end
  else if planet.CurrentStar.ControlFaction = sfDominators then
  begin
    if NextRandomUnitFloat(planet.RandomState) < 0.7 then planet.AdvanceInventionProgress;
    if NextRandomUnitFloat(planet.RandomState) < 0.2 then planet.RefreshEquipmentShopInventory;
  end
  else
  begin
    if planet.CalculateBasePopulation < planet.Population then Inc(planet.Population, 300)
    else Inc(planet.Population, Trunc(planet.Population * 0.02));
    planet.UpdateMarketState;
    Inc(planet.Money, Trunc(planet.Population * 0.001));
    planet.AdvanceInventionProgress;
    planet.RefreshEquipmentShopInventory;
  end;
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
  if (OwnerId=oiPirate) and RebuildTracing then
    GeLog('Rebuild: check day='+IntToStr(Galaxy.CurrentTurn)+' planet='+IntToStr(Id)+
      ' disabled='+IntToStr(NoAutomaticShipSpawning)+' hostile='+IntToStr(Ord(CurrentStar.HostileFaction<>''))+
      ' simulation='+IntToStr(Galaxy.SpecialSimulationMode));
  I := 4;
  Orbit.AngleDegrees := WrapHeadingDegrees(Orbit.AngleDegrees);
  if Galaxy.SpecialSimulationMode <> 0 then Exit;
  if ApplyHostilePlanetDay(Self) then Exit;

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
        PlanClanRaid(Self);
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
              or (NearbyStar.HostileFaction <> '') then Dec(N)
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
              and RecruitClanWarrior(Self,ClanN,ClanK)) then
        begin
          Ship := TShip(BuyWarrior(Round(Budget)));
          if RebuildTracing and (Ship<>nil) then GeLog('Rebuild: built day='+IntToStr(Galaxy.CurrentTurn)+
            ' planet='+IntToStr(Id)+' ship='+IntToStr(Ship.Id));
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

{$IFDEF GE_TESTHOOKS}
var
  TestCalls, TestDraws: LongInt;

function TestBasePopulation(obj: Pointer): LongInt; register;
begin
  TestCalls := TestCalls or 1;
  Result := 20000;
end;

procedure TestMarket(obj: Pointer); register;
begin TestCalls := TestCalls or 2; end;
procedure TestInvention(obj: Pointer); register;
begin TestCalls := TestCalls or 4; end;
procedure TestShop(obj: Pointer); register;
begin TestCalls := TestCalls or 8; end;

function TestRandom(seed: Pointer): Double; register;
begin
  Inc(TestDraws);
  Result := 0.1;
end;

function HostilePlanetDay_SelfTest: LongInt;
var
  starBytes, planetBytes: array[0..$1FF] of Byte;
  star: TStar;
  planet: TPlanet;
  savedPop, savedMarket, savedInvention, savedShop, savedRandom: PtrUInt;
begin
  savedPop := F_TPlanet_CalculateBasePopulation;
  savedMarket := F_TPlanet_UpdateMarketState;
  savedInvention := F_TPlanet_AdvanceInventionProgress;
  savedShop := F_TPlanet_RefreshEquipmentShopInventory;
  savedRandom := F_NextRandomUnitFloat;
  FillChar(starBytes, SizeOf(starBytes), 0);
  FillChar(planetBytes, SizeOf(planetBytes), 0);
  star := TStar(@starBytes);
  planet := TPlanet(@planetBytes);
  planet.CurrentStar := star;
  planet.OwnerId := Byte(oiMaloc);
  planet.Population := 10000;
  planet.Money := 100;
  F_TPlanet_CalculateBasePopulation := PtrUInt(@TestBasePopulation);
  F_TPlanet_UpdateMarketState := PtrUInt(@TestMarket);
  F_TPlanet_AdvanceInventionProgress := PtrUInt(@TestInvention);
  F_TPlanet_RefreshEquipmentShopInventory := PtrUInt(@TestShop);
  F_NextRandomUnitFloat := PtrUInt(@TestRandom);
  try
    TestCalls := 0;
    TestDraws := 0;
    if ApplyHostilePlanetDay(planet) or (TestCalls <> 0) or (TestDraws <> 0) then Exit(1);
    star.HostileFaction := 'Hostile';
    if not ApplyHostilePlanetDay(planet) then Exit(2);
    if StarFactionSlotsSplit then
    begin
      if (TestCalls <> 15) or (TestDraws <> 0) or (planet.Population <> 10200) or (planet.Money <> 110) then Exit(3);
      star.ControlFaction := sfDominators;
      TestCalls := 0;
      if not ApplyHostilePlanetDay(planet) then Exit(4);
      if (TestCalls <> 12) or (TestDraws <> 2) or (planet.Population <> 10200) or (planet.Money <> 110) then Exit(5);
    end
    else if (TestCalls <> 4) or (TestDraws <> 1) or (planet.Population <> 10000) or (planet.Money <> 100) then Exit(6);
    Result := 0;
  finally
    star.HostileFaction := '';
    F_TPlanet_CalculateBasePopulation := savedPop;
    F_TPlanet_UpdateMarketState := savedMarket;
    F_TPlanet_AdvanceInventionProgress := savedInvention;
    F_TPlanet_RefreshEquipmentShopInventory := savedShop;
    F_NextRandomUnitFloat := savedRandom;
  end;
end;
{$ENDIF}

end.
