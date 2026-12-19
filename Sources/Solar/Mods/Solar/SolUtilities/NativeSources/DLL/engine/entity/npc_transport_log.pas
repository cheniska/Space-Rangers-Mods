unit npc_transport_log;
{ Diagnostics, route trial and optional prison for transports, liners and diplomats.
  Logging and behaviour have separate SolNPC Lang switches. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface
function NpcTransportLog_Install: Boolean;

implementation
uses npc_behavior, npc_pirate_planets, SysUtils, Math, gh_types, gh_client, sol_engine, sol_lang, sol_log,
  log_logic, lang_reload, npc_transport_diag_logic, gov_regime, galaxy_tech,
  market_flow_log, nd_transport, npc_prison_state;

const
  SHIP_ID = $04;                 { TShip.Id }
  SHIP_NAME = $08;               { TShip.Name: WideString }
  SHIP_OWNER = $11;              { TShip.OwnerId }
  SHIP_PLANET = $1C;             { TShip.CurrentPlanet }
  SHIP_STAR = $24;               { TShip.CurrentStar }
  SHIP_HOME = $2C;               { TShip.HomePlanet }
  SHIP_CARGO = $30;              { TShip.CargoGoods[8], 16 bytes each }
  SHIP_MONEY = $F0;              { TShip.Money }
  SHIP_PRISON = $39C;            { TShip.ContrabandProfit, unused for transports }
  SHIP_ABSOLUTE_ORDER = $44C;
  SHIP_FREE = $DC;                { TShip.CargoFreeSpace }
  SHIP_QUEUE = $3E4;             { TShip.PlanetQueue: TList }
  SHIP_LAST_PLANET = $4D0;       { TNormalShip.LastDockedPlanet }
  TRANSPORT_TYPE = $510;         { TTransport.TransportType: 0,1,2 }
  PLANET_ID = $04;               { TPlanet.Id }
  PLANET_NAME = $14;             { TPlanet.Name: WideString }
  PLANET_STAR = $18;             { TPlanet.CurrentStar }
  PLANET_COALITION = $75;        { TPlanet.IsCoalitionOwned }
  PLANET_OWNER = $74;
  PLANET_RACE = $76;
  PLANET_GOV = $77;
  PLANET_GOODS = $78;            { TPlanet.Goods[8], 16 bytes each }
  STAR_POSITION = $14;           { TStar.Position: two Singles }
  GOODS_STRIDE = $10;
  GOODS_PARAM_STRIDE = $30;
  GOODS_AVERAGE = $14;
  LIST_ITEMS = $04;
  LIST_COUNT = $08;              { TList.FCount }
  GAL_TRANSPORTS = $48;          { TGalaxy.TransportCount }
  GAL_TURN = $4C;                { TGalaxy.CurrentTurn }
  GAL_NEWS = $C0;                { TGalaxy.PlanetNews: TList }
  GAL_COALITION_DEFEATED = $148; { TGalaxy.CoalitionDefeatedTurn }
  NEWS_IMPRISONMENT = 40;        { TGalaxyNewsKind.news_imprisonment }
  SEEN_CAP = 4096;
  CYCLE_CAP = 4096;
  TRADE_EVENT_CAP = 16;

type
  TFnRoute = function(Self: Pointer): Pointer; register;
  TFnTrade = procedure(Self: Pointer); register;
  TFnDamage = function(Self: Pointer): LongInt; register;
  TNpcSlot = record
    Key: LongWord;
    Cycle: TNpcCycleState;
    PendingExport: TGoodsCounts;
  end;
  PNpcSlot = ^TNpcSlot;
  TTradeLawEvent = record
    Good, Quantity, Action: LongInt;
    SaleGross: Int64;
    InitialIllegal, EffectiveIllegal: Boolean;
  end;
  PTradeLawContext = ^TTradeLawContext;
  TTradeLawContext = record
    Ship: Pointer;
    Previous: PTradeLawContext;
    Count, Dropped: LongInt;
    Events: array[0..TRADE_EVENT_CAP - 1] of TTradeLawEvent;
  end;
  TContrabandStat = record
    Calls, Quantity, Gross, Basis: array[0..1, 0..1, 0..NPC_GOODS - 1] of Int64;
    Legalized, Criminalized, Reconcile, Dropped, Unobserved, UnobservedQty,
      CashMismatch, CashResidual: Int64;
  end;

var
  gLog: PLogChannel = nil;
  gBuy, gSell: Pointer;
  gFiltering, gFilterOk: Boolean;
  gOrigRoute, gOrigTrade: Pointer;
  gGalaxyCell: PtrUInt = 0;
  gGoodsCell: PtrUInt = 0;
  gDamageFn: PtrUInt = 0;
  gHooksOk, gOn: Boolean;
  gPrisonOn: Boolean = False;
  gNewsSymbolsOk: Boolean = False;
  gRaceChance: array[0..4] of LongInt = (3, 1, 2, 2, 2);
  gGovFactor: array[0..7] of LongInt = (25, 150, 100, 100, 75, 100, 100, 100);
  gOrigLogic: Pointer = nil;
  gTrialOn: Boolean;
  gTrialPercent: LongInt = 50;
  gTrialMinGain: LongInt = 10;
  gTrialHomeWeight: LongInt = 90;
  gInterval: LongInt = 5;
  gTraceModulo: LongInt = 16;
  gStartTurn: LongInt = -1;
  gLastTurn: LongInt = -1;
  gStats: array[0..2] of TNpcStats;
  gCohortTrade: array[0..2, 0..1] of TNpcStats;
  gCohortObserved: array[0..2, 0..1] of LongInt;
  gIllegalBought, gIllegalSold: array[0..2, 0..NPC_GOODS - 1] of Int64;
  gIllegalBuyCalls, gIllegalSellCalls, gLawUnknown: array[0..2] of LongInt;
  gContraband: array[0..2, 0..2] of TContrabandStat;
  gActiveTrade: PTradeLawContext = nil;
  gCycleStats: array[0..2] of TNpcCycleStats;
  gCohortCycles: array[0..2, 0..1] of TNpcCycleStats;
  gCycleStarted: array[0..2] of LongInt;
  gCohortStarted: array[0..2, 0..1] of LongInt;
  gTrialEligible, gTrialChanged, gTrialNoGain: array[0..2] of LongInt;
  gSeen: array[0..SEEN_CAP - 1] of LongWord;
  gSlots: array[0..CYCLE_CAP - 1] of TNpcSlot;

function Field(p: Pointer; ofs: PtrUInt): Pointer; inline;
begin Result := PPointer(PtrUInt(p) + ofs)^; end;

function Number(p: Pointer; ofs: PtrUInt): LongInt; inline;
begin Result := PLongInt(PtrUInt(p) + ofs)^; end;

function ShipType(ship: Pointer): LongInt; inline;
begin Result := PByte(PtrUInt(ship) + TRANSPORT_TYPE)^; end;

function IsCoalitionPlanet(planet: Pointer): Boolean; inline;
begin Result := (planet <> nil) and (PByte(PtrUInt(planet) + PLANET_COALITION)^ <> 0); end;

function PlanetGoodLegal(planet: Pointer; good: LongInt; out known: Boolean): Boolean;
var owner: Byte;
begin
  known := False;
  Result := True;
  if planet = nil then Exit;
  owner := PByte(PtrUInt(planet) + PLANET_OWNER)^;
  if owner = 7 then begin known := True; Exit; end; { pirate planets allow all goods }
  known := GovRegime_GoodsLegal(good,
    PByte(PtrUInt(planet) + PLANET_RACE)^,
    PByte(PtrUInt(planet) + PLANET_GOV)^, Result);
end;

function Galaxy: Pointer; inline;
begin
  Result := nil;
  if gGalaxyCell <> 0 then Result := PPointer(gGalaxyCell)^;
end;

function CurrentTurn: LongInt;
var gal: Pointer;
begin
  Result := -1; gal := Galaxy;
  if PtrUInt(gal) >= $10000 then Result := Number(gal, GAL_TURN);
end;

function GalaxyTransportCount: LongInt;
var gal: Pointer;
begin
  Result := -1; gal := Galaxy;
  if PtrUInt(gal) >= $10000 then Result := Number(gal, GAL_TRANSPORTS);
end;

procedure ResetPeriod;
var i: LongInt;
begin
  for i := 0 to 2 do NpcStatsReset(gStats[i]);
  FillChar(gCohortTrade, SizeOf(gCohortTrade), 0);
  FillChar(gCohortObserved, SizeOf(gCohortObserved), 0);
  FillChar(gIllegalBought, SizeOf(gIllegalBought), 0);
  FillChar(gIllegalSold, SizeOf(gIllegalSold), 0);
  FillChar(gIllegalBuyCalls, SizeOf(gIllegalBuyCalls), 0);
  FillChar(gIllegalSellCalls, SizeOf(gIllegalSellCalls), 0);
  FillChar(gLawUnknown, SizeOf(gLawUnknown), 0);
  FillChar(gContraband, SizeOf(gContraband), 0);
  FillChar(gCycleStats, SizeOf(gCycleStats), 0);
  FillChar(gCohortCycles, SizeOf(gCohortCycles), 0);
  FillChar(gCycleStarted, SizeOf(gCycleStarted), 0);
  FillChar(gCohortStarted, SizeOf(gCohortStarted), 0);
  FillChar(gTrialEligible, SizeOf(gTrialEligible), 0);
  FillChar(gTrialChanged, SizeOf(gTrialChanged), 0);
  FillChar(gTrialNoGain, SizeOf(gTrialNoGain), 0);
  FillChar(gSeen, SizeOf(gSeen), 0);
end;

function ContrabandLine(typ, bucket, side, law, firstTurn, lastTurn: LongInt): AnsiString;
var g: LongInt; st: ^TContrabandStat;
    calls, qty, gross, basis: Int64;
begin
  st := @gContraband[typ, bucket];
  calls := 0; qty := 0; gross := 0; basis := 0;
  for g := 0 to NPC_GOODS - 1 do
  begin
    Inc(calls, st^.Calls[side, law, g]);
    Inc(qty, st^.Quantity[side, law, g]);
    Inc(gross, st^.Gross[side, law, g]);
    Inc(basis, st^.Basis[side, law, g]);
  end;
  Result := 'NPC_CONTRABAND v=1 turn=' + IntToStr(firstTurn) + '..' +
    IntToStr(lastTurn) + ' type=' + IntToStr(typ) +
    ' cohort=' + IntToStr(bucket - 1) +
    ' side=' + IntToStr(side) + ' illegal=' + IntToStr(law) +
    ' calls=' + IntToStr(calls) + ' qty=' + IntToStr(qty) +
    ' gross=' + IntToStr(gross) + ' basis=' + IntToStr(basis) +
    ' profit=' + IntToStr((gross - basis) * side) +
    ' legalized=' + IntToStr(st^.Legalized) +
    ' criminalized=' + IntToStr(st^.Criminalized) +
    ' reconcile=' + IntToStr(st^.Reconcile) +
    ' dropped=' + IntToStr(st^.Dropped) +
    ' unobserved=' + IntToStr(st^.Unobserved) +
    ' unobserved_qty=' + IntToStr(st^.UnobservedQty) +
    ' cash_mismatch=' + IntToStr(st^.CashMismatch) +
    ' cash_residual=' + IntToStr(st^.CashResidual);
  for g := 0 to NPC_GOODS - 1 do
    Result := Result + ' g' + IntToStr(g) + '=' +
      IntToStr(st^.Calls[side, law, g]) + '/' +
      IntToStr(st^.Quantity[side, law, g]) + '/' +
      IntToStr(st^.Gross[side, law, g]) + '/' +
      IntToStr(st^.Basis[side, law, g]);
end;

procedure FlushPeriod(last: LongInt);
var i, g, c, side, law, total: LongInt; lawLine, cohortLine: AnsiString;
begin
  if (not gOn) or (gStartTurn < 0) then Exit;
  total := GalaxyTransportCount;
  for i := 0 to 2 do
  begin
    LogAt(gLog, LV_INFO, NpcSummary(gStats[i], gStartTurn, last, i, total));
    LogAt(gLog, LV_INFO, NpcGoodsSummary(gStats[i], gStartTurn, last, i));
    lawLine := 'NPC_LAW v=1 turn=' + IntToStr(gStartTurn) + '..' +
      IntToStr(last) + ' type=' + IntToStr(i) +
      ' buy_calls=' + IntToStr(gIllegalBuyCalls[i]) +
      ' sell_calls=' + IntToStr(gIllegalSellCalls[i]) +
      ' unknown=' + IntToStr(gLawUnknown[i]);
    for g := 0 to NPC_GOODS - 1 do
      lawLine := lawLine + ' g' + IntToStr(g) + '=' +
        IntToStr(gIllegalBought[i, g]) + '/' + IntToStr(gIllegalSold[i, g]);
    LogAt(gLog, LV_INFO, lawLine);
    for side := 0 to 1 do
      for law := 0 to 1 do
        LogAt(gLog, LV_INFO, ContrabandLine(i, 0, side, law, gStartTurn, last));
    LogAt(gLog, LV_INFO, NpcCycleSummary(gCycleStats[i], gStartTurn, last, i) +
      ' started=' + IntToStr(gCycleStarted[i]));
    LogAt(gLog, LV_INFO, NpcCycleGoodsSummary(gCycleStats[i], gStartTurn, last, i));
  end;
  if gTrialOn then
  begin
    for i := 0 to 2 do
    begin
      LogAt(gLog, LV_INFO, 'NPC_TRIAL v=2 turn=' + IntToStr(gStartTurn) +
        '..' + IntToStr(last) + ' type=' + IntToStr(i) +
        ' percent=' + IntToStr(gTrialPercent) +
        ' eligible=' + IntToStr(gTrialEligible[i]) +
        ' changed=' + IntToStr(gTrialChanged[i]) +
        ' no_gain=' + IntToStr(gTrialNoGain[i]));
      LogAt(gLog, LV_INFO, NpcCycleSummary(gCohortCycles[i, 0], gStartTurn, last, i) +
        ' cohort=control started=' + IntToStr(gCohortStarted[i, 0]));
      LogAt(gLog, LV_INFO, NpcCycleSummary(gCohortCycles[i, 1], gStartTurn, last, i) +
        ' cohort=trial started=' + IntToStr(gCohortStarted[i, 1]));
      LogAt(gLog, LV_INFO, NpcCycleGoodsSummary(gCohortCycles[i, 0], gStartTurn, last, i) +
        ' cohort=control');
      LogAt(gLog, LV_INFO, NpcCycleGoodsSummary(gCohortCycles[i, 1], gStartTurn, last, i) +
        ' cohort=trial');
      for c := 0 to 1 do
      begin
        for side := 0 to 1 do
          for law := 0 to 1 do
            LogAt(gLog, LV_INFO,
              ContrabandLine(i, c + 1, side, law, gStartTurn, last));
        cohortLine := 'NPC_COHORT_GOODS v=1 turn=' +
          IntToStr(gStartTurn) + '..' + IntToStr(last) +
          ' type=' + IntToStr(i) + ' cohort=' + IntToStr(c) +
          ' observed=' + IntToStr(gCohortObserved[i, c]) +
          ' trade_calls=' + IntToStr(gCohortTrade[i, c].TradeCalls);
        for g := 0 to NPC_GOODS - 1 do
          cohortLine := cohortLine + ' g' + IntToStr(g) + '=' +
            IntToStr(gCohortTrade[i, c].Bought[g]) + '/' +
            IntToStr(gCohortTrade[i, c].Sold[g]);
        LogAt(gLog, LV_INFO, cohortLine);
      end;
    end;
  end;
end;

procedure AdvanceTurn(turn: LongInt);
begin
  if turn < 0 then Exit;
  if (gStartTurn < 0) or (turn < gLastTurn) then
  begin
    ResetPeriod;
    FillChar(gSlots, SizeOf(gSlots), 0);
    gStartTurn := (turn div gInterval) * gInterval;
    LogAt(gLog, LV_INFO, 'NPC_LOG v=3 start=' + IntToStr(gStartTurn) +
      ' interval=' + IntToStr(gInterval) + ' trace_mod=' + IntToStr(gTraceModulo) +
      ' trial=' + IntToStr(Ord(gTrialOn)) + ' trial_percent=' +
      IntToStr(gTrialPercent));
  end
  else if turn >= gStartTurn + gInterval then
  begin
    FlushPeriod(gStartTurn + gInterval - 1);
    ResetPeriod;
    gStartTurn := (turn div gInterval) * gInterval;
  end;
  gLastTurn := turn;
end;

procedure DailyObserver(galaxy: Pointer);
var turn: LongInt;
begin
  RebuildDay(galaxy);
  if not gOn or (galaxy = nil) or (galaxy <> Galaxy) or
    (gStartTurn < 0) then Exit;
  turn := Number(galaxy, GAL_TURN);
  if (turn >= gStartTurn + gInterval) and (gLastTurn < turn) then
  begin
    FlushPeriod(gStartTurn + gInterval - 1);
    ResetPeriod;
    gStartTurn := (turn div gInterval) * gInterval;
  end;
end;

function CycleSlot(id: LongWord): PNpcSlot;
var key: LongWord; slot, n: LongInt;
begin
  Result := nil;
  key := id + 1;
  if key = 0 then Exit;
  slot := LongInt((key * 2654435761) and (CYCLE_CAP - 1));
  for n := 0 to CYCLE_CAP - 1 do
  begin
    if gSlots[slot].Key = key then Exit(@gSlots[slot]);
    if gSlots[slot].Key = 0 then
    begin
      gSlots[slot].Key := key;
      Exit(@gSlots[slot]);
    end;
    slot := (slot + 1) and (CYCLE_CAP - 1);
  end;
end;

procedure MarkObserved(ship: Pointer; typ: LongInt);
var key: LongWord; slot, n: LongInt;
begin
  key := PLongWord(PtrUInt(ship) + SHIP_ID)^ + 1;
  if key = 0 then Exit;
  slot := LongInt((key * 2654435761) and (SEEN_CAP - 1));
  for n := 0 to SEEN_CAP - 1 do
  begin
    if gSeen[slot] = key then Exit;
    if gSeen[slot] = 0 then
    begin
      gSeen[slot] := key;
      Inc(gStats[typ].Observed);
      if gTrialOn and
        IsCoalitionPlanet(Field(ship, SHIP_HOME)) and
        (PByte(PtrUInt(ship) + SHIP_OWNER)^ <= 4) then
        Inc(gCohortObserved[typ, Ord(NpcTrialShip(key - 1, gTrialPercent))]);
      Exit;
    end;
    slot := (slot + 1) and (SEEN_CAP - 1);
  end;
end;

function ListCount(list: Pointer): LongInt;
begin
  Result := 0;
  if list <> nil then Result := Number(list, LIST_COUNT);
end;

function PlanetId(p: Pointer): LongInt;
begin
  Result := 0;
  if p <> nil then Result := Number(p, PLANET_ID);
end;

procedure CargoCosts(ship: Pointer; out costs: TGoodsCounts);
var g: LongInt;
begin
  for g := 0 to NPC_GOODS - 1 do
    costs[g] := Number(ship, SHIP_CARGO + g * GOODS_STRIDE + 4);
end;

procedure Snapshot(ship, planet: Pointer; out cargo, costs, stock: TGoodsCounts;
  out money: LongInt);
var g: LongInt;
begin
  money := Number(ship, SHIP_MONEY);
  for g := 0 to NPC_GOODS - 1 do
  begin
    cargo[g] := Number(ship, SHIP_CARGO + g * GOODS_STRIDE);
    costs[g] := Number(ship, SHIP_CARGO + g * GOODS_STRIDE + 4);
    stock[g] := Number(planet, PLANET_GOODS + g * GOODS_STRIDE);
  end;
end;

function AcceptGood(ship,p:Pointer; g:LongInt; const t:TPersonality):Boolean;
var known:Boolean; r,v,risk:LongInt;
begin
  if PlanetGoodLegal(p,g,known) or not known then Exit(True);
  r:=PByte(PtrUInt(p)+PLANET_RACE)^;
  v:=PByte(PtrUInt(p)+PLANET_GOV)^;
  risk:=0;
  if gPrisonOn and (r<=4) and (v<=7) then
    risk:=gRaceChance[r]*gGovFactor[v]*RiskFactor(p,ship) div 100;
  Result:=WillTrade(ship,p,g,risk,t);
  if detailedBehavior and gFiltering then BehaviorLog('law_check turn='+IntToStr(CurrentTurn)+
    ' ship='+IntToStr(Number(ship,SHIP_ID))+' planet='+IntToStr(PlanetId(p))+
    ' good='+IntToStr(g)+' risk_bp='+IntToStr(risk)+' law='+IntToStr(t.law)+
    ' accepted='+IntToStr(Ord(Result)))
end;

type TDeal=procedure(s:Pointer; good:Byte; qty:LongInt); register;
procedure FilterDeal(s:Pointer; good:Byte; qty:LongInt; buy:Boolean; orig:Pointer);
var p,home:Pointer; t:TPersonality; refuse:Boolean; cost,units,price,reason:LongInt;
begin
  if not behaviorEnabled or gFiltering or (gActiveTrade=nil) or
     (gActiveTrade^.Ship<>s) or (good>=NPC_GOODS) or (qty<=0) or not Personality(s,t) then
  begin TDeal(orig)(s,good,qty); Exit end;
  p:=Field(s,SHIP_PLANET);
  home:=Field(s,SHIP_HOME);
  gFiltering:=True;
  try
    if IsCoalitionPlanet(p) and IsCoalitionPlanet(home) then begin
      reason:=0;
      refuse:=not AcceptGood(s,p,good,t);
      if refuse then reason:=1;
      if buy and (home<>p) and not refuse then refuse:=not AcceptGood(s,home,good,t);
      if refuse and (reason=0) then reason:=2;
      if not buy and not refuse then begin
        cost:=Number(s,SHIP_CARGO+16*good+4);
        units:=Number(s,SHIP_CARGO+16*good);
        price:=Number(p,PLANET_GOODS+16*good+12);
        if (Int64(price)*units<cost) and (Number(s,SHIP_MONEY)>0) then begin
          refuse:=((LongWord(Number(s,SHIP_ID))*7919+LongWord(CurrentTurn)*37+good) mod 200)<LongWord(t.patience);
          if refuse then reason:=3;
          if detailedBehavior then BehaviorLog('loss_check turn='+IntToStr(CurrentTurn)+
            ' ship='+IntToStr(Number(s,SHIP_ID))+' planet='+IntToStr(PlanetId(p))+' good='+IntToStr(good)+
            ' cost='+IntToStr(cost)+' revenue='+IntToStr(Int64(price)*units)+' patience='+IntToStr(t.patience)+
            ' refused='+IntToStr(Ord(refuse)))
        end
      end;
      if refuse then begin
        RadioTrade(s,p,reason,good);
        BehaviorLog('refuse turn='+IntToStr(CurrentTurn)+' reason='+IntToStr(reason)+
          ' qty='+IntToStr(qty)+' planet='+IntToStr(PlanetId(p))+' ship='+IntToStr(Number(s,SHIP_ID))+' type='+IntToStr(ShipType(s))+
          ' buy='+IntToStr(Ord(buy))+' good='+IntToStr(good)+' law='+IntToStr(t.law));
        Exit
      end
    end;
    TDeal(orig)(s,good,qty)
  finally
    gFiltering:=False
  end
end;
procedure HkBuy(s:Pointer; good:Byte; qty:LongInt); register;
begin FilterDeal(s,good,qty,True,gBuy) end;
procedure HkSell(s:Pointer; good:Byte; qty:LongInt); register;
begin FilterDeal(s,good,qty,False,gSell) end;

function CandidateScore(ship, home, candidate: Pointer; typ: LongInt; out goods:Byte): Int64;
var m: TNpcRouteMarket; goodsTable, hereStar, thereStar: Pointer;
    g: LongInt; dx, dy: Double; known: Boolean; t:TPersonality;
begin
  goods:=0; Result := Low(Int64);
  if (home = nil) or (candidate = nil) or (gGoodsCell = 0) then Exit;
  goodsTable := PPointer(gGoodsCell)^;
  if goodsTable = nil then Exit;
  hereStar := Field(ship, SHIP_STAR);
  thereStar := Field(candidate, PLANET_STAR);
  if (hereStar = nil) or (thereStar = nil) then Exit;
  FillChar(m, SizeOf(m), 0);
  m.IncludeNarcotics:=Personality(ship,t);
  m.FreeSpace := Number(ship, SHIP_FREE);
  m.Money := Number(ship, SHIP_MONEY);
  m.HomePriceWeightPercent := gTrialHomeWeight;
  m.JumpRange := Number(ship, $C8);
  dx := PSingle(PtrUInt(hereStar) + STAR_POSITION)^ -
    PSingle(PtrUInt(thereStar) + STAR_POSITION)^;
  dy := PSingle(PtrUInt(hereStar) + STAR_POSITION + 4)^ -
    PSingle(PtrUInt(thereStar) + STAR_POSITION + 4)^;
  m.Distance := Sqrt(dx * dx + dy * dy);
  for g := 0 to NPC_GOODS - 1 do
  begin
    m.Cargo[g] := Number(ship, SHIP_CARGO + g * GOODS_STRIDE);
    m.CargoCost[g] := Number(ship, SHIP_CARGO + g * GOODS_STRIDE + 4);
    m.TargetStock[g] := Number(candidate, PLANET_GOODS + g * GOODS_STRIDE);
    m.TargetBuy[g] := Number(candidate, PLANET_GOODS + g * GOODS_STRIDE + 8);
    m.TargetSell[g] := Number(candidate, PLANET_GOODS + g * GOODS_STRIDE + 12);
    m.HomeSell[g] := Number(home, PLANET_GOODS + g * GOODS_STRIDE + 12);
    m.AveragePrice[g] := Number(goodsTable, g * GOODS_PARAM_STRIDE + GOODS_AVERAGE);
    if (m.AveragePrice[g] <= 0) or (m.AveragePrice[g] > 1000000) then Exit;
    if not NpcCanTradeGood(typ, g) then
    begin
      m.Cargo[g] := 0; m.CargoCost[g] := 0;
      m.TargetStock[g] := 0; m.TargetBuy[g] := 0;
      m.TargetSell[g] := 0; m.HomeSell[g] := 0;
      Continue;
    end;
    if m.IncludeNarcotics then begin
      if not AcceptGood(ship,candidate,g,t) then begin
        m.TargetBuy[g]:=0; m.TargetSell[g]:=0; m.Cargo[g]:=0; m.CargoCost[g]:=0
      end;
      if not AcceptGood(ship,home,g,t) then m.TargetBuy[g]:=0;
      { News only matters for an actionable deal in that specific good. }
      if ((PByte(PtrUInt(candidate)+$F8+g)^>0) and (m.Cargo[g]>0) and
          (Int64(m.TargetSell[g])*m.Cargo[g]>m.CargoCost[g])) or
         ((PByte(PtrUInt(candidate)+$100+g)^>0) and (m.TargetBuy[g]>0) and
          (m.TargetBuy[g]<m.AveragePrice[g]) and (m.TargetBuy[g]*100<m.HomeSell[g]*gTrialHomeWeight)) then
        goods:=goods or (1 shl g);
      Continue
    end;
    if not PlanetGoodLegal(candidate, g, known) then
    begin m.TargetBuy[g] := 0; m.TargetSell[g] := 0; end;
    if not PlanetGoodLegal(home, g, known) then m.HomeSell[g] := 0;
  end;
  Result := NpcRouteScore(m);
  if m.IncludeNarcotics then Result:=RoleScore(ship,candidate,t,Result);
end;

function ChooseTrialRoute(ship, home, last, vanilla: Pointer;
  count, id, turn, typ: LongInt): Pointer;
var queue, items, candidate, best: Pointer;
    n,key,bestKey,gain: LongInt; originalScore, bestScore, score,rawScore: Int64;
    rawBest,baseline:Pointer; goods:Byte; personal,relief,bestRelief:Boolean; amount:LongInt; t:TPersonality;
begin
  Result := vanilla;
  if (not gTrialOn) or
    (not NpcTrialShip(LongWord(id), gTrialPercent)) or
    (PByte(PtrUInt(ship) + SHIP_OWNER)^ > 4) or
    (not IsCoalitionPlanet(home)) or
    (last <> home) or (home = nil) or (vanilla = nil) or
    (count < 2) or (count > 64) or (gDamageFn = 0) then Exit;
  if (TFnDamage(Pointer(gDamageFn))(ship) and $FF) <> 0 then Exit;
  queue := Field(ship, SHIP_QUEUE);
  if queue = nil then Exit;
  items := Field(queue, LIST_ITEMS);
  if items = nil then Exit;
  originalScore := CandidateScore(ship, home, vanilla, typ, goods);
  if originalScore = Low(Int64) then Exit;
  Inc(gTrialEligible[typ]);
  personal:=Personality(ship,t);
  gain:=gTrialMinGain;
  if personal then begin
    gain:=gain*(150-t.enterprise) div 100;
    if gOn and (gTraceModulo>0) and (id mod gTraceModulo=0) then
      BehaviorLog('profile ship='+IntToStr(id)+' type='+IntToStr(typ)+' aggression='+IntToStr(t.aggression)+
        ' enterprise='+IntToStr(t.enterprise)+' law='+IntToStr(t.law)+' patience='+IntToStr(t.patience))
  end;
  rawBest:=vanilla; rawScore:=originalScore; bestKey:=0; bestRelief:=False;
  best := vanilla; bestScore := originalScore;
  for n := 0 to count - 1 do
  begin
    candidate := PPointer(PtrUInt(items) + PtrUInt(n) * SizeOf(Pointer))^;
    if (candidate = nil) or (candidate = home) or
      (not IsCoalitionPlanet(candidate)) then Continue;
    score := CandidateScore(ship, home, candidate, typ, goods);
    if score>rawScore then begin rawBest:=candidate; rawScore:=score end;
    key:=0; relief:=False;
    if personal and (score>0) then begin
      amount:=NewsBonus(ship,candidate,t,goods,key,relief);
      score:=NpcNewsScore(score,amount,relief);
      if detailedBehavior then BehaviorLog('candidate turn='+IntToStr(turn)+' ship='+IntToStr(id)+
        ' planet='+IntToStr(PlanetId(candidate))+' score='+IntToStr(score)+' bulletin='+IntToStr(-1-key))
    end;
    if score > bestScore then begin
      best := candidate; bestScore := score; bestKey:=key; bestRelief:=relief
    end;
  end;
  baseline:=rawBest;
  if (rawScore<=0) or ((originalScore>0) and (rawScore*100<=originalScore*(100+gain))) then baseline:=vanilla;
  if (bestScore<=0) or ((originalScore>0) and (bestScore*100<=originalScore*(100+gain))) then begin
    best:=vanilla; bestKey:=0
  end;
  if detailedBehavior and personal then BehaviorLog('decision turn='+IntToStr(turn)+' ship='+IntToStr(id)+
    ' type='+IntToStr(typ)+' vanilla='+IntToStr(PlanetId(vanilla))+' baseline='+IntToStr(PlanetId(baseline))+
    ' final='+IntToStr(PlanetId(best))+' gain='+IntToStr(gain)+' original='+IntToStr(originalScore)+
    ' raw_best='+IntToStr(rawScore)+' adjusted='+IntToStr(bestScore));
  if bestKey<>0 then begin
    if best<>baseline then ClaimNews(ship,best,bestKey);
    BehaviorLog('news_choice turn='+IntToStr(turn)+' id='+IntToStr(-1-bestKey)+' ship='+IntToStr(id)+
      ' shortage='+IntToStr(Ord(bestRelief))+' changed='+IntToStr(Ord(best<>baseline))+
      ' planet='+IntToStr(PlanetId(best))+' baseline='+IntToStr(PlanetId(baseline)))
  end;
  if best <> vanilla then
  begin
    Result := best;
    Inc(gTrialChanged[typ]);
    if LogOn(gLog, LV_TRACE) then
      LogAt(gLog, LV_TRACE, 'NPC_TRIAL_ROUTE v=1 turn=' + IntToStr(turn) +
        ' ship=' + IntToStr(id) + ' type=' + IntToStr(typ) +
        ' home=' + IntToStr(PlanetId(home)) +
        ' old=' + IntToStr(PlanetId(vanilla)) +
        ' new=' + IntToStr(PlanetId(best)) +
        ' old_score=' + IntToStr(originalScore) +
        ' new_score=' + IntToStr(bestScore) +
        ' candidates=' + IntToStr(count));
  end
  else Inc(gTrialNoGain[typ]);
end;

function HkRoute(Self: Pointer): Pointer; register;
var typ, turn, count, kind, id: LongInt; home, last, star, vanilla: Pointer;
    slot: PNpcSlot; costs: TGoodsCounts;
begin
  if (not gOn and not gTrialOn) or (Self = nil) then Exit(TFnRoute(gOrigRoute)(Self));
  typ := ShipType(Self);
  if (typ < 0) or (typ > 2) then Exit(TFnRoute(gOrigRoute)(Self));
  count := ListCount(Field(Self, SHIP_QUEUE));
  home := Field(Self, SHIP_HOME);
  last := Field(Self, SHIP_LAST_PLANET);
  star := Field(Self, SHIP_STAR);
  vanilla := TFnRoute(gOrigRoute)(Self);
  Result := vanilla;
  turn := CurrentTurn;
  if turn < 0 then Exit;
  if gOn then begin AdvanceTurn(turn); MarkObserved(Self,typ) end;
  id := Number(Self, SHIP_ID);
  Result := ChooseTrialRoute(Self, home, last, vanilla, count, id, turn, typ);
  if not gOn then Exit;
  kind := 0;
  if Result <> nil then
    if Result = home then kind := 1
    else if Field(Result, PLANET_STAR) = star then kind := 2
    else kind := 3;
  NpcRouteAdd(gStats[typ], count, kind);
  if (last = home) and (home <> nil) and (Result <> nil) and
    (Result <> home) then
  begin
    slot := CycleSlot(LongWord(id));
    if (slot <> nil) and (not slot^.Cycle.Active) then
    begin
      CargoCosts(Self, costs);
      NpcCycleStart(slot^.Cycle, turn, PlanetId(home), PlanetId(Result),
        Number(Self, SHIP_MONEY), costs, slot^.PendingExport);
      slot^.Cycle.Comparable := IsCoalitionPlanet(home) and
        (PByte(PtrUInt(Self) + SHIP_OWNER)^ <= 4);
      slot^.Cycle.TrialGroup := slot^.Cycle.Comparable and gTrialOn and
        NpcTrialShip(LongWord(id), gTrialPercent);
      Inc(gCycleStarted[typ]);
      if slot^.Cycle.Comparable and gTrialOn then
        Inc(gCohortStarted[typ, Ord(slot^.Cycle.TrialGroup)]);
      FillChar(slot^.PendingExport, SizeOf(slot^.PendingExport), 0);
    end;
  end;
  if (gTraceModulo > 0) and (id mod gTraceModulo = 0) and LogOn(gLog, LV_TRACE) then
    LogAt(gLog, LV_TRACE, 'NPC_ROUTE v=1 turn=' + IntToStr(turn) +
      ' ship=' + IntToStr(id) + ' type=' + IntToStr(typ) +
      ' from=' + IntToStr(PlanetId(last)) + ' to=' + IntToStr(PlanetId(Result)) +
      ' candidates=' + IntToStr(count) + ' kind=' + IntToStr(kind) +
      ' trial=' + IntToStr(Ord(gTrialOn and
        IsCoalitionPlanet(home) and
        NpcTrialShip(LongWord(id), gTrialPercent))));
end;

procedure ObserveTradeLaw(ship: Pointer; action, good, quantity: LongInt;
  saleGross: Int64; initialIllegal, effectiveIllegal: Boolean);
var ctx: PTradeLawContext; n: LongInt;
begin
  if behaviorEnabled and not effectiveIllegal then TradeTerritory(ship,action,good,quantity);
  ctx := gActiveTrade;
  if ((not gOn) and (not gPrisonOn) and not behaviorEnabled) or (ctx = nil) or (ctx^.Ship <> ship) then Exit;
  n := ctx^.Count;
  if n >= TRADE_EVENT_CAP then begin Inc(ctx^.Dropped); Exit; end;
  ctx^.Events[n].Good := good;
  ctx^.Events[n].Quantity := quantity;
  ctx^.Events[n].Action := action;
  ctx^.Events[n].SaleGross := saleGross;
  ctx^.Events[n].InitialIllegal := initialIllegal;
  ctx^.Events[n].EffectiveIllegal := effectiveIllegal;
  Inc(ctx^.Count);
end;

procedure AddContrabandEvent(var stat: TContrabandStat;
  const ev: TTradeLawEvent; gross, basis: Int64; reconcile: Boolean);
var side, law: LongInt;
begin
  side := Ord(ev.Action = 48);
  law := Ord(ev.EffectiveIllegal);
  Inc(stat.Calls[side, law, ev.Good]);
  Inc(stat.Quantity[side, law, ev.Good], ev.Quantity);
  Inc(stat.Gross[side, law, ev.Good], gross);
  Inc(stat.Basis[side, law, ev.Good], basis);
  if ev.InitialIllegal and not ev.EffectiveIllegal then Inc(stat.Legalized)
  else if not ev.InitialIllegal and ev.EffectiveIllegal then Inc(stat.Criminalized);
  if reconcile then Inc(stat.Reconcile);
end;

procedure AccountContraband(typ, cohort: LongInt; const ctx: TTradeLawContext;
  const beforeCargo, afterCargo, beforeCost, afterCost: TGoodsCounts;
  moneyBefore, moneyAfter: LongInt);
var i, j, g, side, eventQty, cargoDelta: LongInt;
    gross, basis, expectedCash, residual: Int64; mismatch: Boolean;
begin
  expectedCash := 0;
  for g := 0 to NPC_GOODS - 1 do
  begin
    cargoDelta := afterCargo[g] - beforeCargo[g];
    if cargoDelta = 0 then Continue;
    eventQty := 0;
    for j := 0 to ctx.Count - 1 do
      if (ctx.Events[j].Good = g) and
        ((cargoDelta > 0) = (ctx.Events[j].Action = 47)) then
        Inc(eventQty, ctx.Events[j].Quantity);
    if eventQty = 0 then
    begin
      Inc(gContraband[typ, 0].Unobserved);
      Inc(gContraband[typ, 0].UnobservedQty, Abs(cargoDelta));
      if cohort >= 0 then
      begin
        Inc(gContraband[typ, cohort + 1].Unobserved);
        Inc(gContraband[typ, cohort + 1].UnobservedQty, Abs(cargoDelta));
      end;
    end;
  end;
  for i := 0 to ctx.Count - 1 do
  begin
    g := ctx.Events[i].Good;
    side := Ord(ctx.Events[i].Action = 48);
    eventQty := 0;
    for j := 0 to ctx.Count - 1 do
      if (ctx.Events[j].Good = g) and
        (Ord(ctx.Events[j].Action = 48) = side) then
        Inc(eventQty, ctx.Events[j].Quantity);
    cargoDelta := afterCargo[g] - beforeCargo[g];
    if side = 1 then cargoDelta := -cargoDelta;
    mismatch := (eventQty <> cargoDelta) or (eventQty <= 0);
    if side = 0 then
    begin
      gross := afterCost[g] - beforeCost[g];
      if gross < 0 then begin gross := 0; mismatch := True; end;
      basis := 0;
    end
    else
    begin
      gross := ctx.Events[i].SaleGross;
      basis := beforeCost[g] - afterCost[g];
      if basis < 0 then begin basis := 0; mismatch := True; end;
    end;
    if (side = 0) and (eventQty > 0) then
      gross := gross * ctx.Events[i].Quantity div eventQty;
    if (side = 1) and (eventQty > 0) then
      basis := basis * ctx.Events[i].Quantity div eventQty;
    if side = 0 then Dec(expectedCash, gross)
    else Inc(expectedCash, gross);
    AddContrabandEvent(gContraband[typ, 0], ctx.Events[i], gross, basis, mismatch);
    if cohort >= 0 then
      AddContrabandEvent(gContraband[typ, cohort + 1], ctx.Events[i],
        gross, basis, mismatch);
  end;
  Inc(gContraband[typ, 0].Dropped, ctx.Dropped);
  if cohort >= 0 then Inc(gContraband[typ, cohort + 1].Dropped, ctx.Dropped);
  residual := Int64(moneyAfter) - moneyBefore - expectedCash;
  if residual <> 0 then
  begin
    Inc(gContraband[typ, 0].CashMismatch);
    Inc(gContraband[typ, 0].CashResidual, residual);
    if cohort >= 0 then
    begin
      Inc(gContraband[typ, cohort + 1].CashMismatch);
      Inc(gContraband[typ, cohort + 1].CashResidual, residual);
    end;
  end;
end;

type TFnOrderNone = procedure(Self: Pointer; silent: LongBool); register;
     TFnPlayer = function: Pointer; register;
     TFnShipBool = function(Self: Pointer): Byte; register;
     TFnAddNews = procedure(Self: Pointer; newsType: Byte; text: WideString); register;

function ReplaceNewsToken(const source, token, value: WideString): WideString;
var i: LongInt;
begin
  Result := '';
  i := 1;
  while i <= Length(source) do
  begin
    if Copy(source, i, Length(token)) = token then
    begin
      Result := Result + value;
      Inc(i, Length(token));
    end
    else
    begin
      Result := Result + source[i];
      Inc(i);
    end;
  end;
end;

procedure AddPrisonNews(ship, planet, origin: Pointer; days, good: LongInt);
var key, message, goodName, role: WideString; raw, player, gal, newsList: Pointer;
    beforeCount, afterCount, originRace, variant, typ: LongInt;
begin
  if not gNewsSymbolsOk then Exit;
  typ := ShipType(ship);
  case typ of
    0: key := 'Transport';
    1: key := 'Liner';
    2: key := 'Diplomat';
  else Exit;
  end;
  variant := LongInt((LongWord(Number(ship, SHIP_ID)) +
    LongWord(CurrentTurn div 10)) and 1);
  originRace := -1;
  if origin <> nil then
  begin
    originRace := PByte(PtrUInt(origin) + PLANET_RACE)^;
    if (originRace > 4) or
      not (PByte(PtrUInt(origin) + PLANET_OWNER)^ in [0..4, 7]) then
      originRace := -1;
  end;
  if originRace >= 0 then
    key := 'RaceGood.G' + WideString(IntToStr(good)) +
      'R' + WideString(IntToStr(originRace)) + 'V' +
      WideString(IntToStr(variant))
  else if variant <> 0 then key := key + '1';
  raw := LangGetStr('GalaxyNews.GoToPrison.' + key);
  if (raw = nil) and (originRace >= 0) then
  begin
    case typ of
      0: key := 'Transport';
      1: key := 'Liner';
      2: key := 'Diplomat';
    end;
    if variant <> 0 then key := key + '1';
    raw := LangGetStr('GalaxyNews.GoToPrison.' + key);
    originRace := -1;
  end;
  if raw = nil then
  begin
    LogProblem(gLog, 'missing prison news text: ' + AnsiString(key));
    Exit;
  end;
  message := WideString(PWideChar(raw));
  if message = '' then Exit; { TGalaxy.AddPlanetNews raises on an empty string }
  raw := LangGetStr('SolNPC.Prison.GoodInstrumental.' + WideString(IntToStr(good)));
  if raw = nil then raw := LangGetStr('SolNPC.Prison.GoodInstrumental.Default');
  if raw = nil then
  begin
    LogProblem(gLog, 'missing prison good text: ' + IntToStr(good));
    Exit;
  end;
  goodName := WideString(PWideChar(raw));
  if goodName = '' then Exit;
  raw := LangGetStr('SolNPC.Prison.ShipRole.' + WideString(IntToStr(typ)));
  role := '';
  if raw <> nil then role := WideString(PWideChar(raw));
  if (originRace >= 0) and (role = '') then Exit;
  message := ReplaceNewsToken(message, '<Name>', PWideString(PtrUInt(ship) + SHIP_NAME)^);
  message := ReplaceNewsToken(message, '<Planet>', PWideString(PtrUInt(planet) + PLANET_NAME)^);
  message := ReplaceNewsToken(message, '<Month>', WideString(IntToStr(days div 30)));
  message := ReplaceNewsToken(message, '<Good>', goodName);
  message := ReplaceNewsToken(message, '<Role>', role);
  gal := Galaxy;
  if gal = nil then Exit;
  newsList := Field(gal, GAL_NEWS);
  beforeCount := -1;
  if newsList <> nil then beforeCount := Number(newsList, LIST_COUNT);
  player := TFnPlayer(Pointer(GeSym('F_Player')))();
  if (player <> nil) and (Field(player, SHIP_STAR) = Field(ship, SHIP_STAR)) and
    (TFnShipBool(Pointer(GeSym('F_TShip_InNormalSpace')))(player) <> 0) and
    (Number(gal, GAL_COALITION_DEFEATED) = 0) then
    TFnAddNews(Pointer(GeSym('F_TGalaxy_AddPlanetNewsWithPlayerBubble')))(
      gal, NEWS_IMPRISONMENT, message)
  else
    TFnAddNews(Pointer(GeSym('F_TGalaxy_AddPlanetNews')))(
      gal, NEWS_IMPRISONMENT, message);
  newsList := Field(gal, GAL_NEWS);
  afterCount := -1;
  if newsList <> nil then afterCount := Number(newsList, LIST_COUNT);
  LogAt(gLog, LV_INFO, 'NPC_PRISON_NEWS v=1 turn=' + IntToStr(CurrentTurn) +
    ' ship=' + IntToStr(Number(ship, SHIP_ID)) +
    ' key=' + AnsiString(key) + ' good=' + IntToStr(good) +
    ' origin_race=' + IntToStr(originRace) +
    ' origin_planet=' + IntToStr(PlanetId(origin)) +
    ' kind=' + IntToStr(NEWS_IMPRISONMENT) +
    ' before=' + IntToStr(beforeCount) + ' after=' + IntToStr(afterCount) +
    ' text_len=' + IntToStr(Length(message)));
end;

function PrisonRemaining(ship: Pointer): LongInt; inline;
begin
  Result := NpcPrison_Decode(Number(ship, SHIP_PRISON));
end;

function PrisonBeforeLogic(ship: Pointer): Boolean;
var n: LongInt;
begin
  Result := False;
  if (not gPrisonOn) or (ship = nil) then Exit;
  n := PrisonRemaining(ship);
  if n >= 0 then Exit;
  if Field(ship, SHIP_PLANET) = nil then
  begin
    PLongInt(PtrUInt(ship) + SHIP_PRISON)^ := 0;
    Exit;
  end;
  PLongInt(PtrUInt(ship) + SHIP_PRISON)^ := NpcPrison_Encode(-n - 1);
  Result := True;
  if n = -1 then RadioTrade(ship,Field(ship,SHIP_PLANET),5,-1);
  if n = -1 then
    LogAt(gLog, LV_INFO, 'NPC_PRISON_RELEASE v=1 turn=' +
      IntToStr(CurrentTurn) + ' ship=' + IntToStr(Number(ship, SHIP_ID)) +
      ' planet=' + IntToStr(PlanetId(Field(ship, SHIP_PLANET))));
end;

procedure PrisonAfterLogic(ship: Pointer);
begin
  if gPrisonOn and (ship <> nil) and (PrisonRemaining(ship) < 0) and
    (Field(ship, SHIP_PLANET) <> nil) and (GeSym('F_ShipChangeState') <> 0) then
    TFnOrderNone(Pointer(GeSym('F_ShipChangeState')))(ship, True);
end;

procedure HkLogic(Self: Pointer); register;
begin
  RebuildTransit(Self);
  if raidOn then RaidTransit(Self);
  if PrisonBeforeLogic(Self) then Exit;
  if raidOn then RaidVisitCheck(Self);
  TFnTrade(gOrigLogic)(Self);
  PrisonAfterLogic(Self);
end;

procedure TryArrest(ship, planet: Pointer; const ctx: TTradeLawContext);
var race, gov, chanceBp, days, i, turn, good, g: LongInt;
    h: LongWord; quantity, bought, sold: array[0..NPC_GOODS - 1] of Int64;
    origin: Pointer;
begin
  if not gPrisonOn or (ship = nil) or not IsCoalitionPlanet(planet) or
    (Number(ship, SHIP_PRISON) <> 0) or
    (PByte(PtrUInt(ship) + SHIP_ABSOLUTE_ORDER)^ <> 0) then Exit;
  race := PByte(PtrUInt(planet) + PLANET_RACE)^;
  gov := PByte(PtrUInt(planet) + PLANET_GOV)^;
  if (race > 4) or (gov > 7) then Exit;
  FillChar(quantity, SizeOf(quantity), 0);
  FillChar(bought, SizeOf(bought), 0);
  FillChar(sold, SizeOf(sold), 0);
  for i := 0 to ctx.Count - 1 do
    if ctx.Events[i].EffectiveIllegal and (ctx.Events[i].Quantity > 0) then
    begin
      g := ctx.Events[i].Good;
      if (g >= 0) and (g < NPC_GOODS) then
      begin
        Inc(quantity[g], ctx.Events[i].Quantity);
        if ctx.Events[i].Action = 47 then
          Inc(bought[g], ctx.Events[i].Quantity)
        else if ctx.Events[i].Action = 48 then
          Inc(sold[g], ctx.Events[i].Quantity);
      end;
    end;
  good := -1;
  for g := 0 to NPC_GOODS - 1 do
    if (quantity[g] > 0) and
      ((good < 0) or (quantity[g] > quantity[good])) then good := g;
  if good < 0 then Exit;
  if bought[good] >= sold[good] then origin := planet
  else
  begin
    origin := Field(ship, SHIP_LAST_PLANET);
    if origin = planet then origin := nil;
  end;
  chanceBp := gRaceChance[race] * gGovFactor[gov] * RiskFactor(planet,ship) div 100;
  if chanceBp > 10000 then chanceBp := 10000;
  if chanceBp <= 0 then Exit;
  turn := CurrentTurn;
  h := LongWord(Number(ship, SHIP_ID)) * 2654435761 +
    LongWord(PlanetId(planet)) * 2246822519 + LongWord(turn) * 3266489917;
  h := (h xor (h shr 16)) * 2246822519;
  if detailedBehavior then BehaviorLog('customs turn='+IntToStr(turn)+' ship='+IntToStr(Number(ship,SHIP_ID))+
    ' planet='+IntToStr(PlanetId(planet))+' base_bp='+IntToStr(gRaceChance[race]*gGovFactor[gov])+
    ' chance_bp='+IntToStr(chanceBp)+' roll_bp='+IntToStr(h mod 10000)+' good='+IntToStr(good));
  if LongInt(h mod 10000) >= chanceBp then Exit;
  { Pirate imprisonment uses 61..140 days. Transports have no pirate career
    score, so use the same range with a separate stable roll. }
  h := (h xor (h shr 13)) * 3266489917;
  days := 61 + LongInt(h mod 80);
  PLongInt(PtrUInt(ship) + SHIP_PRISON)^ := NpcPrison_Encode(days);
  ReputationEvent(planet,ship,-arrestPenalty,False);
  try
    AddPrisonNews(ship, planet, origin, days, good);
  except
    on E: Exception do LogProblem(gLog, 'prison news failed: ' + E.Message);
  end;
  LogAt(gLog, LV_INFO, 'NPC_PRISON_ARREST v=1 turn=' + IntToStr(turn) +
    ' ship=' + IntToStr(Number(ship, SHIP_ID)) +
    ' type=' + IntToStr(ShipType(ship)) +
    ' good=' + IntToStr(good) + ' good_qty=' + IntToStr(quantity[good]) +
    ' source=' + IntToStr(Ord(bought[good] >= sold[good])) +
    ' origin=' + IntToStr(PlanetId(origin)) +
    ' planet=' + IntToStr(PlanetId(planet)) +
    ' race=' + IntToStr(race) + ' gov=' + IntToStr(gov) +
    ' chance_bp=' + IntToStr(chanceBp) + ' days=' + IntToStr(days));
end;

procedure Supply(ship,p:Pointer; const ctx:TTradeLawContext);
var i:LongInt; supplied:Boolean;
begin
  if not behaviorEnabled or (ctx.Dropped<>0) then Exit;
  supplied:=False;
  for i:=0 to ctx.Count-1 do with ctx.Events[i] do begin
    if EffectiveIllegal then Exit;
    if (Action=48) and (Quantity>=10) and (Good>=0) and (Good<NPC_GOODS) then begin
      if PByte(p)[$F8+Good]<>0 then begin
        supplied:=True;
        RadioTrade(ship,p,4,Good)
      end else RadioTrade(ship,p,0,Good)
    end
  end;
  if supplied then ReputationEvent(p,ship,1,True)
end;

procedure HkTrade(Self: Pointer); register;
var typ, turn, id, mb, ma, g, delta: LongInt;
    planet, home: Pointer;
    bc, ac, bk, ak, bs, ast, imported: TGoodsCounts;
    illegal, lawKnown: array[0..NPC_GOODS - 1] of Boolean;
    known, anyIllegalBuy, anyIllegalSell: Boolean;
    tradeProfit, cycleProfit, wealthDelta: Int64;
    cohort: LongInt;
    lawCtx: TTradeLawContext; traits:TPersonality;
    copyCycle: TNpcCycleState;
    slot: PNpcSlot;
    trace: AnsiString;
begin
  if ((not gOn) and (not gPrisonOn) and not behaviorEnabled) or (Self = nil) then begin TFnTrade(gOrigTrade)(Self); Exit; end;
  typ := ShipType(Self);
  planet := Field(Self, SHIP_PLANET);
  if (typ < 0) or (typ > 2) or (planet = nil) then
  begin TFnTrade(gOrigTrade)(Self); Exit; end;
  home := Field(Self, SHIP_HOME);
  for g := 0 to NPC_GOODS - 1 do
  begin
    illegal[g] := not PlanetGoodLegal(planet, g, known);
    lawKnown[g] := known;
  end;
  if detailedBehavior and Personality(Self,traits) then
    BehaviorLog('traits turn='+IntToStr(CurrentTurn)+' ship='+IntToStr(Number(Self,SHIP_ID))+
      ' type='+IntToStr(typ)+' home='+IntToStr(PlanetId(home))+' planet='+IntToStr(PlanetId(planet))+
      ' aggression='+IntToStr(traits.aggression)+' enterprise='+IntToStr(traits.enterprise)+
      ' law='+IntToStr(traits.law)+' patience='+IntToStr(traits.patience)+
      ' risk_factor='+IntToStr(RiskFactor(planet,Self)));
  Snapshot(Self, planet, bc, bk, bs, mb);
  FillChar(lawCtx, SizeOf(lawCtx), 0);
  lawCtx.Ship := Self;
  lawCtx.Previous := gActiveTrade;
  gActiveTrade := @lawCtx;
  try
    TFnTrade(gOrigTrade)(Self);
  finally
    gActiveTrade := lawCtx.Previous;
  end;
  if Field(Self, SHIP_PLANET) <> planet then Exit;     { a script changed location: do not dereference the old planet }
  Snapshot(Self, planet, ac, ak, ast, ma);
  turn := CurrentTurn;
  if turn < 0 then Exit;
  Supply(Self,planet,lawCtx);
  TryArrest(Self, planet, lawCtx);
  if not gOn then Exit;
  AdvanceTurn(turn);
  MarkObserved(Self, typ);
  id := Number(Self, SHIP_ID);
  cohort := -1;
  if gTrialOn and IsCoalitionPlanet(home) and
    (PByte(PtrUInt(Self) + SHIP_OWNER)^ <= 4) then
  begin
    cohort := Ord(NpcTrialShip(LongWord(id), gTrialPercent));
    NpcTradeAdd(gCohortTrade[typ, cohort], bc, ac, bs, ast, mb, ma);
  end;
  NpcTradeAdd(gStats[typ], bc, ac, bs, ast, mb, ma);
  AccountContraband(typ, cohort, lawCtx, bc, ac, bk, ak, mb, ma);
  if (gTraceModulo > 0) and (id mod gTraceModulo = 0) and
    LogOn(gLog, LV_TRACE) then
    for g := 0 to lawCtx.Count - 1 do
      LogAt(gLog, LV_TRACE, 'NPC_TRADE_LAW_EVENT v=1 turn=' +
        IntToStr(turn) + ' ship=' + IntToStr(id) +
        ' type=' + IntToStr(typ) + ' cohort=' + IntToStr(cohort) +
        ' planet=' + IntToStr(PlanetId(planet)) +
        ' home=' + IntToStr(Ord(planet = home)) +
        ' side=' + IntToStr(Ord(lawCtx.Events[g].Action = 48)) +
        ' good=' + IntToStr(lawCtx.Events[g].Good) +
        ' qty=' + IntToStr(lawCtx.Events[g].Quantity) +
        ' initial_illegal=' + IntToStr(Ord(lawCtx.Events[g].InitialIllegal)) +
        ' effective_illegal=' + IntToStr(Ord(lawCtx.Events[g].EffectiveIllegal)) +
        ' sale_gross=' + IntToStr(lawCtx.Events[g].SaleGross));
  anyIllegalBuy := False; anyIllegalSell := False;
  for g := 0 to NPC_GOODS - 1 do
  begin
    delta := ac[g] - bc[g];
    if not lawKnown[g] then begin if delta <> 0 then Inc(gLawUnknown[typ]); Continue; end;
    if not illegal[g] then Continue;
    if delta > 0 then
    begin Inc(gIllegalBought[typ, g], delta); anyIllegalBuy := True; end
    else if delta < 0 then
    begin Inc(gIllegalSold[typ, g], -delta); anyIllegalSell := True; end;
  end;
  if anyIllegalBuy then Inc(gIllegalBuyCalls[typ]);
  if anyIllegalSell then Inc(gIllegalSellCalls[typ]);
  tradeProfit := NpcTradeProfit(bk, ak, mb, ma);
  slot := CycleSlot(LongWord(id));
  if slot <> nil then
  begin
    if planet = home then
    begin
      if slot^.Cycle.Active then
      begin
        if gTrialOn and slot^.Cycle.Comparable then
        begin
          cohort := Ord(slot^.Cycle.TrialGroup);
          copyCycle := slot^.Cycle;
          NpcCycleFinish(copyCycle, turn, ma, ak, bc, ac,
            tradeProfit, gCohortCycles[typ, cohort], imported, cycleProfit, wealthDelta);
        end;
        NpcCycleFinish(slot^.Cycle, turn, ma, ak, bc, ac,
          tradeProfit, gCycleStats[typ], imported, cycleProfit, wealthDelta);
        if (gTraceModulo > 0) and (id mod gTraceModulo = 0) and
          LogOn(gLog, LV_TRACE) then
        begin
          trace := 'NPC_CYCLE_EVENT v=1 turn=' + IntToStr(turn) +
            ' ship=' + IntToStr(id) + ' type=' + IntToStr(typ) +
            ' cohort=' + IntToStr(cohort) +
            ' home=' + IntToStr(slot^.Cycle.HomeId) +
            ' first_target=' + IntToStr(slot^.Cycle.FirstTargetId) +
            ' days=' + IntToStr(turn - slot^.Cycle.StartTurn) +
            ' away_calls=' + IntToStr(slot^.Cycle.AwayTradeCalls) +
            ' trade_profit=' + IntToStr(cycleProfit) +
            ' wealth_delta=' + IntToStr(wealthDelta) + ' export_import=';
          for g := 0 to NPC_GOODS - 1 do
            trace := trace + IntToStr(g) + ':' +
              IntToStr(slot^.Cycle.Exported[g]) + '/' + IntToStr(imported[g]) + ',';
          LogAt(gLog, LV_TRACE, trace);
        end;
      end;
      for g := 0 to NPC_GOODS - 1 do
      begin
        delta := ac[g] - bc[g];
        if delta > 0 then Inc(slot^.PendingExport[g], delta)
        else if delta < 0 then
        begin
          Inc(slot^.PendingExport[g], delta);
          if slot^.PendingExport[g] < 0 then slot^.PendingExport[g] := 0;
        end;
      end;
    end
    else if slot^.Cycle.Active then
      NpcCycleAwayTrade(slot^.Cycle, bc, ac, tradeProfit);
  end;
  if (gTraceModulo > 0) and (id mod gTraceModulo = 0) and LogOn(gLog, LV_TRACE) then
  begin
    trace := 'NPC_TRADE v=2 turn=' + IntToStr(turn) + ' ship=' + IntToStr(id) +
      ' type=' + IntToStr(typ) + ' planet=' + IntToStr(PlanetId(planet)) +
      ' cohort=' + IntToStr(cohort) +
      ' home=' + IntToStr(Ord(planet = home)) +
      ' cash=' + IntToStr(mb) + '/' + IntToStr(ma) +
      ' book=' + IntToStr(NpcCargoCost(bk)) + '/' +
      IntToStr(NpcCargoCost(ak)) + ' profit=' + IntToStr(tradeProfit) + ' cargo=';
    for g := 0 to NPC_GOODS - 1 do
    begin
      delta := ac[g] - bc[g];
      if delta <> 0 then trace := trace + IntToStr(g) + ':' + IntToStr(delta) + ',';
    end;
    trace := trace + ' illegal=';
    for g := 0 to NPC_GOODS - 1 do
      if illegal[g] and lawKnown[g] and (ac[g] <> bc[g]) then
        trace := trace + IntToStr(g) + ':' + IntToStr(ac[g] - bc[g]) + ',';
    LogAt(gLog, LV_TRACE, trace);
  end;
end;

procedure OnLangReload;
var v, i: LongInt;
begin
  PiratePlanetsReload;
  gOn := False; gTrialOn := False; gPrisonOn := False;
  gStartTurn := -1; gLastTurn := -1;
  ResetPeriod;
  FillChar(gSlots, SizeOf(gSlots), 0);
  if not gHooksOk then Exit;
  gPrisonOn := LangGetInt('SolNPC.Prison.Enable', 0) = 1;
  for i := 0 to 4 do
  begin
    v := LangGetInt('SolNPC.Prison.RaceChance.' + IntToStr(i), gRaceChance[i]);
    if (v >= 0) and (v <= 100) then gRaceChance[i] := v;
  end;
  for i := 0 to 7 do
  begin
    v := LangGetInt('SolNPC.Prison.GovFactor.' + IntToStr(i), gGovFactor[i]);
    if (v >= 0) and (v <= 300) then gGovFactor[i] := v;
  end;
  v := LangGetInt('SolNPC.Log.IntervalDays', 5);
  if (v < 1) or (v > 30) then v := 5;
  gInterval := v;
  v := LangGetInt('SolNPC.Log.TraceModulo', 16);
  if (v <> 0) and (v <> 1) and ((v < 8) or (v > 256)) then v := 16;
  gTraceModulo := v;
  gOn := LangGetInt('SolNPC.Log.Enable', 0) = 1;
  v := LangGetInt('SolNPC.Trial.Percent', 50);
  if (v < 1) or (v > 100) then v := 50;
  gTrialPercent := v;
  v := LangGetInt('SolNPC.Trial.MinGainPercent', 10);
  if (v < 0) or (v > 100) then v := 10;
  gTrialMinGain := v;
  v := LangGetInt('SolNPC.Trial.HomePriceWeightPercent', 90);
  if (v < 50) or (v > 100) then v := 90;
  gTrialHomeWeight := v;
  gTrialOn := (gDamageFn <> 0) and (gGoodsCell <> 0) and
    (LangGetInt('SolNPC.Trial.Enable', 0) = 1);
  BehaviorReload(gTrialPercent,gTrialOn and gFilterOk);
  RaidReload;
  RebuildReload;
  { With Behavior off keep the original Trial/Log enablement exactly. }
  if not behaviorEnabled and not gOn then gTrialOn:=False;
  if gOn and (LangGetInt('SolNPC.Trial.Enable', 0) = 1) and
    (not gTrialOn) then
    LogProblem(gLog, 'trial requested but market or damage symbol missing -> logging only');
end;

function NpcTransportLog_Install: Boolean;
var routeOk, tradeOk, logicOk: Boolean; slot: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('SolNPC');
  if not GeSymsOk(['P_Galaxy', 'F_TransportSelectRepairOrTradePlanet',
    'F_TransportProcessTrading', 'VMTSLOT_TTRANSPORT', 'F_ShipChangeState']) then
  begin LogProblem(gLog, 'transport logging symbols missing -> disabled'); Exit; end;
  gNewsSymbolsOk := GeSymsOk(['F_Player', 'F_TShip_InNormalSpace',
    'F_TGalaxy_AddPlanetNews', 'F_TGalaxy_AddPlanetNewsWithPlayerBubble']);
  if not gNewsSymbolsOk then
    LogProblem(gLog, 'prison news symbols missing -> arrests continue without news');
  gGalaxyCell := GeSym('P_Galaxy');
  gDamageFn := GeSym('F_HasHullDamageOrBrokenEquippedItems');
  gGoodsCell := GeSym('G_GoodsParamsCell');
  routeOk := SolHookEntryAuto(Api, 'SolNPC.Route', GE_OWNER,
    GeSym('F_TransportSelectRepairOrTradePlanet'), '', @HkRoute, @gOrigRoute) = GH_OK;
  tradeOk := False;
  if routeOk then
    tradeOk := SolHookEntryAuto(Api, 'SolNPC.Trade', GE_OWNER,
      GeSym('F_TransportProcessTrading'), '', @HkTrade, @gOrigTrade) = GH_OK;
  gFilterOk:=GeSymsOk(['TShip.BuyGoodsFromLocation','TShip.SellGoodsToLocation']) and
    (SolHookEntryAuto(Api,'SolNPC.Buy',GE_OWNER,GeSym('TShip.BuyGoodsFromLocation'),'',@HkBuy,@gBuy)=GH_OK) and
    (SolHookEntryAuto(Api,'SolNPC.Sell',GE_OWNER,GeSym('TShip.SellGoodsToLocation'),'',@HkSell,@gSell)=GH_OK);
  logicOk := False;
  slot := GeSym('VMTSLOT_TTRANSPORT') + 4; { NextDayLogic follows NextDay }
  if tradeOk and (slot > 4) and (PPointer(slot)^ <> nil) then
    logicOk := SolHookPtr(Api, 'SolNPC.NextDayLogic', GE_OWNER,
      slot, PtrUInt(PPointer(slot)^), @HkLogic, @gOrigLogic) = GH_OK;
  if not (routeOk and tradeOk and logicOk) then
  begin LogProblem(gLog, 'transport logging hooks unavailable -> pass-through'); Exit; end;
  if not LangReload_Subscribe(@OnLangReload) then
  begin LogProblem(gLog, 'Lang reload unavailable -> transport logging disabled'); Exit; end;
  if not RaidInstall then LogProblem(gLog, 'raid hooks unavailable -> stock decisions');
  if not PiratePlanetsInstall then
    LogProblem(gLog, 'pirate planet hooks unavailable -> stock player relations');
  if not GalaxyTech_AddDailyObserver(@DailyObserver) then
  begin LogProblem(gLog, 'daily observer unavailable -> transport logging disabled'); Exit; end;
  if not MarketFlowLog_SetTradeObserver(@ObserveTradeLaw) then
  begin LogProblem(gLog, 'trade event observer unavailable -> contraband log disabled'); Exit; end;
  Transport_SetLogicObservers(@PrisonBeforeLogic, @PrisonAfterLogic);
  gHooksOk := True;
  Result := True;
end;

end.
