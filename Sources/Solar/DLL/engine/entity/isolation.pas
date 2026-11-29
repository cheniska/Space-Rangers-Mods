unit isolation;
{ ============================================================================
  isolation -- block hyperjumps INTO or OUT OF a star/sector (script-driven, reversible, session-scoped):
    IsolateSector(sector[, on])   IsolateStar(star[, on])
  Isolation seals a hyperjump BOUNDARY only (jumping inside an isolated sector stays allowed) and never touches
  in-system movement. Two hooks at the entries of TShip.OrderJump and TShip.OrderTakeoff's trajectory build veto
  a blocked order; a bare veto is not enough (the AI re-picks the same isolated star every day and the ship sits
  dead), so the order hook also issues an in-system random flight move after the veto.
  Transcribed from the legacy GalaxyGrowth.pas; the hooks are SolHook detours (the displaced 6-byte prologues run
  in SolHook's trampolines).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function Isolation_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function Isolation_TestActive: LongInt;
{$ENDIF}

implementation

uses Windows, gh_types, gh_client, sol_engine, gg_syms, gg_types, gg_resolve, ptr_sets, script_fns;

const
  MAX_ISO = 1024;

var
  gIsoStars: array[0..MAX_ISO - 1] of Pointer;  gIsoStarsN: LongInt = 0;
  gIsoSecs:  array[0..MAX_ISO - 1] of Pointer;  gIsoSecsN: LongInt = 0;
  gOrigOrder: Pointer = nil;     { trampoline: TShip.OrderJump's displaced `push ebp; mov ebp,esp; add esp,-14h` }
  gOrigTraj: Pointer = nil;      { trampoline: the trajectory builder's displaced `... add esp,-50h` }
  gIsolationActive: Byte = 0;    { both detours must be present before either changes behavior }

function StarIsolated(star: Pointer): LongBool;
var con: Pointer;
begin
  Result := False;
  if star = nil then Exit;
  if SetHas(gIsoStars, gIsoStarsN, star) then begin Result := True; Exit; end;
  con := StarCon(star);
  Result := (con <> nil) and SetHas(gIsoSecs, gIsoSecsN, con);
end;

{ True if two stars sit in the SAME sector AND that sector is isolated (so
  isolating a SECTOR seals its boundary without forbidding travel between its
  own stars; for IsolateStar the sector set is empty, so this is always
  False, matching the intended per-star behaviour). }
function SameIsolatedSector(starA, starB: Pointer): LongBool;
var cA: Pointer;
begin
  Result := False;
  if (starA = nil) or (starB = nil) then Exit;
  cA := StarCon(starA);
  Result := (cA <> nil) and (cA = StarCon(starB)) and SetHas(gIsoSecs, gIsoSecsN, cA);
end;

{ True to VETO a movement order. Isolation seals a hyperjump BOUNDARY only;
  it must never touch in-system movement -- see growgalaxy.cpp's long
  comment on OrderApproachTarget vs BuildTrajectory for why.

  2026-09-20 fix: a bare veto (Order reset to None, nothing else) is not enough.
  TRanger.SelectIdleFreeFlightDestination/SelectNearestReachableDestination/
  SelectAlternateReachableDestination (GAMESOURCE aRanger.cpp) score candidate
  stars with ZERO isolation awareness, so a ship whose best-scoring target is an
  isolated star just re-picks the SAME star every day: OrderJump -> vetoed here
  -> OrderNone -> next day's AI re-evaluates and picks it again -> forever. The
  ship never crashes, but it also never does anything -- exactly the "hangs and
  does nothing" symptom reported after playtesting. OrderApproachHook now also
  issues an in-system OrderRandomFreeFlightMove fallback after the veto, so the
  ship at least wanders locally instead of sitting dead; it does not teach the
  AI about isolation (that would need hooking the Select*Destination scorers
  themselves), it just keeps a blocked ship visibly alive between re-decisions. }
function GgJumpBlocked(ship, target: Pointer): LongBool; register;
var gal, stars, vt, srcStar: Pointer;
begin
  Result := False;
  if ship = nil then Exit;
  if (gIsoStarsN = 0) and (gIsoSecsN = 0) then Exit;      { fast path }
  if target = nil then Exit;                               { in-system -> allow }

  gal := LiveGalaxy;
  stars := nil;
  if gal <> nil then stars := GalStars(gal);
  vt := nil;
  if (stars <> nil) and (LCount(stars) > 0) then vt := PPointer(LGet(stars, 0))^;
  if not ((vt <> nil) and (PPointer(target)^ = vt)) then Exit;  { target not a star -> allow }

  srcStar := ShipCurStarP(ship)^;
  if target = srcStar then Exit;                            { own star -> allow }
  if SameIsolatedSector(srcStar, target) then Exit;          { intra-sector -> allow }

  Result := StarIsolated(srcStar) or StarIsolated(target);
end;

{ jump-order veto hooks: entry hooks, the vanilla body is reached through the SolHook trampoline. }
procedure OrderApproachHook; assembler; nostackframe;
asm
  { eax=ship, edx=target, cl=flag }
  pushfd
  cmp  byte ptr [gIsolationActive], 0
  jne  @oa_active
  popfd
  jmp  dword ptr [gOrigOrder]
@oa_active:
  popfd
  push ecx
  push edx
  push eax
  call GgJumpBlocked        { EAX=ship,EDX=target already in place -> EAX=0/-1 }
  test eax, eax
  jz   @oa_pass
  pop  eax                  { ship }
  pop  edx                  { discard target }
  pop  ecx                  { discard flag }
  push esi
  push ebx
  mov  esi, eax              { save ship across both calls }
  xor  edx, edx
  mov  ebx, dword ptr [F_ShipChangeState]
  call ebx                   { OrderNone: Order=None, clears the doomed jump }
  mov  eax, esi
  mov  ebx, dword ptr [F_ShipRandomFreeFlightMove]
  call ebx                   { fallback: in-system wander so the AI doesn't just
                                re-pick the same isolated star again next day and
                                sit dead forever -- see GgJumpBlocked's header. }
  pop  ebx
  pop  esi
  ret
@oa_pass:
  pop  eax
  pop  edx
  pop  ecx
  jmp  dword ptr [gOrigOrder]  { the displaced prologue runs in the trampoline }
end;

procedure BuildTrajectoryHook; assembler; nostackframe;
asm
  { eax=ship }
  pushfd
  cmp  byte ptr [gIsolationActive], 0
  jne  @bt_active
  popfd
  jmp  dword ptr [gOrigTraj]
@bt_active:
  popfd
  push eax
  xor  edx, edx              { target = nil: source-star check only }
  call GgJumpBlocked
  test eax, eax
  jz   @bt_pass
  pop  eax
  push ebx
  xor  edx, edx
  mov  ebx, dword ptr [F_ShipChangeState]
  call ebx
  pop  ebx
  ret
@bt_pass:
  pop  eax
  jmp  dword ptr [gOrigTraj]
end;

function Handler_IsolateSector(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var sector, on_: LongInt; gal, con: Pointer;
begin
  if argCount >= 1 then sector := SvGetFlt(argArray[1]) else sector := -1;
  if argCount >= 2 then on_ := SvGet(argArray[2]) else on_ := 1;
  gal := LiveGalaxy;
  con := nil;
  if gal <> nil then con := ResolveSector(gal, sector);
  if con <> nil then
  begin
    if on_ <> 0 then SetAdd(gIsoSecs, gIsoSecsN, con) else SetDel(gIsoSecs, gIsoSecsN, con);
  end;
  SvSetInt(argArray[0], LongInt(con));
  Result := LongInt(argArray[0]);
end;

function Handler_IsolateStar(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var starRef, on_: LongInt; gal, star: Pointer;
begin
  if argCount >= 1 then starRef := SvGetFlt(argArray[1]) else starRef := -1;
  if argCount >= 2 then on_ := SvGet(argArray[2]) else on_ := 1;
  gal := LiveGalaxy;
  star := nil;
  if gal <> nil then star := ResolveStar(gal, starRef);
  if star <> nil then
  begin
    if on_ <> 0 then SetAdd(gIsoStars, gIsoStarsN, star) else SetDel(gIsoStars, gIsoStarsN, star);
  end;
  SvSetInt(argArray[0], LongInt(star));
  Result := LongInt(argArray[0]);
end;

function IsolationRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'IsolateSector', @Handler_IsolateSector);
  RegisterScriptFn(registry, 'IsolateStar',   @Handler_IsolateStar);
  Result := 2;
end;

function Isolation_Install: Boolean;
var r1, r2: LongInt;
begin
  Result := False;
  if gIsolationActive <> 0 then Exit(True);
  if not GgSymsResolve(['F_ShipChangeState', 'F_ShipRandomFreeFlightMove', 'P_Galaxy',
    'SITE_BUILD_TRAJ_ADDR', 'SITE_ORDER_APPROACH_ADDR']) then
  begin GeLog('isolation: symbols missing -> no hyperjump isolation'); Exit; end;
  r1 := SolHookEntryAuto(Api, 'Isolation.OrderJump', GE_OWNER, SITE_ORDER_APPROACH_ADDR, '',
                         @OrderApproachHook, @gOrigOrder);
  {$IFDEF GE_TESTHOOKS}
  if GetEnvironmentVariableA('SOL_TEST_PARTIAL', nil, 0) > 0 then r2 := GH_E_BADSPEC else
  {$ENDIF}
  r2 := SolHookEntryAuto(Api, 'Isolation.BuildTrajectory', GE_OWNER, SITE_BUILD_TRAJ_ADDR, '',
                         @BuildTrajectoryHook, @gOrigTraj);
  if (r1 <> GH_OK) or (r2 <> GH_OK) then Exit;
  ScriptFns_AddRegistrar(@IsolationRegistrar);
  gIsolationActive := 1;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
function Isolation_TestActive: LongInt;
begin Result := gIsolationActive; end;
{$ENDIF}

end.
