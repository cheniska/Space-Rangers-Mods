unit simstart;
{ ============================================================================
  simstart -- configurable pre-game "settle" simulation: the loop LENGTH (Lang DLLSettings.Galaxy.
  StartSimulationTurns; default = vanilla 300 turns) and the turn counter state the Introduction screen shows
  (intro_progress reads SimActive/SimCur/SimTotal). Hook sites inside TThreadCreateNewGame_Execute_inner:
    1. before the settle loop: read Lang, set the bound in a DLL variable, arm the counter
    2. the loop's NextDay call site: real tick, then publish the current turn
    3. after the loop: hide the counter (the DISPLAYED start date is never forced onto Galaxy.Day:
       Galaxy.Day naturally ends at bound-1+1 = StartSimulationTurns+1, which IS the turn the game starts on)
  The loop-bound comparison is handled by a SolHook gate: the game's immediate stays vanilla.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

var
  SimActive: Boolean = False;     { the settle loop is running }
  SimCur: LongInt = 0;            { current turn (written on the new-game thread) }
  SimTotal: LongInt = 0;          { turns in the loop }
  { called on the new-game thread when the settle loop ends (intro_progress resets its UI diagnostics) }
  SimEndNotify: procedure = nil;

function Simstart_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang;

const
  VANILLA_BOUND = 301;            { 0x12D: the immediate of the settle-loop bound compare }

var
  gSimBound: LongInt = VANILLA_BOUND;
  gSimDate: LongInt = 0;
  gSimDateSet: Boolean = False;   { StartSimulationDate is never forced onto Galaxy.Day -- display-only }
  gAddrNGGalaxy: PtrUInt = 0;
  gOrigPreLoop: Pointer = nil;    { trampoline: the displaced loop-counter init (`mov esi,1` in the O+ build) }
  gOrigSetDate: Pointer = nil;    { trampoline: the displaced `mov [ebp-34h],12h` }
  gSimTickOrig: Pointer = nil;    { the engine's one-turn tick (original call target) }

{ BUILD-SPECIFIC FACT (2026-10-26, O+): the settle counter is ESI and the site is
  cmp esi,12Dh; jne loop. The gate pattern verifies both the register and the vanilla bound. }
function BoundGate(esi, unused1, unused2: PtrUInt): LongInt; cdecl;
begin
  if gSimBound = VANILLA_BOUND then Exit(GH_GATE_VANILLA);
  if LongInt(esi) <> gSimBound then Result := GH_GATE_TAKEN
  else Result := GH_GATE_FALL;
end;

{ hook #1 body: read Lang, set the settle-loop bound, arm the progress counter }
procedure SimStartLoadConfig; register;
var t, bound: LongInt;
begin
  t := LangGetInt('DLLSettings.Galaxy.StartSimulationTurns', -1);
  if t >= 0 then bound := t + 1 else bound := VANILLA_BOUND;
  if bound < 2 then bound := 2;
  gSimBound := bound;

  gSimDate := 0;
  gSimDateSet := False;

  SimTotal := bound - 1;
  SimCur := 0;
  SimActive := True;
end;

  { @ before the loop. Displaces the loop-counter init `mov esi,1` (runs in the trampoline). }
procedure SimPreLoopHook; assembler; nostackframe;
asm
  pushad
  call SimStartLoadConfig
  popad
  jmp  dword ptr [gOrigPreLoop]
end;

{ hook #2 body: after the loop }
procedure SimSetDateBody; register;
var gal: Pointer;
begin
  if gSimDateSet then
  begin
    gal := PPointer(PPointer(gAddrNGGalaxy)^)^;          { Galaxy: two derefs -> object }
    if gal <> nil then PLongInt(PtrUInt(gal) + $4C)^ := gSimDate;   { TGalaxy.Day := StartSimulationDate }
  end;
  if Assigned(SimEndNotify) then SimEndNotify();
  SimActive := False;                                      { settle loop finished: hide the counter }
end;

{ @ after the loop. Displaces `mov [ebp-34h],12h`. }
procedure SimSetDateHook; assembler; nostackframe;
asm
  pushad
  call SimSetDateBody
  popad
  jmp  dword ptr [gOrigSetDate]
end;

{ settle-loop NextDay call site, redirected: the real tick, then publish the current turn j.
  BUILD-SPECIFIC FACT (2026-10-06, O+): the loop counter is the register ESI (`mov esi,1 ... inc esi; cmp esi,12Dh`), callee-saved
  across the tick; before that build it was the frame slot [ebp-0Ch] of the gen-thread frame. }
procedure SimTickThunk; assembler; nostackframe;
asm
  push ebx
  mov  ebx, dword ptr [gSimTickOrig]
  call ebx
  pop  ebx
  mov  dword ptr [SimCur], esi
  ret
end;

function Simstart_Install: Boolean;
const
  PreLoopPattern = 'BE 01 00 00 00';           { mov esi,1 : ESI is the loop counter (SimTickThunk reads it) }
  SetDatePattern = 'C7 45 CC 12 00 00 00';     { mov dword[ebp-34h],12h }
var aPre, aSet, aTick, aBound, fTick: PtrUInt;
begin
  Result := False;
  aPre := GeSym('SITE_SIM_PRELOOP_ADDR');
  aSet := GeSym('SITE_SIM_SETDATE_ADDR');
  aTick := GeSym('SITE_SIM_TICK_ADDR');
  fTick := GeSym('F_NextDayTick');
  { The gate starts two bytes before the named immediate, at the cmp opcode. }
  aBound := GeSym('ADDR_SIM_TURNS_IMM');
  gAddrNGGalaxy := GeSym('P_NGGalaxy');
  if (aPre = 0) or (aSet = 0) or (aTick = 0) or (fTick = 0) or (aBound < 2) or (gAddrNGGalaxy = 0) then
  begin GeLog('simstart: symbols missing -> vanilla settle loop'); Exit; end;
  { Install the build-sensitive gate first: if it is refused, install none of this module's other hooks. }
  if SolHookGate(Api, 'SimStart.Bound', GE_OWNER, aBound - 2,
                 '81 FE 2D 01 00 00 75 ??', @BoundGate, 'esi', 0) <> GH_OK then
  begin GeLog('simstart: bound gate refused -> vanilla settle loop'); Exit; end;
  Result := (SolHookSiteAuto(Api, 'SimStart.PreLoop', GE_OWNER, aPre, PreLoopPattern,
                             @SimPreLoopHook, @gOrigPreLoop) = GH_OK)
        and (SolHookSiteAuto(Api, 'SimStart.SetDate', GE_OWNER, aSet, SetDatePattern,
                             @SimSetDateHook, @gOrigSetDate) = GH_OK)
        and (SolHookCallSite(Api, 'SimStart.Tick', GE_OWNER, aTick, fTick, @SimTickThunk, @gSimTickOrig) = GH_OK);
end;

end.
