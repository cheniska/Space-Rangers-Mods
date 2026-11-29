unit intro_progress;
{ ============================================================================
  intro_progress -- the generation/new-game progress OUTPUT on the Introduction screen: a label named
  "SimTurns" (absent from the ML = nothing happens) shows the settle-loop counter
  "cur / total" when DLLSettings.Galaxy.SimCounter = 1. The generation journal
  has its own DLLSettings.Console.Journal switch and does not control this label.

  Two hooks:
    * RevealTick entry (UI thread, per frame): refresh the label text (+ a watchdog that logs a stalled counter)
    * BuildAndLayout tail: apply the EXACT resolution adaptation the engine applies to every MCW label,
      using SimTurns' own config Pos as the authoring base
  Both are SolHook detours (the displaced instructions run in SolHook's trampolines).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

{ Extension points for entities that put their own elements on the Introduction screen (gen_abort):
    IntroFrameNotify  - every UI frame (RevealTick); root = the form's ML root
    IntroLayoutNotify - once after the form is laid out; vert/horiz = the engine's resolution shifts
                        (an element authored for 1024x768 moves by horiz div 2 in X and vert in Y) }
var
  IntroFrameNotify: procedure(form, root: Pointer) = nil;
  IntroLayoutNotify: procedure(container: Pointer; vert, horiz: LongInt) = nil;

function IntroProgress_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, gg_calls, simstart, intro_console;

const
  SIM_FORM_ROOT_OFF = 28;
  SIM_ELEM_X_OFF = $20;
  SIM_ELEM_Y_OFF = $24;

type
  TFnSetText = procedure(el, wstr: Pointer); register;
  TFnSetPos  = procedure(self_, pt: Pointer); register;

var
  gFnSetText: PtrUInt = 0;
  gAddrScreenX: PtrUInt = 0;
  gAddrScreenY: PtrUInt = 0;
  gOrigReveal: Pointer = nil;    { trampoline: displaced 9-byte prologue of RevealTick }
  gOrigLayout: Pointer = nil;    { trampoline: displaced `mov ecx,44h` }
  { diagnostics of the on-screen counter (UI thread side) }
  gUiLastTick: LongWord = 0;     { GetTickCount of the previous update }
  gUiCalls: LongInt = 0;
  gUiLastCur: LongInt = -1;
  gUiCurTick: LongWord = 0;      { when SimCur last changed, as seen by the UI }
  gUiStallLogged: LongWord = 0;
  gCounterLangRoot: Pointer = nil;
  gCounterLoaded: Boolean = False;
  gCounterOn: Boolean = False;

function CounterEnabled: Boolean;
var root: Pointer;
begin
  root := LangRoot;
  if (not gCounterLoaded) or (root <> gCounterLangRoot) then
  begin
    gCounterLangRoot := root;
    gCounterOn := LangGetInt('DLLSettings.Galaxy.SimCounter', 0) <> 0;
    gCounterLoaded := True;
  end;
  Result := gCounterOn;
end;

procedure ILog(const tag: AnsiString; a, b: LongInt);
var sa, sb: ShortString;
begin
  Str(a, sa); Str(b, sb);
  GeLog('intro_progress ' + tag + ' ' + AnsiString(sa) + ' ' + AnsiString(sb));
end;

{ SetPos = elem.vmt[3](elem@eax, &TPoint@edx); pt holds x and y. }
procedure SetElementPos(elem: Pointer; x, y: LongInt);
var pt: array[0..1] of LongInt; vmt: PPointer;
begin
  pt[0] := x; pt[1] := y;
  vmt := PPointer(elem)^;
  TFnSetPos(PPointer(PtrUInt(vmt) + $0C)^)(elem, @pt[0]);
end;

{ UI-thread watchdog for the settle counter: logs a gap between two updates > 700 ms and a counter that stays
  put > 3 s while the loop runs. }
procedure SimUiWatch;
var now: LongWord;
begin
  now := GetTickCount;
  Inc(gUiCalls);
  if (gUiLastTick <> 0) and (now - gUiLastTick > 700) then
    ILog('SIMUI_GAP', LongInt(now - gUiLastTick), SimCur);
  gUiLastTick := now;
  if SimCur <> gUiLastCur then
  begin
    gUiLastCur := SimCur; gUiCurTick := now; gUiStallLogged := 0;
  end
  else if (gUiCurTick <> 0) and (now - gUiCurTick > 3000) and (now - gUiStallLogged > 3000) then
  begin
    gUiStallLogged := now;
    ILog('SIMUI_CUR_STUCK', LongInt(now - gUiCurTick), SimCur);
  end;
end;

{ new-game thread, at the end of the settle loop }
procedure OnSimEnd;
begin
  ILog('SIM_END_UICALLS', gUiCalls, LongInt(GetTickCount - gUiLastTick));
  ILog('SIM_END_CUR', SimCur, SimTotal);
  gUiLastTick := 0; gUiCalls := 0; gUiLastCur := -1; gUiCurTick := 0;
end;

procedure IntroProgressUpdate(form: Pointer); register;
var root, sim: Pointer; cap: WideString;
begin
  if form = nil then Exit;
  if SimActive then SimUiWatch;
  root := PPointer(PtrUInt(form) + SIM_FORM_ROOT_OFF)^;
  if root = nil then Exit;
  if Assigned(IntroFrameNotify) then IntroFrameNotify(form, root);
  IntroConsole_Frame(root);
  sim := FindNamedObj(root, 'SimTurns');
  if sim = nil then Exit;
  if CounterEnabled and SimActive and (SimTotal > 0) then
    cap := GeIntToWS(SimCur) + ' / ' + GeIntToWS(SimTotal)
  else cap := '';
  TFnSetText(Pointer(gFnSetText))(sim, Pointer(cap));
end;

{ RevealTick entry. Runs the update, then the displaced prologue instructions in SolHook's trampoline (their count and
  constants differ per build). eax = form (still in EAX: the pushed copy is ignored by the callee). }
procedure RevealTickHook; assembler; nostackframe;
asm
  pushad
  push eax
  call IntroProgressUpdate
  add  esp, 4
  popad
  jmp  dword ptr [gOrigReveal]
end;

procedure SimTurnsApplyShift(container: Pointer); register;
var vert, horiz: LongInt;
begin
  { the resolution shift of our labels / button is the ML's own PosAutoCorrection (Main.txt): the engine's
    TfIntroduction.InitializeLayout runs the generic UpdateAutoGeometry (inherited) before this point }
  if container = nil then Exit;
  vert  := PLongInt(PPointer(gAddrScreenX)^)^;   { -> Y (full)  (names swapped vs role) }
  horiz := PLongInt(PPointer(gAddrScreenY)^)^;   { -> X (/2) }
  if Assigned(IntroLayoutNotify) then IntroLayoutNotify(container, vert, horiz);
end;

{ BuildAndLayout tail. Displaces `mov ecx,44h`. a1 = the container of the screen ('MainPanel' = the result of the first
  TMessageLoopGI.GetByName).
  BUILD-SPECIFIC FACT (2026-10-06, O+): that container is held in ESI from the GetByName call to this site (ESI is not
  written in between); before that build it was the frame slot [ebp-0Ch]. }
procedure SimLayoutHook; assembler; nostackframe;
asm
  pushad
  mov  eax, esi
  push eax
  call SimTurnsApplyShift
  add  esp, 4
  popad
  jmp  dword ptr [gOrigLayout]
end;

function IntroProgress_Install: Boolean;
const
  LayoutPattern = 'B9 44 00 00 00';        { mov ecx,44h (the site; the container must be in ESI here, see SimLayoutHook) }
var aRev, aLay: PtrUInt;
begin
  Result := False;
  aRev := GeSym('SITE_SIM_REVEAL_ADDR');
  aLay := GeSym('SITE_SIM_LAYOUT_ADDR');
  F_FindObj := GeSym('TObjectGI.FindByNameRecursive');   { gg_calls.FindNamedObj }
  gFnSetText := GeSym('TLabelGI.SetText');
  gAddrScreenX := GeSym('PP_SCREENX');
  gAddrScreenY := GeSym('PP_SCREENY');
  if (aRev = 0) or (aLay = 0) or (F_FindObj = 0) or (gFnSetText = 0) or (gAddrScreenX = 0) or (gAddrScreenY = 0) then
  begin GeLog('intro_progress: symbols missing -> no on-screen progress'); Exit; end;
  SimEndNotify := @OnSimEnd;
  Result := (SolHookEntryAuto(Api, 'Intro.RevealTick', GE_OWNER, aRev, '',
                              @RevealTickHook, @gOrigReveal) = GH_OK)
        and (SolHookSiteAuto(Api, 'Intro.BuildAndLayoutTail', GE_OWNER, aLay, LayoutPattern,
                             @SimLayoutHook, @gOrigLayout) = GH_OK);
end;

end.
