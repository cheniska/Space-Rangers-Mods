unit npc_transport_log;
{ Read-only baseline for standard transports, liners and diplomats.
  SolNPC.Log.Enable=1 activates it; absent key leaves both hooks as pass-through.
  All output uses the SolNPC channel of the standard SolHook.log. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface
function NpcTransportLog_Install: Boolean;

implementation
uses SysUtils, Math, gh_types, gh_client, sol_engine, sol_lang, sol_log,
  log_logic, lang_reload, npc_transport_diag_logic, gov_regime;

const
  SHIP_ID = $04;                 { TShip.Id }
  SHIP_OWNER = $11;              { TShip.OwnerId }
  SHIP_PLANET = $1C;             { TShip.CurrentPlanet }
  SHIP_STAR = $24;               { TShip.CurrentStar }
  SHIP_HOME = $2C;               { TShip.HomePlanet }
  SHIP_CARGO = $30;              { TShip.CargoGoods[8], 16 bytes each }
  SHIP_MONEY = $F0;              { TShip.Money }
  SHIP_FREE = $DC;                { TShip.CargoFreeSpace }
  SHIP_QUEUE = $3E4;             { TShip.PlanetQueue: TList }
  SHIP_LAST_PLANET = $4D0;       { TNormalShip.LastDockedPlanet }
  TRANSPORT_TYPE = $510;         { TTransport.TransportType: 0,1,2 }
  PLANET_ID = $04;               { TPlanet.Id }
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
  SEEN_CAP = 4096;
  CYCLE_CAP = 4096;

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

var
  gLog: PLogChannel = nil;
  gOrigRoute, gOrigTrade: Pointer;
  gGalaxyCell: PtrUInt = 0;
  gGoodsCell: PtrUInt = 0;
  gDamageFn: PtrUInt = 0;
  gHooksOk, gOn: Boolean;
  gTrialOn: Boolean;
  gTrialPercent: LongInt = 50;
  gTrialMinGain: LongInt = 10;
  gTrialHomeWeight: LongInt = 90;
  gInterval: LongInt = 5;
  gTraceModulo: LongInt = 16;
  gStartTurn: LongInt = -1;
  gLastTurn: LongInt = -1;
  gStats: array[0..2] of TNpcStats;
  gIllegalBought, gIllegalSold: array[0..2, 0..NPC_GOODS - 1] of Int64;
  gIllegalBuyCalls, gIllegalSellCalls, gLawUnknown: array[0..2] of LongInt;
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
  FillChar(gIllegalBought, SizeOf(gIllegalBought), 0);
  FillChar(gIllegalSold, SizeOf(gIllegalSold), 0);
  FillChar(gIllegalBuyCalls, SizeOf(gIllegalBuyCalls), 0);
  FillChar(gIllegalSellCalls, SizeOf(gIllegalSellCalls), 0);
  FillChar(gLawUnknown, SizeOf(gLawUnknown), 0);
  FillChar(gCycleStats, SizeOf(gCycleStats), 0);
  FillChar(gCohortCycles, SizeOf(gCohortCycles), 0);
  FillChar(gCycleStarted, SizeOf(gCycleStarted), 0);
  FillChar(gCohortStarted, SizeOf(gCohortStarted), 0);
  FillChar(gTrialEligible, SizeOf(gTrialEligible), 0);
  FillChar(gTrialChanged, SizeOf(gTrialChanged), 0);
  FillChar(gTrialNoGain, SizeOf(gTrialNoGain), 0);
  FillChar(gSeen, SizeOf(gSeen), 0);
end;

procedure FlushPeriod(last: LongInt);
var i, g, total: LongInt; lawLine: AnsiString;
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
    gStartTurn := turn;
    LogAt(gLog, LV_INFO, 'NPC_LOG v=2 start=' + IntToStr(turn) +
      ' interval=' + IntToStr(gInterval) + ' trace_mod=' + IntToStr(gTraceModulo) +
      ' trial=' + IntToStr(Ord(gTrialOn)) + ' trial_percent=' +
      IntToStr(gTrialPercent));
  end
  else if turn >= gStartTurn + gInterval then
  begin
    FlushPeriod(gLastTurn);
    ResetPeriod;
    gStartTurn := turn;
  end;
  gLastTurn := turn;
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

function CandidateScore(ship, home, candidate: Pointer; typ: LongInt): Int64;
var m: TNpcRouteMarket; goodsTable, hereStar, thereStar: Pointer;
    g: LongInt; dx, dy: Double; known: Boolean;
begin
  Result := Low(Int64);
  if (home = nil) or (candidate = nil) or (gGoodsCell = 0) then Exit;
  goodsTable := PPointer(gGoodsCell)^;
  if goodsTable = nil then Exit;
  hereStar := Field(ship, SHIP_STAR);
  thereStar := Field(candidate, PLANET_STAR);
  if (hereStar = nil) or (thereStar = nil) then Exit;
  FillChar(m, SizeOf(m), 0);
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
    if not PlanetGoodLegal(candidate, g, known) then
    begin m.TargetBuy[g] := 0; m.TargetSell[g] := 0; end;
    if not PlanetGoodLegal(home, g, known) then m.HomeSell[g] := 0;
  end;
  Result := NpcRouteScore(m);
end;

function ChooseTrialRoute(ship, home, last, vanilla: Pointer;
  count, id, turn, typ: LongInt): Pointer;
var queue, items, candidate, best: Pointer;
    n: LongInt; originalScore, bestScore, score: Int64;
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
  originalScore := CandidateScore(ship, home, vanilla, typ);
  if originalScore = Low(Int64) then Exit;
  Inc(gTrialEligible[typ]);
  best := vanilla; bestScore := originalScore;
  for n := 0 to count - 1 do
  begin
    candidate := PPointer(PtrUInt(items) + PtrUInt(n) * SizeOf(Pointer))^;
    if (candidate = nil) or (candidate = home) or
      (not IsCoalitionPlanet(candidate)) then Continue;
    score := CandidateScore(ship, home, candidate, typ);
    if score > bestScore then begin best := candidate; bestScore := score; end;
  end;
  if (best <> vanilla) and (bestScore > 0) and
    ((originalScore <= 0) or
      (bestScore * 100 > originalScore * (100 + gTrialMinGain))) then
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
  if (not gOn) or (Self = nil) then Exit(TFnRoute(gOrigRoute)(Self));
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
  AdvanceTurn(turn);
  MarkObserved(Self, typ);
  id := Number(Self, SHIP_ID);
  Result := ChooseTrialRoute(Self, home, last, vanilla, count, id, turn, typ);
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

procedure HkTrade(Self: Pointer); register;
var typ, turn, id, mb, ma, g, delta: LongInt;
    planet, home: Pointer;
    bc, ac, bk, ak, bs, ast, imported: TGoodsCounts;
    illegal, lawKnown: array[0..NPC_GOODS - 1] of Boolean;
    known, anyIllegalBuy, anyIllegalSell: Boolean;
    tradeProfit, cycleProfit, wealthDelta: Int64;
    cohort: LongInt;
    copyCycle: TNpcCycleState;
    slot: PNpcSlot;
    trace: AnsiString;
begin
  if (not gOn) or (Self = nil) then begin TFnTrade(gOrigTrade)(Self); Exit; end;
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
  Snapshot(Self, planet, bc, bk, bs, mb);
  TFnTrade(gOrigTrade)(Self);
  if Field(Self, SHIP_PLANET) <> planet then Exit;     { a script changed location: do not dereference the old planet }
  Snapshot(Self, planet, ac, ak, ast, ma);
  turn := CurrentTurn;
  if turn < 0 then Exit;
  AdvanceTurn(turn);
  MarkObserved(Self, typ);
  NpcTradeAdd(gStats[typ], bc, ac, bs, ast, mb, ma);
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
  id := Number(Self, SHIP_ID);
  tradeProfit := NpcTradeProfit(bk, ak, mb, ma);
  cohort := 0;
  if gTrialOn and IsCoalitionPlanet(home) and
    NpcTrialShip(LongWord(id), gTrialPercent) then
    cohort := 1;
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
var v: LongInt;
begin
  gOn := False; gTrialOn := False;
  gStartTurn := -1; gLastTurn := -1;
  ResetPeriod;
  FillChar(gSlots, SizeOf(gSlots), 0);
  if not gHooksOk then Exit;
  v := LangGetInt('SolNPC.Log.IntervalDays', 5);
  if (v < 1) or (v > 30) then v := 5;
  gInterval := v;
  v := LangGetInt('SolNPC.Log.TraceModulo', 16);
  if (v <> 0) and ((v < 8) or (v > 256)) then v := 16;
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
  gTrialOn := gOn and (gDamageFn <> 0) and (gGoodsCell <> 0) and
    (LangGetInt('SolNPC.Trial.Enable', 0) = 1);
  if gOn and (LangGetInt('SolNPC.Trial.Enable', 0) = 1) and
    (not gTrialOn) then
    LogProblem(gLog, 'trial requested but market or damage symbol missing -> logging only');
end;

function NpcTransportLog_Install: Boolean;
var routeOk, tradeOk: Boolean;
begin
  Result := False;
  gLog := LogChannel('SolNPC');
  if not GeSymsOk(['P_Galaxy', 'F_TransportSelectRepairOrTradePlanet',
    'F_TransportProcessTrading']) then
  begin LogProblem(gLog, 'transport logging symbols missing -> disabled'); Exit; end;
  gGalaxyCell := GeSym('P_Galaxy');
  gDamageFn := GeSym('F_HasHullDamageOrBrokenEquippedItems');
  gGoodsCell := GeSym('G_GoodsParamsCell');
  routeOk := SolHookEntryAuto(Api, 'SolNPC.Route', GE_OWNER,
    GeSym('F_TransportSelectRepairOrTradePlanet'), '', @HkRoute, @gOrigRoute) = GH_OK;
  tradeOk := False;
  if routeOk then
    tradeOk := SolHookEntryAuto(Api, 'SolNPC.Trade', GE_OWNER,
      GeSym('F_TransportProcessTrading'), '', @HkTrade, @gOrigTrade) = GH_OK;
  if not (routeOk and tradeOk) then
  begin LogProblem(gLog, 'transport logging hooks unavailable -> pass-through'); Exit; end;
  if not LangReload_Subscribe(@OnLangReload) then
  begin LogProblem(gLog, 'Lang reload unavailable -> transport logging disabled'); Exit; end;
  gHooksOk := True;
  Result := True;
end;

end.
