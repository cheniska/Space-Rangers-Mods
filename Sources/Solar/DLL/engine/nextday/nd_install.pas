unit nd_install;
{ ============================================================================
  nd_install -- installs the NextDay ports through SolHook (migrated from the legacy NextDayEngine.lpr, which patched
  call sites and VMT slots itself). Every port is fail-closed on its own layout/signature check and runs only when
  Lang DLLSettings.NextDay.<key> turns it on: with no key set every hook calls the untouched original (vanilla).

    TPlanet.NextDay  call sites in TStar.NextDay and the planet/ship thread     TStar.NextDay    2 call sites
    TGalaxy.NextDay  2 call sites                                               TShip.NextDay    4 call sites + VMT slot
    TPlayer.NextDay  VMT slot only                                              ship subclasses  7 leaf-class VMT slots
    TShip.RepelFollowingShips 1 call site
    plus the optimisation hooks of the nd_perf_* units. Diagnostic-only hooks are not installed.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function NextDay_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch,
     nd_hook, nd_layout, nd_transit, nd_perf_stats, nd_perf_pirname, nd_perf_asteroid, nd_perf_planetpos, nd_perf_evaleff,
     nd_perf_skill, nd_perf_recruit, nd_perf_followrad, nd_diag_evalitem, nd_diag_autoequip,
     nd_planet, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_player;

{ every call site is redirected; a partial install is harmless (each hook falls back to the original) }
function CallSites(const prefix: AnsiString; const sites: array of PtrUInt; newTarget: Pointer; expected: PtrUInt): Boolean;
var i: Integer; dummy: Pointer; nm: AnsiString;
begin
  Result := True;
  for i := Low(sites) to High(sites) do
  begin
    dummy := nil;
    nm := prefix + '#' + AnsiChar(Ord('0') + i);
    if SolHookCallSite(Api, nm, GE_OWNER, sites[i], expected, newTarget, nil) <> GH_OK then Result := False;
  end;
end;

function VMTSlot(const name: AnsiString; slot: PtrUInt; newTarget: Pointer; expected: PtrUInt): Boolean;
var dummy: Pointer;
begin
  dummy := nil;
  Result := SolHookPtr(Api, name, GE_OWNER, slot, expected, newTarget, nil) = GH_OK;
end;

function VerifySlot(slot, expected: PtrUInt): Boolean;
begin
  Result := PPtrUInt(slot)^ = expected;
end;

{ the 7 ship-subclass ports: all-or-nothing (every slot is verified first) }
function PatchShipSubclasses: Boolean;
begin
  Result := False;
  if not (VerifySlot(VMTSLOT_TPIRATE, ADDR_TPirate_NextDay)
      and VerifySlot(VMTSLOT_TRANGER, ADDR_TRanger_NextDay)
      and VerifySlot(VMTSLOT_TTRANSPORT, ADDR_TTransport_NextDay)
      and VerifySlot(VMTSLOT_TWARRIOR, ADDR_TWarrior_NextDay)
      and VerifySlot(VMTSLOT_TKLING, ADDR_TKling_NextDay)
      and VerifySlot(VMTSLOT_TTRANCLUCATOR, ADDR_TTranclucator_NextDay)
      and VerifySlot(VMTSLOT_TRUINS, ADDR_TRuins_NextDay)) then Exit;
  Result :=
      VMTSlot('NextDay.TPirate', VMTSLOT_TPIRATE, @Hook_TPirate_NextDay, ADDR_TPirate_NextDay)
      and VMTSlot('NextDay.TRanger', VMTSLOT_TRANGER, @Hook_TRanger_NextDay, ADDR_TRanger_NextDay)
      and VMTSlot('NextDay.TTransport', VMTSLOT_TTRANSPORT, @Hook_TTransport_NextDay, ADDR_TTransport_NextDay)
      and VMTSlot('NextDay.TWarrior', VMTSLOT_TWARRIOR, @Hook_TWarrior_NextDay, ADDR_TWarrior_NextDay)
      and VMTSlot('NextDay.TKling', VMTSLOT_TKLING, @Hook_TKling_NextDay, ADDR_TKling_NextDay)
      and VMTSlot('NextDay.TTranclucator', VMTSLOT_TTRANCLUCATOR, @Hook_TTranclucator_NextDay, ADDR_TTranclucator_NextDay)
      and VMTSlot('NextDay.TRuins', VMTSLOT_TRUINS, @Hook_TRuins_NextDay, ADDR_TRuins_NextDay);
end;

function NextDay_Install: Boolean;
var
  okPlanet, okStar, okGalaxy, okShip, okPlayer, okShipSub, okRepel, okStatFast, okTransit, okAttack, okSelect,
  okPirName, okAst, okPos, okEff, okSkl, okAeq, okFrd, okTrw, okEvc: Boolean;
  i, n: Integer;
begin
  Result := False;
  if not NdSymsResolve then
  begin GeLog('nextday: symbols missing -> no NextDay ports'); Exit; end;

  { the absolute game root, so the diagnostics files never depend on the CWD }
  gRootW[0] := #0;
  n := Length(GeGameRoot);
  if n > High(gRootW) then n := High(gRootW);
  for i := 1 to n do gRootW[i - 1] := GeGameRoot[i];
  gRootW[n] := #0;

  InitializeCriticalSection(gCS);
  InitializeCriticalSection(gProfCS);
  gCSReady := True;
  QueryPerformanceFrequency(gQpcFreq);
  if gQpcFreq = 0 then gQpcFreq := 1;
  QueryPerformanceCounter(gQpc0); gTsc0 := RdTsc;
  InitHookTable;
  LoadDefaults;
  gObsHandlerPtr := @ObsHandler;

  OrigNextDay := TNextDayFn(Pointer(ADDR_TPlanet_NextDay));
  OrigStarNextDay := TStarNextDayFn(Pointer(ADDR_TStar_NextDay));
  OrigGalaxyNextDay := TSelfProc(Pointer(ADDR_TGalaxy_NextDay));
  OrigShipNextDay := TSelfProc(Pointer(ADDR_TShip_NextDay));
  OrigPlayerNextDay := TSelfProc(Pointer(ADDR_TPlayer_NextDay));
  OrigPirateNextDay := TSelfProc(Pointer(ADDR_TPirate_NextDay));
  OrigRangerNextDay := TSelfProc(Pointer(ADDR_TRanger_NextDay));
  OrigTransportNextDay := TSelfProc(Pointer(ADDR_TTransport_NextDay));
  OrigWarriorNextDay := TSelfProc(Pointer(ADDR_TWarrior_NextDay));
  OrigKlingNextDay := TSelfProc(Pointer(ADDR_TKling_NextDay));
  OrigTranclucatorNextDay := TSelfProc(Pointer(ADDR_TTranclucator_NextDay));
  OrigRuinsNextDay := TSelfProc(Pointer(ADDR_TRuins_NextDay));

  gEvDayBegin := SolEventId(Api, EV_DAY_BEGIN);
  gEvDayEnd := SolEventId(Api, EV_DAY_END);
  gEvStarEnd := SolEventId(Api, EV_STAR_DAY_END);

  okPlanet := CallSites('NextDay.TPlanet', [SITE_CALL_STAR, SITE_CALL_THREAD], @Hook_TPlanet_NextDay, ADDR_TPlanet_NextDay);
  { the TStar port's own per-planet call (stage 41) must take the same route as the patched engine site }
  if okPlanet then PlanetNextDayHook := @Hook_TPlanet_NextDay;

  okStar := CallSites('NextDay.TStar', [SITE_STAR1, SITE_STAR2], @Hook_TStar_NextDay, ADDR_TStar_NextDay);
  { TGalaxy.NextDay's per-star call goes through the TStar hook (timer + exception trace) only when it is installed }
  if okStar then StarNextDayHook := @Hook_TStar_NextDay;

  okGalaxy := CallSites('NextDay.TGalaxy', [SITE_GAL1, SITE_GAL2], @Hook_TGalaxy_NextDay, ADDR_TGalaxy_NextDay);

  okShip := VerifySlot(VMTSLOT_SHIP, ADDR_TShip_NextDay)
        and CallSites('NextDay.TShip', [SITE_SHIP1, SITE_SHIP2, SITE_SHIP3, SITE_SHIP4], @Hook_TShip_NextDay, ADDR_TShip_NextDay)
        and VMTSlot('NextDay.TShip.slot', VMTSLOT_SHIP, @Hook_TShip_NextDay, ADDR_TShip_NextDay);

  { TPlayer.NextDay has no direct call sites in this build -- only its own VMT slot }
  okPlayer := VMTSlot('NextDay.TPlayer.slot', VMTSLOT_PLAYER, @Hook_TPlayer_NextDay, ADDR_TPlayer_NextDay);

  okShipSub := PatchShipSubclasses;
  gShipSubclassesActive := okShipSub;

  okRepel := CallSites('NextDay.RepelFollowingShips', [SITE_REPEL], @Hook_TShip_RepelFollowingShips, ADDR_TShip_RepelFollowingShips);
  { the TStar port's own stage 13 takes the same route -- only when really installed }
  if okRepel then RepelFollowingShipsHook := @Hook_TShip_RepelFollowingShips;

  StatBonusMismatchLog := @StatBonusMismatchLogImpl;
  okStatFast := InstallStatBonusFast;
  AttackMismatchLog := @AttackMismatchLogImpl;
  okAttack := InstallAttackStrengthFast;
  SelectMismatchLog := @SelectMismatchLogImpl;
  okSelect := InstallSelectBestFast;
  okPirName := InstallPirateNameFast;
  okAst := InstallAsteroidScanFast;
  okPos := InstallPlanetPosCache;
  okEff := InstallEvalEffOnce;
  okSkl := InstallSkillLevelFast;
  { Diagnostic entry hooks reserve addresses even with their Lang switches off.
    Leave these sites free for the dedicated turn profiler. EvalItemSkip shares
    the EvalItemDiag hook, so it is intentionally inactive while detached. }
  okAeq := False;
  okFrd := InstallFollowRadiusFast;
  okTrw := InstallRecruitWingmanFast;
  okEvc := False;

  { TransferShipsInTransit hooks are exclusively for TransitDiag. }
  okTransit := False;
  TransitDiagHook := nil;

  LBReset;
  LBPutS('INIT planet=1/'); LBPutI(Ord(okPlanet));
  LBPutS(' star=1/'); LBPutI(Ord(okStar));
  LBPutS(' galaxy=1/'); LBPutI(Ord(okGalaxy));
  LBPutS(' ship=1/'); LBPutI(Ord(okShip));
  LBPutS(' player=1/'); LBPutI(Ord(okPlayer));
  LBPutS(' shipsub=1/'); LBPutI(Ord(okShipSub));
  LBPutS(' repel=1/'); LBPutI(Ord(okRepel));
  LBPutS(' statfast=1/'); LBPutI(Ord(okStatFast));
  LBPutS(' (installed/patched; run-time switches: Lang DLLSettings.NextDay)');
  LBPutS(' attackstr=x/'); LBPutI(Ord(okAttack));
  LBPutS(' selectbest=x/'); LBPutI(Ord(okSelect));
  LBPutS(' pirname=x/'); LBPutI(Ord(okPirName));
  LBPutS(' astscan=x/'); LBPutI(Ord(okAst));
  LBPutS(' planetpos=x/'); LBPutI(Ord(okPos));
  LBPutS(' evaleff=x/'); LBPutI(Ord(okEff));
  LBPutS(' skill=x/'); LBPutI(Ord(okSkl));
  LBPutS(' aeqdiag=x/'); LBPutI(Ord(okAeq));
  LBPutS(' evcdiag=x/'); LBPutI(Ord(okEvc));
  LBPutS(' followrad=x/'); LBPutI(Ord(okFrd));
  LBPutS(' recruit=x/'); LBPutI(Ord(okTrw));
  LBPutS(' transitdiag=1/'); LBPutI(Ord(okTransit));
  LogLineEnd;

  Result := okPlanet and okStar and okGalaxy and okShip and okPlayer and okShipSub and okRepel and okStatFast;
  if Result then GeLog('nextday: installed, enabled ports redirected (see nextday_engine.log)')
  else GeLog('nextday: FAILED to patch some sites (build mismatch?)');
end;

end.
