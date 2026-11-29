unit gen_abort;
{ ============================================================================
  gen_abort -- request a return from Introduction to the main menu while a new game is being generated.
  The control is active only when the Lang key
      DLLSettings.Galaxy.GenAbort = 1          (SolUtilities Lang; absent / 0 = off, the button is moved off-screen)
  is set. The button itself is an ML GraphButton named GenAbort in the mod's Main (position/size are edited
  there); its OnPressCode calls the native script function SolGenAbort().

  Keep the generation thread running until it publishes stage 8. The native
  TfIntroduction.OnClose then joins and frees the thread. TfMainForm.OnOpen
  destroys the still-published Galaxy in the usual screen transition.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function GenAbort_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function GenAbort_TestTransition: LongInt;
{$ENDIF}

implementation

uses Windows, sol_engine, sol_lang, gg_calls, script_fns, ng_stage, intro_progress;

const
  LANG_KEY = 'DLLSettings.Galaxy.GenAbort';
  BTN_NAME = 'GenAbort';
  STAGE_DONE = 8;                  { NewGameGenerationStage when the thread is finished }
  SCREEN_MAINMENU = 1;
  FORM_CLOSE_RESULT_OFF = $60;     { TMessageLoopGI.RequestClose(form, v): [form+60h] := v }
  ELEM_X_OFF = $20;
  ELEM_Y_OFF = $24;

type
  TFnSetPos = procedure(self_, pt: Pointer); register;

var
  gAbortFlag: LongInt = 0;        { published by the UI, reset on the new-game thread }
  gClosed: Boolean = False;
  gButtonHidden: Boolean = False;
  gEnabled: Boolean = False;       { Lang key, read when the form is laid out }
  gAddrStage, gAddrFormNext: PtrUInt;

function Enabled: Boolean;
begin
  Result := LangGetInt(LANG_KEY, 0) <> 0;
end;

procedure OnNewGameThread(arg1, arg2: PtrUInt); cdecl;
begin
  InterlockedExchange(gAbortFlag, 0);
end;

{ ---- UI side ------------------------------------------------------------------------------------------------ }

procedure SetElementPos(elem: Pointer; x, y: LongInt);
var pt: array[0..1] of LongInt; vmt: PPointer;
begin
  pt[0] := x; pt[1] := y;
  vmt := PPointer(elem)^;
  TFnSetPos(PPointer(PtrUInt(vmt) + $0C)^)(elem, @pt[0]);
end;

procedure LeaveScreen(form: Pointer);
begin
  gClosed := True;
  PByte(PPointer(gAddrFormNext)^)^ := SCREEN_MAINMENU;
  PLongInt(PtrUInt(form) + FORM_CLOSE_RESULT_OFF)^ := 1;     { RequestClose(1) }
  GeLog('gen_abort: left for the main menu');
end;

procedure OnFrame(form, root: Pointer);
var stage: LongInt; btn: Pointer;
begin
  if not gEnabled then Exit;
  stage := PLongInt(gAddrStage)^;
  if (stage = STAGE_DONE) and (gAbortFlag <> 0) and not gClosed then LeaveScreen(form);
  if not gButtonHidden and ((gAbortFlag <> 0) or (stage = STAGE_DONE)) then
  begin
    btn := FindNamedObj(root, BTN_NAME);
    if btn <> nil then
    begin
      SetElementPos(btn, -2000, PLongInt(PtrUInt(btn) + ELEM_Y_OFF)^);
      gButtonHidden := True;
    end;
  end;
end;

{ after the form is laid out: the button gets only the VERTICAL resolution shift (like the engine's Ok button);
  without the Lang key it is moved off-screen }
procedure OnLayout(container: Pointer; vert, horiz: LongInt);
var btn: Pointer;
begin
  gEnabled := Enabled;
  gClosed := False;
  gButtonHidden := False;
  btn := FindNamedObj(container, BTN_NAME);
  if btn = nil then Exit;
  { enabled: its vertical resolution shift is the ML's PosAutoCorrection (Main.txt) }
  if not gEnabled then
    SetElementPos(btn, -2000, PLongInt(PtrUInt(btn) + ELEM_Y_OFF)^);
end;

{ ---- the script function ------------------------------------------------------------------------------------- }

{ SolGenAbort(): the button's OnPressCode }
function Handler_GenAbort(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  if gEnabled and (NgStage_Frame <> 0) and (InterlockedExchange(gAbortFlag, 1) = 0) then
  begin
    GeLog('gen_abort: return to menu requested; waiting for generation to finish');
  end;
  SvSet(argArray[0], 0);
  Result := LongInt(argArray[0]);
end;

function AbortRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolGenAbort', @Handler_GenAbort);
  Result := 1;
end;

function GenAbort_Install: Boolean;
begin
  Result := False;
  gAddrStage := GeSym('P_NGStage');
  gAddrFormNext := GeSym('P_GFormNext');
  if (gAddrStage = 0) or (gAddrFormNext = 0) or not GeOn(EV_NEWGAME_THREAD, @OnNewGameThread) then
  begin GeLog('gen_abort: symbols missing -> no abort button'); Exit; end;

  ScriptFns_AddRegistrar(@AbortRegistrar);
  IntroFrameNotify := @OnFrame;
  IntroLayoutNotify := @OnLayout;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
function GenAbort_TestTransition: LongInt;
var form: array[0..FORM_CLOSE_RESULT_OFF + SizeOf(LongInt) - 1] of Byte;
    stage, flag: LongInt; nextScreen: Byte; nextCell: Pointer;
    oldStage, oldNext: PtrUInt;
    oldEnabled, oldClosed, oldHidden: Boolean;
begin
  FillChar(form, SizeOf(form), 0);
  flag := gAbortFlag;
  oldStage := gAddrStage; oldNext := gAddrFormNext;
  oldEnabled := gEnabled; oldClosed := gClosed; oldHidden := gButtonHidden;
  nextCell := @nextScreen;
  gAddrStage := PtrUInt(@stage); gAddrFormNext := PtrUInt(@nextCell);
  gEnabled := True; gClosed := False; gButtonHidden := True;
  nextScreen := 0;
  gAbortFlag := 1;
  try
    stage := STAGE_DONE - 1;
    OnFrame(@form, nil);
    if gClosed or (nextScreen <> 0) or (PLongInt(@form[FORM_CLOSE_RESULT_OFF])^ <> 0) then Exit(1);
    stage := STAGE_DONE;
    OnFrame(@form, nil);
    if not gClosed or (nextScreen <> SCREEN_MAINMENU) or
       (PLongInt(@form[FORM_CLOSE_RESULT_OFF])^ <> 1) then Exit(2);
    nextScreen := 0;
    OnFrame(@form, nil);
    if nextScreen <> 0 then Exit(3);
    OnNewGameThread(0, 0);
    if gAbortFlag <> 0 then Exit(4);
    Result := 0;
  finally
    gAbortFlag := flag;
    gAddrStage := oldStage; gAddrFormNext := oldNext;
    gEnabled := oldEnabled; gClosed := oldClosed; gButtonHidden := oldHidden;
  end;
end;
{$ENDIF}

end.
