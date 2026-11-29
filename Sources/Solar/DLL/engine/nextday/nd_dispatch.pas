unit nd_dispatch;
{ ============================================================================
  nd_dispatch -- the generic port dispatcher of the NextDay ports: layout gate -> (observed) port body, else the
  untouched original; optional per-hook timer; one-time status line. Holds the hook functions installed at the engine
  call sites / VMT slots (Hook_T*_NextDay), the mismatch loggers of the verify modes and the hook table.
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_layout, nd_profile, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

type
  { original TPlanet.NextDay -- Self in EAX, result in EAX. }
  TNextDayFn = function(Self: Pointer): LongInt; register;
  { original TStar.NextDay -- Self in EAX, RecordFilm in DL. }
  TStarNextDayFn = procedure(Self: Pointer; RecordFilm: Boolean); register;
  { original TGalaxy.NextDay / TShip.NextDay / TPlayer.NextDay -- Self in EAX, no result. }
  TSelfProc = procedure(Self: Pointer); register;
  { uniform (EAX=Self, EDX=Arg) shape used by the generic dispatcher. }
  TProc2 = procedure(Self: Pointer; Arg: LongInt); register;
  PHookInfo = ^THookInfo;
  THookInfo = record
    Name: PAnsiChar;
    Stage: PLongInt;
    HasId: Boolean;
    Interval: LongInt;     { timer report interval, calls }
    Calls: LongInt;
    SumTicks: Int64;
    MaxTicks: Int64;
    Reported: LongInt;
    CS: CRITICAL_SECTION;
  end;

var
  { SolHook events (ids resolved at install; -1 = not published) }
  gEvDayBegin: LongInt = -1;
  gEvDayEnd: LongInt = -1;
  gEvStarEnd: LongInt = -1;
  gHook: array[THookKind] of THookInfo;
  OrigNextDay: TNextDayFn;
  OrigStarNextDay: TStarNextDayFn;
  OrigGalaxyNextDay, OrigShipNextDay, OrigPlayerNextDay: TSelfProc;
  OrigPirateNextDay, OrigRangerNextDay, OrigTransportNextDay, OrigWarriorNextDay,
  OrigKlingNextDay, OrigTranclucatorNextDay, OrigRuinsNextDay: TSelfProc;


{ ---- StatBonusFast=2 (differential mode) reporting ---------------------- }
var gStatMismatchLogged: LongInt = 0;

var gAttackMismatchLogged: LongInt = 0;

var gSelectMismatchLogged: LongInt = 0;

procedure TimerRecord(h: PHookInfo; ran: Boolean; t0: Int64);
procedure ReportOnce(h: PHookInfo; ran, enabled: Boolean);
procedure RunPort(k: THookKind; body, orig: Pointer; a1, a2: LongInt);
function Hook_TPlanet_NextDay(Self: Pointer): LongInt; register;
procedure Hook_TStar_NextDay(Self: Pointer; RecordFilm: Boolean); register;
procedure StatBonusMismatchLogImpl(Ship: Pointer; Kind, Orig, Fast: LongInt);
procedure AttackMismatchLogImpl(Ship: Pointer; Orig, Fast: Int64);
procedure SelectMismatchLogImpl(Ship, Orig, Fast: Pointer);
procedure Hook_TGalaxy_NextDay(Self: Pointer); register;
procedure Hook_TShip_NextDay(Self: Pointer); register;
procedure Hook_TPlayer_NextDay(Self: Pointer); register;
procedure Hook_TPirate_NextDay(Self: Pointer); register;
procedure Hook_TRanger_NextDay(Self: Pointer); register;
procedure Hook_TTransport_NextDay(Self: Pointer); register;
procedure Hook_TWarrior_NextDay(Self: Pointer); register;
procedure Hook_TKling_NextDay(Self: Pointer); register;
procedure Hook_TTranclucator_NextDay(Self: Pointer); register;
procedure Hook_TShip_RepelFollowingShips(Self: Pointer); register;
procedure Hook_TRuins_NextDay(Self: Pointer); register;
procedure LoadDefaults;
procedure InitHookTable;

implementation

procedure TimerRecord(h: PHookInfo; ran: Boolean; t0: Int64);
var t1, dt, sum, mx: Int64; n: LongInt;
begin
  QueryPerformanceCounter(t1);
  dt := t1 - t0;
  EnterCriticalSection(h^.CS);
  Inc(h^.SumTicks, dt);
  if dt > h^.MaxTicks then h^.MaxTicks := dt;
  Inc(h^.Calls);
  n := 0; sum := 0; mx := 0;
  if h^.Calls >= h^.Interval then
  begin
    n := h^.Calls; sum := h^.SumTicks; mx := h^.MaxTicks;
    h^.Calls := 0; h^.SumTicks := 0; h^.MaxTicks := 0;
  end;
  LeaveCriticalSection(h^.CS);
  if n > 0 then
  begin
    if gCSReady then EnterCriticalSection(gCS);
    LBReset;
    LBPutS('TIMING '); LBPutS(h^.Name);
    if ran then LBPutS(' port') else LBPutS(' orig');
    LBPutS(' calls='); LBPutI(n);
    LBPutS(' avg_ns='); LBPutI64(((sum * 1000000000) div gQpcFreq) div n);
    LBPutS(' max_us='); LBPutI64((mx * 1000000) div gQpcFreq);
    LogLineEnd;
    if gCSReady then LeaveCriticalSection(gCS);
  end;
end;

procedure ReportOnce(h: PHookInfo; ran, enabled: Boolean);
begin
  if InterlockedExchange(h^.Reported, 1) <> 0 then Exit;
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  if ran then begin LBPutS('PORT: FPC '); LBPutS(h^.Name); LBPutS(' active'); end
  else if not enabled then begin LBPutS('PORT: '); LBPutS(h^.Name); LBPutS(' disabled in Lang -> original'); end
  else begin LBPutS('PORT: '); LBPutS(h^.Name); LBPutS(' layout mismatch -> original (fail-closed)'); end;
  LogLineEnd;
  if gCSReady then LeaveCriticalSection(gCS);
end;

procedure RunPort(k: THookKind; body, orig: Pointer; a1, a2: LongInt);
var h: PHookInfo; ran: Boolean; t0: Int64; ctx: TObsCtx;
begin
  h := @gHook[k];
  NdRefresh;
  if not gSftReady then BecomeSftReady;
  if gTiming then QueryPerformanceCounter(t0);
  ran := gOn[k] and PortLayoutOk;
  if gOn[k] and not ran then NdSelfCheckWarn;   { the port is on in Lang but the self-check failed: warn the player once }
  if ran then
  begin
    if gExcTrace then
    begin
      ctx.What := h^.Name; ctx.Stage := h^.Stage; ctx.Obj := Pointer(a1); ctx.HasId := h^.HasId;
      RunObserved(body, a1, a2, @ctx);
    end
    else
      TProc2(body)(Pointer(a1), a2);
  end
  else
    TProc2(orig)(Pointer(a1), a2);
  if gTiming then TimerRecord(h, ran, t0);
  if h^.Reported = 0 then ReportOnce(h, ran, gOn[k]);
end;

{ ---- the hooks (installed at the engine's call sites / VMT slot) ---------- }
function Hook_TPlanet_NextDay(Self: Pointer): LongInt; register;
begin
  RunPort(hkPlanet, @TPlanet_NextDay_Body, Pointer(OrigNextDay), LongInt(Self), 0);
  Result := 0;
end;

procedure Hook_TStar_NextDay(Self: Pointer; RecordFilm: Boolean); register;
begin
  RunPort(hkStar, @TStar_NextDay_Body, Pointer(OrigStarNextDay), LongInt(Self), Ord(RecordFilm));
  SolEventRaiseIfAny(Api, gEvStarEnd, PtrUInt(Self), Ord(RecordFilm));
end;

procedure StatBonusMismatchLogImpl(Ship: Pointer; Kind, Orig, Fast: LongInt);
begin
  if InterlockedIncrement(gStatMismatchLogged) > 50 then Exit;   { first 50 only }
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('STATFAST MISMATCH ship=$'); LBPutHex(PtrUInt(Ship));
  LBPutS(' id='); LBPutI(PLongInt(PtrUInt(Ship) + 4)^);
  LBPutS(' kind='); LBPutI(Kind);
  LBPutS(' orig='); LBPutI(Orig);
  LBPutS(' fast='); LBPutI(Fast);
  LogLineEnd;
  if gCSReady then LeaveCriticalSection(gCS);
end;

procedure AttackMismatchLogImpl(Ship: Pointer; Orig, Fast: Int64);
begin
  if InterlockedIncrement(gAttackMismatchLogged) > 50 then Exit;   { first 50 only }
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('ATTACKSTR MISMATCH ship=$'); LBPutHex(PtrUInt(Ship));
  LBPutS(' id='); LBPutI(PLongInt(PtrUInt(Ship) + 4)^);
  LBPutS(' orig=$'); LBPutHex(PtrUInt(Orig shr 32)); LBPutHex(PtrUInt(Orig and $FFFFFFFF));
  LBPutS(' fast=$'); LBPutHex(PtrUInt(Fast shr 32)); LBPutHex(PtrUInt(Fast and $FFFFFFFF));
  LogLineEnd;
  if gCSReady then LeaveCriticalSection(gCS);
end;

procedure SelectMismatchLogImpl(Ship, Orig, Fast: Pointer);
begin
  if InterlockedIncrement(gSelectMismatchLogged) > 50 then Exit;   { first 50 only }
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('SELECTBEST MISMATCH ship=$'); LBPutHex(PtrUInt(Ship));
  LBPutS(' id='); LBPutI(PLongInt(PtrUInt(Ship) + 4)^);
  LBPutS(' orig=$'); LBPutHex(PtrUInt(Orig));
  LBPutS(' fast=$'); LBPutHex(PtrUInt(Fast));
  LogLineEnd;
  if gCSReady then LeaveCriticalSection(gCS);
end;
procedure Hook_TGalaxy_NextDay(Self: Pointer); register;
var prof: Boolean; t0: Int64;
begin
  SolEventRaiseIfAny(Api, gEvDayBegin, PtrUInt(Self), 0);
  gCfgInit := False;     { re-read Lang once per game day }
  NdRefresh;
  { ABTest=1: A/B timing inside ONE game -- the AttackStrengthFast / SelectBestFast
    paths run only on odd game days, the originals on even days (the PROFILE
    line carries the 'attackstr'/'selectbest' fields only on the fast days). }
  if gAbTest and (PPointer(Pointer(G_Galaxy))^ <> nil)
     and (PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^ mod 2 = 0) then
  begin
    gAttackMode := 0; gSelectMode := 0; gPirNameMode := 0; gAstMode := 0; gPosMode := 0; gEffMode := 0; gSklMode := 0; gFrdMode := 0; gTrwMode := 0; gEvsMode := 0;
  end;
  prof := gProfile or (gStatOn and (gStatBonusMode = 2));
  if gSampOn and (gSampTarget = 0) and (gSampTid = 0) then SamplerStart;
  { No reset here: the player's star (the only film-recording one, where
    RepelFollowingShips runs) is ticked OUTSIDE TGalaxy.NextDay, from
    sub_7E4970 @0x7E4A36. Accumulators therefore span report-to-report
    (= one full game day incl. the player's star); ProfileReport zeroes. }
  if prof then t0 := RdTsc;
  RunPort(hkGalaxy, @TGalaxy_NextDay_Body, Pointer(OrigGalaxyNextDay), LongInt(Self), 0);
  if prof then ProfileReport(RdTsc - t0);   { once per game day }
  SolEventRaiseIfAny(Api, gEvDayEnd, PtrUInt(Self), 0);
  if gSampOn and (gSampDays > 0) and (PPointer(Pointer(G_Galaxy))^ <> nil)
     and (PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^ mod gSampDays = 0) then
    InterlockedExchange(gSampDumpReq, PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^);
end;

procedure Hook_TShip_NextDay(Self: Pointer); register;
begin
  RunPort(hkShip, @TShip_NextDay_Body, Pointer(OrigShipNextDay), LongInt(Self), 0);
end;

procedure Hook_TPlayer_NextDay(Self: Pointer); register;
begin
  RunPort(hkPlayer, @TPlayer_NextDay_Body, Pointer(OrigPlayerNextDay), LongInt(Self), 0);
end;

{ ship-subclass hooks: one per leaf class (each is its class's VMT NextDay slot) }
procedure Hook_TPirate_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TPirate_NextDay_Body, Pointer(OrigPirateNextDay), LongInt(Self), 0); end;
procedure Hook_TRanger_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TRanger_NextDay_Body, Pointer(OrigRangerNextDay), LongInt(Self), 0); end;
procedure Hook_TTransport_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TTransport_NextDay_Body, Pointer(OrigTransportNextDay), LongInt(Self), 0); end;
procedure Hook_TWarrior_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TWarrior_NextDay_Body, Pointer(OrigWarriorNextDay), LongInt(Self), 0); end;
procedure Hook_TKling_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TKling_NextDay_Body, Pointer(OrigKlingNextDay), LongInt(Self), 0); end;
procedure Hook_TTranclucator_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TTranclucator_NextDay_Body, Pointer(OrigTranclucatorNextDay), LongInt(Self), 0); end;
{ TShip.RepelFollowingShips (static, 1 call site: TStar.NextDay Stage 13) }
procedure Hook_TShip_RepelFollowingShips(Self: Pointer); register;
var t0: Int64;
begin
  if gProfile then t0 := RdTsc;
  if gRepelMode = 3 then   { A/B baseline: the ORIGINAL, through the same RunPort path }
    RunPort(hkRepel, Pointer(ADDR_TShip_RepelFollowingShips), Pointer(ADDR_TShip_RepelFollowingShips), LongInt(Self), 0)
  else
    RunPort(hkRepel, @TShip_RepelFollowingShips_Body, Pointer(ADDR_TShip_RepelFollowingShips), LongInt(Self), 0);
  if gProfile then
  begin
    InterlockedIncrement(gProfRepelCalls);
    ProfAddCycles(gProfRepelCyc, RdTsc - t0);
  end;
end;
procedure Hook_TRuins_NextDay(Self: Pointer); register;
begin RunPort(hkShipSub, @TRuins_NextDay_Body, Pointer(OrigRuinsNextDay), LongInt(Self), 0); end;
{ ============================================================================
  configuration: NO ini. Hooks are installed at Initialize (the Lang config is
  not loaded yet); which ports actually run is read at run time from the Lang
  block DLLSettings.NextDay (see NdRefresh). Lang absent -> everything off
  (vanilla engine through the hooks).
  ============================================================================ }
procedure LoadDefaults;
var k: THookKind;
begin
  for k := Low(THookKind) to High(THookKind) do gOn[k] := False;
  gStatOn := False;
  gStatBonusMode := 3;            { original through the hook until Lang says otherwise }
  gHook[hkPlanet].Interval := 2000;
  gHook[hkStar].Interval   := 500;
  gHook[hkGalaxy].Interval := 20;
  gHook[hkShip].Interval   := 5000;
  gHook[hkPlayer].Interval := 2000;
  gHook[hkShipSub].Interval := 5000;
  gHook[hkRepel].Interval := 20000;
end;

procedure InitHookTable;
var k: THookKind;
begin
  for k := Low(THookKind) to High(THookKind) do
    InitializeCriticalSection(gHook[k].CS);
  gHook[hkPlanet].Name := 'TPlanet.NextDay'; gHook[hkPlanet].HasId := True;  gHook[hkPlanet].Stage := nil;
  gHook[hkStar].Name   := 'TStar.NextDay';   gHook[hkStar].HasId := True;    gHook[hkStar].Stage := @TraceStageStar;
  gHook[hkGalaxy].Name := 'TGalaxy.NextDay'; gHook[hkGalaxy].HasId := False; gHook[hkGalaxy].Stage := @TraceStageGalaxy;
  gHook[hkShip].Name   := 'TShip.NextDay';   gHook[hkShip].HasId := True;    gHook[hkShip].Stage := @TraceStageShip;
  gHook[hkPlayer].Name := 'TPlayer.NextDay'; gHook[hkPlayer].HasId := True;  gHook[hkPlayer].Stage := @TraceStagePlayer;
  gHook[hkShipSub].Name := 'TShip.subclasses.NextDay'; gHook[hkShipSub].HasId := True; gHook[hkShipSub].Stage := @TraceStageShip;
  gHook[hkRepel].Name := 'TShip.RepelFollowingShips'; gHook[hkRepel].HasId := True; gHook[hkRepel].Stage := nil;
end;

end.
